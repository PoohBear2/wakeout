import SwiftUI
import AVFoundation
import UserNotifications

/// First-launch onboarding (Milestone 7; quiz + plan + in-flow paywall in
/// Milestone 14; condensed Oct 2026).
///
/// Seven screens, no more: real-footage DEMO (the strongest thing we have,
/// so it goes first) → ONE concept page (loud alarm, pushups are the off
/// switch, the camera counts) → 3-question quiz (wake time, snooze habit,
/// goal) → "building your plan" → the paywall, as a sheet → ONE permissions
/// page that asks for alarms, camera and notifications back to back.
///
/// The paywall comes BEFORE the permissions on purpose: after three system
/// dialogs people are in dismiss-everything mode. It carries an explicit
/// "try my free alarms first" button, so the deal (the first alarms are
/// free, Pro after) is stated and declined in one measured tap rather than
/// on a page of its own. Quiz answers pre-fill the first alarm
/// (`SetAlarmView`). A persisted "seen" flag makes it show once.
struct OnboardingView: View {
    /// Called when onboarding finishes (permissions handled).
    var onDone: () -> Void

    /// The pages, in order. Raw values double as the TabView tags.
    private enum Page: Int {
        case demo = 0, concept,
             quizWake, quizSnooze, quizGoal, plan,
             permissions
    }

    @EnvironmentObject private var storeManager: StoreManager
    @EnvironmentObject private var config: RemoteConfig
    @AppStorage(AppSettings.onboardingPaywallShown) private var onboardingPaywallShown = false

    @State private var page = Page.demo.rawValue
    /// Debounces the Continue button while a system prompt is up.
    @State private var requesting = false
    /// The in-flow paywall (after the plan, before the permissions).
    @State private var showingPaywall = false
    /// Set once the offer has been made (or skipped): only then may the
    /// permissions page be reached, so it can't be swiped to past the paywall.
    @State private var permissionsUnlocked = false
    private let demoPage = Page.demo.rawValue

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
                // The live demo — loops only while this page is on screen.
                OnboardingDemoPage(active: page == demoPage)
                    .tag(Page.demo.rawValue)

                OnboardingPage(
                    systemImage: "alarm.waves.left.and.right.fill",
                    title: L("An alarm you can’t ignore"),
                    message: L("It rings loud — even on silent or in a Sleep Focus — and nothing silences it but your pushups. The camera counts them, so you’re actually up and moving. No snooze. No mute.")
                ).tag(Page.concept.rawValue)

                if config.onboardingQuizEnabled {
                    QuizWakeTimePage(wake: $wake).tag(Page.quizWake.rawValue)
                    QuizSnoozePage(snoozes: $snoozes).tag(Page.quizSnooze.rawValue)
                    QuizGoalPage(goal: $goal).tag(Page.quizGoal.rawValue)
                    QuizPlanPage(active: page == Page.plan.rawValue,
                                 wake: wake, snoozes: snoozes, goal: goal) { planReady = true }
                        .tag(Page.plan.rawValue)
                }

                OnboardingPermissionsPage().tag(Page.permissions.rawValue)
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .indexViewStyle(.page(backgroundDisplayMode: .always))
            // Swiping is for reading pages; the quiz and plan are answered
            // with the button so nothing is skipped half-filled, and the
            // paywall can't be swiped past.
            .onChange(of: page) { old, new in
                guard new > old else { return }
                if !canLeave(old) || (old == lastBeforePermissions && !permissionsUnlocked) {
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
            permissionsUnlocked = true
            withAnimation { page = Page.permissions.rawValue }
        }) {
            PaywallView(context: .onboarding)
        }
    }

    /// The page the paywall sits after: the plan, or the concept page when
    /// the quiz is off.
    private var lastBeforePermissions: Int {
        config.onboardingQuizEnabled ? Page.plan.rawValue : Page.concept.rawValue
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

    /// Always a neutral "Continue" — including on the permissions page,
    /// which leads straight into the system prompts. App Review guideline
    /// 5.1.1(iv): a custom screen shown before a permission request must not
    /// use "Allow" (or similar) on its button; the system alert is where the
    /// user decides.
    private var buttonTitle: String {
        page == Page.permissions.rawValue ? L("Set up & finish") : L("Continue")
    }

    private func advance() {
        switch Page(rawValue: page) {
        case .concept where !config.onboardingQuizEnabled:
            offerOrSkipToPermissions()
        case .plan:
            offerOrSkipToPermissions()
        case .permissions:
            // All three prompts, back to back, in the order they matter:
            // alarms (the product), camera (the off switch), notifications
            // (re-ring channel + reminders). A denial is respected — never
            // routed to Settings; features re-explain themselves in context.
            request {
                await AlarmEngine.shared.refreshPermission()
                _ = await AVCaptureDevice.requestAccess(for: .video)
                _ = await PermissionsChecker.requestNotificationsIfUndetermined()
            }
        default:
            withAnimation { page += 1 }
        }
    }

    /// The plan is built; now the offer — before the permissions.
    private func offerOrSkipToPermissions() {
        if config.onboardingPaywallBeforePermissions, !onboardingPaywallShown, !storeManager.isPro {
            onboardingPaywallShown = true
            showingPaywall = true     // onDismiss moves to the permissions page
        } else {
            permissionsUnlocked = true
            withAnimation { page = Page.permissions.rawValue }
        }
    }

    /// Run the permission asks, then finish — whatever the user answered.
    private func request(_ ask: @escaping () async -> Void) {
        guard !requesting else { return }
        requesting = true
        Task {
            await ask()
            requesting = false
            onDone()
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

// MARK: - Permissions page

/// The three permissions on ONE screen, each with its one line of "why".
/// Continue fires the three system prompts back to back.
private struct OnboardingPermissionsPage: View {
    var body: some View {
        VStack(spacing: 26) {
            Spacer()
            Text(L("Three quick permissions"))
                .font(.largeTitle.weight(.bold))
                .tracking(-0.5)
                .multilineTextAlignment(.center)
            VStack(alignment: .leading, spacing: 18) {
                PermissionRow(emoji: "⏰", title: L("Alarms"),
                              detail: L("Rings your alarm even when the app is closed."))
                PermissionRow(emoji: "📷", title: L("Camera"),
                              detail: L("Counts your pushups to turn the alarm off. Nothing is recorded — everything stays on your phone."))
                PermissionRow(emoji: "🔔", title: L("Notifications"),
                              detail: L("Motivational messages and more reliable ringing."))
            }
            .padding(22)
            .frame(maxWidth: 360)
            .glassCard(cornerRadius: 24)
            .shadow(color: Theme.indigo.opacity(0.20), radius: 18, y: 8)
            Text(L("You’ll see one system prompt for each. You can change any of them later in Settings."))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Spacer()
            Spacer()
        }
        .padding()
    }
}

private struct PermissionRow: View {
    let emoji: String
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Text(emoji).font(.system(size: 30))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }
}

#Preview {
    OnboardingView(onDone: {})
        .environmentObject(StoreManager.shared)
        .environmentObject(RemoteConfig.shared)
}
