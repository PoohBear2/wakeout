import SwiftUI
import AVFoundation
import UserNotifications

/// First-launch onboarding (Milestone 7; quiz + plan + in-flow paywall in
/// Milestone 14).
///
/// Flow: 2 concept pages → real-footage demo → "you're all in" (the
/// accountability talk) → "it keeps score" (progress) → 3-question quiz
/// (wake time, snooze habit, goal) → "building your plan" → the deal (free alarms) → the
/// paywall, as a sheet, with the intro price and trial → then the three
/// permission prompts. The paywall comes BEFORE the permissions on purpose:
/// after three system dialogs people are in dismiss-everything mode. Quiz
/// answers pre-fill the first alarm (`SetAlarmView`).
///
/// Two concept pages, a DEMO page — real footage of an alarm being beaten,
/// looping, with the step captions and the real rep sounds synced to the
/// reps in the video (see `OnboardingDemoVideo.swift`) — then ONE
/// PERMISSION PER PAGE: a big emoji, one line of "why",
/// and a single neutral Continue button that shows the system prompt and moves on
/// (declining never blocks the app; features re-explain themselves in
/// context at the moment of use). Order: ⏰ alarms → 📷 camera → 🔔
/// notifications. Between the demo and the permissions, one page states the
/// deal: the first alarm is free, Pro (with a trial) after that. Sets a
/// persisted "seen" flag so it only shows once.
struct OnboardingView: View {
    /// Called when onboarding finishes (permissions handled).
    var onDone: () -> Void

    /// The pages, in order. Raw values double as the TabView tags.
    private enum Page: Int {
        case alarmIntro = 0, pushupIntro, demo, allIn, progress,
             quizWake, quizSnooze, quizGoal, plan,
             freeAlarm, alarms, camera, notifications
    }

    @EnvironmentObject private var storeManager: StoreManager
    @EnvironmentObject private var config: RemoteConfig
    @AppStorage(AppSettings.onboardingPaywallShown) private var onboardingPaywallShown = false

    @State private var page = Page.alarmIntro.rawValue
    /// Debounces the Continue button while a system prompt is up.
    @State private var requesting = false
    /// The in-flow paywall (after the plan, before the permissions).
    @State private var showingPaywall = false
    private let demoPage = Page.demo.rawValue
    private let lastPage = Page.notifications.rawValue

    // Quiz answers (saved on the plan page).
    @State private var wake: Date = Calendar.current.date(from: DateComponents(hour: 7, minute: 0)) ?? Date()
    @State private var snoozes: OnboardingQuiz.Snoozes?
    @State private var goal: OnboardingQuiz.Goal?
    @State private var planReady = false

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

                // The accountability talk. There IS one escape hatch —
                // deleting the app — and pretending otherwise would be
                // dishonest. Name it, and ask them not to take it.
                OnboardingPage(
                    emoji: "🤝",
                    title: L("You’re all in"),
                    message: L("No snooze. No mute. No swiping it away. The only way out is deleting the app — and if you ever reach for that at 6 AM, remember why you’re here: you were done being the person who hits snooze.")
                        + "\n\n" + L("Hold yourself accountable. Do the pushups. That’s the whole deal.")
                ).tag(Page.allIn.rawValue)

                // Progress: every alarm is logged, and the line goes up.
                OnboardingProgressPage().tag(Page.progress.rawValue)

                if config.onboardingQuizEnabled {
                    QuizWakeTimePage(wake: $wake).tag(Page.quizWake.rawValue)
                    QuizSnoozePage(snoozes: $snoozes).tag(Page.quizSnooze.rawValue)
                    QuizGoalPage(goal: $goal).tag(Page.quizGoal.rawValue)
                    QuizPlanPage(active: page == Page.plan.rawValue,
                                 wake: wake, snoozes: snoozes, goal: goal) { planReady = true }
                        .tag(Page.plan.rawValue)
                }

