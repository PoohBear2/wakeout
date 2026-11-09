import SwiftUI
import AVFoundation
import UserNotifications

/// First-launch onboarding.
///
/// Real-footage DEMO (a real alarm being beaten with push-ups — the
/// strongest thing we have, so it goes first) → the CATALOG page ("or pick
/// your move": every exercise looping) → 3-question quiz (wake time, snooze
/// habit, goal) → "building your plan" → ONE permissions page that asks for
/// alarms, camera and notifications back to back → the PAYWALL, as a sheet,
/// the very last thing before the app.
///
/// Nothing in here counts free alarms or free anything: Basic is simply
/// free, and the closing paywall offers Pro with an explicit "Continue with
/// Basic (free)" button, so declining is one honest tap. Quiz answers
/// pre-fill the first alarm (`SetAlarmView`). A persisted "seen" flag makes
/// it show once.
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

    #if DEBUG
    /// `-debugOnboardingPage N` opens onboarding on page N (screenshots).
    @State private var page = UserDefaults.standard.integer(forKey: "debugOnboardingPage")
    #else
    @State private var page = Page.demo.rawValue
    #endif
    /// Debounces the Continue button while a system prompt is up.
    @State private var requesting = false
    /// The closing paywall (after the permissions, before the app).
    @State private var showingPaywall = false
    private let demoPage = Page.demo.rawValue

    // Quiz answers (saved on the plan page).
    @State private var wake: Date = Calendar.current.date(from: DateComponents(hour: 7, minute: 0)) ?? Date()
    @State private var snoozes: OnboardingQuiz.Snoozes?
    @State private var goal: OnboardingQuiz.Goal?
    @State private var planReady = false

    var body: some View {
        ZStack {
            // Onboarding wears the season too (snow in December, bats in
            // October) — first impressions.
            SeasonalBackdrop()
            content
        }
    }

    private var content: some View {
        VStack {
            TabView(selection: $page) {
                // The live demo — loops only while this page is on screen.
                OnboardingDemoPage(active: page == demoPage)
                    .tag(Page.demo.rawValue)

                OnboardingCatalogPage().tag(Page.concept.rawValue)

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
            // with the button so nothing is skipped half-filled.
            .onChange(of: page) { old, new in
                guard new > old else { return }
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
        // Closing the paywall (buying, or "try my free alarms first")
        // finishes onboarding.
        .sheet(isPresented: $showingPaywall, onDismiss: { onDone() }) {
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

    /// Always a neutral "Continue" — including on the permissions page,
    /// which leads straight into the system prompts. App Review guideline
    /// 5.1.1(iv): a custom screen shown before a permission request must not
    /// use "Allow" (or similar) on its button; the system alert is where the
    /// user decides.
    private var buttonTitle: String {
        page == Page.permissions.rawValue ? L("Set up & continue") : L("Continue")
    }

    private func advance() {
        switch Page(rawValue: page) {
        case .concept where !config.onboardingQuizEnabled:
            withAnimation { page = Page.permissions.rawValue }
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

    /// Run the permission asks, then close with the offer — whatever the
    /// user answered. Once per install; Pro users and the remote-config
    /// fallback placement (`ContentView`) skip straight into the app.
    private func request(_ ask: @escaping () async -> Void) {
        guard !requesting else { return }
        requesting = true
        Task {
            await ask()
            requesting = false
            if config.onboardingPaywallBeforePermissions, !onboardingPaywallShown, !storeManager.isPro {
                onboardingPaywallShown = true
                showingPaywall = true     // onDismiss → onDone()
            } else {
                onDone()
            }
        }
    }
}

// MARK: - Catalog page

/// "Or pick your move": the whole catalog, looping, on one screen — the
/// promise that this is an EXERCISE alarm, not a push-up alarm.
private struct OnboardingCatalogPage: View {
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 4)

    var body: some View {
        VStack(spacing: 22) {
            Spacer()
            Text(L("Not a push-up person? Pick your move."))
                .font(.largeTitle.weight(.bold))
                .tracking(-0.5)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 20)
            LazyVGrid(columns: columns, spacing: 14) {
                ForEach(Exercise.allCases) { exercise in
                    VStack(spacing: 6) {
                        ExerciseBadge(exercise: exercise, size: 66)
                        Text(exercise.title)
                            .font(.caption2.weight(.bold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                    }
                }
            }
            .padding(18)
            .frame(maxWidth: 380)
            .glassCard(cornerRadius: 28)
            .shadow(color: Theme.indigo.opacity(0.20), radius: 18, y: 8)
            Text(L("The camera counts every rep and coaches your form. No snooze, no fake-outs."))
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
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
                PermissionRow(emoji: "⏰", title: L("Alarms"))
                PermissionRow(emoji: "📷", title: L("Camera"))
                PermissionRow(emoji: "🔔", title: L("Notifications"))
            }
            .padding(22)
            .frame(maxWidth: 360)
            .glassCard(cornerRadius: 24)
            .shadow(color: Theme.indigo.opacity(0.20), radius: 18, y: 8)
            Spacer()
            Spacer()
        }
        .padding()
    }
}

private struct PermissionRow: View {
    let emoji: String
    let title: String

    var body: some View {
        HStack(spacing: 14) {
            Text(emoji).font(.system(size: 30))
            Text(title).font(.title3.weight(.semibold))
        }
    }
}

#Preview {
    OnboardingView(onDone: {})
        .environmentObject(StoreManager.shared)
        .environmentObject(RemoteConfig.shared)
}
