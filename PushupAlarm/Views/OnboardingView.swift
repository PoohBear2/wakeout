import SwiftUI
import AVFoundation
import UserNotifications

/// First-launch onboarding (Milestone 7).
///
/// Two concept pages, a LIVE DEMO page — the real challenge silhouette
/// looping top → bottom → top with the real rep sounds, so the user hears
/// the ding at the bottom and the check-off at the top before their first
/// alarm — then ONE PERMISSION PER PAGE: a big emoji, one line of "why",
/// and a single Allow button that shows the system prompt and moves on
/// (declining never blocks the app; features re-explain themselves in
/// context at the moment of use). Order: ⏰ alarms → 📷 camera → 🔔
/// notifications. Sets a persisted "seen" flag so it only shows once.
struct OnboardingView: View {
    /// Called when onboarding finishes (permissions handled).
    var onDone: () -> Void

    /// The pages, in order. Raw values double as the TabView tags.
    private enum Page: Int {
        case alarmIntro = 0, pushupIntro, demo, alarms, camera, notifications
    }

    @State private var page = Page.alarmIntro.rawValue
    /// Debounces the Allow button while a system prompt is up.
    @State private var requesting = false
    private let demoPage = Page.demo.rawValue
    private let lastPage = Page.notifications.rawValue

    var body: some View {
        ZStack {
            AppBackdrop()
            content
        }
    }