                // The deal, stated up front, so the paywall after the first
                // alarm is expected rather than a bait-and-switch.
                OnboardingPage(
                    emoji: "🎁",
                    title: L("Your first %d alarms are free", StoreManager.freeAlarmLimit),
                    message: L("Set an alarm and feel it work for %d mornings. After that, Wakeout Pro unlocks unlimited alarms — with a free trial, cancel anytime.", StoreManager.freeAlarmLimit)
                ).tag(Page.freeAlarm.rawValue)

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
            // Swiping is for reading pages; the quiz and plan are answered
            // with the button so nothing is skipped half-filled.
            .onChange(of: page) { old, new in
                guard config.onboardingQuizEnabled, new > old else { return }
                if !canLeave(old) {
                    withAnimation { page = old }
                } else if old == Page.quizGoal.rawValue, let snoozes, let goal {
                    OnboardingQuiz.save(wake: wake, snoozes: snoozes, goal: goal)
                }
            }

            Button {
                advance()
            } label: {
                Text(buttonTitle)
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(requesting || !canLeave(page))
            .opacity(canLeave(page) ? 1 : 0.6)
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
        }
        .sheet(isPresented: $showingPaywall, onDismiss: {
            withAnimation { page += 1 }
        }) {
            PaywallView(context: .onboarding)
        }
    }

    /// Whether Continue (or a swipe forward) is allowed off this page.
    private func canLeave(_ p: Int) -> Bool {
        switch Page(rawValue: p) {
        case .quizSnooze: return snoozes != nil
        case .quizGoal:   return goal != nil
        case .plan:       return planReady
        default:          return true
        }
    }

    /// Always a neutral "Continue" — including on the permission pages,
    /// which lead straight into the system prompt. App Review guideline
    /// 5.1.1(iv): a custom screen shown before a permission request must not
    /// use "Allow" (or similar) on its button; the system alert is where the
    /// user decides.
    private var buttonTitle: String { L("Continue") }

    private func advance() {
        switch Page(rawValue: page) {
        case .progress where !config.onboardingQuizEnabled:
            withAnimation { page = Page.freeAlarm.rawValue }
        case .freeAlarm:
            // The deal is stated; now the offer — before the permissions.
            if config.onboardingPaywallBeforePermissions, !onboardingPaywallShown, !storeManager.isPro {
                onboardingPaywallShown = true
                showingPaywall = true     // onDismiss advances the page
            } else {
                withAnimation { page += 1 }
            }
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

// MARK: - Progress page

/// "It keeps score": a tiny upward-trending bar chart (reps per morning)
/// and the promise that every alarm is logged — reps, form score, streak —
/// so the user can see themselves improve. Decorative numbers only.
private struct OnboardingProgressPage: View {
    @State private var grown = false
    private let bars: [CGFloat] = [0.30, 0.38, 0.36, 0.48, 0.55, 0.52, 0.66, 0.74, 0.70, 0.86, 0.92, 1.0]

    var body: some View {
        VStack(spacing: 26) {
            Spacer()
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(L("Pushups per morning")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Spacer()
                    Label(L("12-day streak"), systemImage: "flame.fill")
                        .font(.caption.weight(.bold)).foregroundStyle(.orange)
                }
                HStack(alignment: .bottom, spacing: 6) {
                    ForEach(bars.indices, id: \.self) { i in
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(Theme.gradient)
                            .frame(height: grown ? 110 * bars[i] : 4)
                            .animation(.spring(response: 0.6, dampingFraction: 0.8).delay(Double(i) * 0.05), value: grown)
                    }
                }
                .frame(height: 110, alignment: .bottom)
                HStack {
                    Text(L("Day 1")).font(.caption2).foregroundStyle(.secondary)
                    Spacer()
                    Text(L("Day 12")).font(.caption2).foregroundStyle(.secondary)
                }
            }
            .padding(18)
            .frame(maxWidth: 320)
            .glassCard(cornerRadius: 24)
            .shadow(color: Theme.indigo.opacity(0.20), radius: 18, y: 8)

            Text(L("It keeps score"))
                .font(.largeTitle.weight(.bold))
                .tracking(-0.5)
                .multilineTextAlignment(.center)
            Text(L("Every alarm is logged — reps, form quality, streak. Open Stats any morning and see how far you’ve come. The point isn’t one good morning; it’s the line going up."))
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Spacer()
            Spacer()
        }
        .padding()
        .onAppear { grown = true }
    }
}

#Preview {
    OnboardingView(onDone: {})
        .environmentObject(StoreManager.shared)
        .environmentObject(RemoteConfig.shared)
}