    private var content: some View {
        VStack {
            TabView(selection: $page) {
                OnboardingPage(
                    systemImage: "alarm.waves.left.and.right.fill",
                    title: L("An alarm you can’t ignore"),
                    message: L("Wakeout rings loud, even on silent or in a Sleep Focus, and won’t stop for a tap of a button.")
                ).tag(Page.alarmIntro.rawValue)

                OnboardingPage(
                    systemImage: "figure.strengthtraining.traditional",
                    title: L("Pushups are the off switch"),
                    message: L("The only way to silence it is to do your pushups. The camera counts them, so you’re actually up and moving.")
                ).tag(Page.pushupIntro.rawValue)

                // The live demo — loops only while this page is on screen.
                OnboardingDemoPage(active: page == demoPage)
                    .tag(Page.demo.rawValue)

                OnboardingPage(
                    emoji: "⏰",
                    title: L("Alarms"),
                    message: L("Rings your alarm even when the app is closed.")
                ).tag(Page.alarms.rawValue)

                OnboardingPage(
                    emoji: "📷",
                    title: L("Camera"),
                    message: L("Counts your pushups to turn the alarm off.")
                        + "\n" + L("Nothing is recorded — everything stays on your phone.")
                ).tag(Page.camera.rawValue)

                OnboardingPage(
                    emoji: "🔔",
                    title: L("Notifications"),
                    message: L("Motivational messages and more reliable ringing.")
                ).tag(Page.notifications.rawValue)
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .indexViewStyle(.page(backgroundDisplayMode: .always))

            Button {
                advance()
            } label: {
                Text(buttonTitle)
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(requesting)
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
        }
    }

    private var buttonTitle: String {
        switch Page(rawValue: page) {
        case .alarms:        return "⏰ " + L("Allow Alarms")
        case .camera:        return "📷 " + L("Allow Camera")
        case .notifications: return "🔔 " + L("Allow Notifications")
        default:             return L("Continue")
        }
    }

    private func advance() {
        switch Page(rawValue: page) {
        case .alarms:
            request {
                // Prompts AlarmKit if undetermined, and registers alarms on
                // grant. A denial is respected — never routed to Settings.
                await AlarmEngine.shared.refreshPermission()
            }
        case .camera:
            request {
                // Camera — counts pushups on-device while an alarm rings.
                _ = await AVCaptureDevice.requestAccess(for: .video)
            }
        case .notifications:
            request {
                // Notifications are part of the alarm system: the audible
                // re-ring channel while the phone is unlocked, plus reminders.
                _ = await PermissionsChecker.requestNotificationsIfUndetermined()
            }
        default:
            withAnimation { page += 1 }
        }
    }

    /// Run one permission ask, then move to the next page (or finish) —
    /// whatever the user answered.
    private func request(_ ask: @escaping () async -> Void) {
        guard !requesting else { return }
        requesting = true
        Task {
            await ask()
            requesting = false
            if page < lastPage {
                withAnimation { page += 1 }
            } else {
                onDone()
            }
        }
    }
}

// MARK: - How-it-works demo page

/// The challenge, miniaturized and on autopilot: the REAL silhouette
/// (`PushupSilhouetteView`) morphing top → bottom → top on a loop, playing
/// the REAL rep sounds at the exact moments the challenge does — ding when
/// the bottom registers, the two-note check-off when the top counts the rep
/// — with a step caption and a live rep counter. Step-by-step, no reading
/// required: the user has seen (and heard) a whole rep before their first
/// alarm.
private struct OnboardingDemoPage: View {
    /// True while this page is the one on screen; the loop runs only then.
    let active: Bool

    @State private var pose: SilhouettePose = .top
    @State private var flash = false
    @State private var reps = 0
    @State private var caption = ""

    var body: some View {
        VStack(spacing: 22) {
            Spacer()
            Text(L("How it works"))
                .font(.largeTitle.weight(.bold))
                .tracking(-0.5)
                .multilineTextAlignment(.center)

            // A mini "camera view": dark card, silhouette, rep counter.
            ZStack {
                RoundedRectangle(cornerRadius: 28)
                    .fill(Color.black.opacity(0.85))
                PushupSilhouetteView(pose: pose, highlighted: flash)
                    .padding(18)
                Text("\(reps)")
                    .font(.system(size: 34, weight: .heavy, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .padding(.top, 14)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            .frame(maxWidth: 300)
            .aspectRatio(3 / 4, contentMode: .fit)
            .shadow(color: Theme.indigo.opacity(0.20), radius: 18, y: 8)

            Text(caption.isEmpty ? " " : caption)
                .font(.body.weight(.semibold))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
                .animation(.easeInOut(duration: 0.2), value: caption)
            Spacer()
            Spacer()
        }
        .padding()
        .task(id: active) { await runLoop() }
    }

    /// One rep per ~2.6s, forever, while the page is visible. Cancelled
    /// automatically (and state reset) the moment the page changes.
    @MainActor private func runLoop() async {
        guard active else { return }
        reps = 0
        pose = .top
        flash = false   // a cancelled hitFlash() may have left it on
        caption = "🤸 " + L("Fit the silhouette")
        // Touch the sound player now so its (lazy, one-time) audio setup
        // happens during the intro hold, not on the first "ding".
        _ = RepSounds.shared
        // Let the "get into frame" step breathe before the loop starts —
        // just long enough to read the caption, then straight into a rep.
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        guard !Task.isCancelled && active else { return }

        while !Task.isCancelled && active {
            // Go down…
            caption = "⬇️ " + L("Go down until the ding")
            withAnimation(.easeInOut(duration: 0.45)) { pose = .bottom }
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled && active else { break }
            RepSounds.shared.bottom()        // ding! — bottom registered
            await hitFlash()
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard !Task.isCancelled && active else { break }

            // …and push back up.
            caption = "⬆️ " + L("Push back up — that’s one rep!")
            withAnimation(.easeInOut(duration: 0.45)) { pose = .top }
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled && active else { break }
            RepSounds.shared.rep()           // check-off! — rep counted
            reps += 1
            await hitFlash()
            try? await Task.sleep(nanoseconds: 900_000_000)
        }
    }

    /// The same brief green flash the challenge shows when a position lands.
    @MainActor private func hitFlash() async {
        flash = true
        try? await Task.sleep(nanoseconds: 250_000_000)
        flash = false
    }
}

// MARK: - Static pages

private struct OnboardingPage: View {
    var systemImage: String? = nil
    /// Big emoji shown instead of a symbol — used by the permission pages.
    var emoji: String? = nil
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 26) {
            Spacer()
            Group {
                if let emoji {
                    Text(emoji)
                        .font(.system(size: 66))
                } else if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 66, weight: .light))
                        .foregroundStyle(Theme.gradient)
                }
            }
            .padding(34)
            .glassCard(cornerRadius: 36)
            .shadow(color: Theme.indigo.opacity(0.20), radius: 18, y: 8)
            Text(title)
                .font(.largeTitle.weight(.bold))
                .tracking(-0.5)
                .multilineTextAlignment(.center)
            if !message.isEmpty {
                Text(message)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }
            Spacer()
            Spacer()
        }
        .padding()
    }
}

#Preview {
    OnboardingView(onDone: {})
}
