import Foundation
#if canImport(FirebaseCore)
import FirebaseCore
#endif
#if canImport(FirebaseAnalytics)
import FirebaseAnalytics
#endif
#if canImport(RevenueCat)
import RevenueCat
#endif

/// The conversion funnel, instrumented (Milestone 13).
///
/// Four numbers decide whether Wakeout makes money (there is no free tier:
/// the paywall sits between onboarding and the app):
///   install → finished onboarding → saw paywall → paid → first alarm completed
/// plus D1/D7 retention (did they come back?). This type is the ONE place
/// those events are logged, so call sites stay one-liners and the backend
/// can change without touching them.
///
/// Backends (both free at this scale, both optional — see ANALYTICS_SETUP.md):
///   • **Firebase Analytics** — funnel events, D1/D7 retention, cohorts.
///   • **RevenueCat** (observer mode) — paid conversion,
///     churn, MRR. StoreKit 2 stays the purchase path; RevenueCat only
///     watches transactions, so nothing in `StoreManager` changes.
///
/// Until the packages are added in Xcode (File ▸ Add Package Dependencies…)
/// every `#if canImport` block compiles out and events only hit the console
/// in DEBUG. Add the packages + keys and the same calls light up.
enum Analytics {

    // MARK: - Keys (fill in from the dashboards; see ANALYTICS_SETUP.md)

    /// RevenueCat ▸ Project ▸ API keys ▸ Apple App Store public key ("appl_…").
    /// Leave empty to skip RevenueCat entirely.
    static let revenueCatAPIKey = "appl_RrmmyMqkoheaLnvNivIuKixOCsH"

    // MARK: - Events

    enum Event: String {
        /// App launched into the foreground (D1/D7 come from Firebase's own
        /// `first_open` / `session_start`; this is the explicit funnel step).
        case appOpen            = "app_open"
        case onboardingDone     = "onboarding_completed"
        case firstAlarmSet      = "first_alarm_set"
        case alarmRang          = "alarm_rang"
        case firstAlarmDone     = "first_alarm_completed"
        case alarmDone          = "alarm_completed"
        case paywallSeen        = "paywall_seen"
        case paywallDismissed   = "paywall_dismissed"
        case purchased          = "purchase_completed"
        case restored           = "purchase_restored"
        case workoutStarted     = "workout_started"
        case ratingPromptShown  = "rating_prompt_shown"
        // Onboarding: one `onboarding_step` per screen shown (param `step`),
        // the answers once they are all in, and the "your plan" screen.
        case onboardingStep     = "onboarding_step"
        case quizAnswered       = "onboarding_quiz_answered"
        case planBuilt          = "onboarding_plan_built"
        case winBackShown       = "winback_offer_shown"
        /// A lapsed subscriber switched their alarms off from the paywall.
        case lapsedAlarmsOff    = "lapsed_alarms_turned_off"
    }

    /// Call once at launch, before the first event.
    @MainActor
    static func configure() {
        markInstallDateIfNeeded()
        #if DEBUG && targetEnvironment(simulator)
        // Test runs (Tests/FlowTests beats dozens of alarms) must not show
        // up in the live numbers.
        return
        #else
        start()
        #endif
    }

    private static func start() {
        #if canImport(FirebaseCore)
        // Needs GoogleService-Info.plist in the app target; without it
        // FirebaseApp.configure() logs an error and does nothing.
        if Bundle.main.url(forResource: "GoogleService-Info", withExtension: "plist") != nil {
            FirebaseApp.configure()
        }
        #endif

        #if canImport(RevenueCat)
        if !revenueCatAPIKey.isEmpty {
            Purchases.logLevel = .warn
            // Observer mode: the app keeps making purchases with StoreKit 2;
            // RevenueCat just records them for its charts.
            Purchases.configure(with: .builder(withAPIKey: revenueCatAPIKey)
                .with(purchasesAreCompletedBy: .myApp, storeKitVersion: .storeKit2)
                .build())
        }
        #endif
    }

    /// Log a funnel event with optional parameters.
    static func log(_ event: Event, _ params: [String: Any] = [:]) {
        var p = params
        p["days_since_install"] = daysSinceInstall
        #if canImport(FirebaseAnalytics)
        FirebaseAnalytics.Analytics.logEvent(event.rawValue, parameters: p)
        #endif
        #if DEBUG
        print("📊 \(event.rawValue) \(p)")
        #endif
    }

    /// Log an event the first time it ever happens on this install (the
    /// "first_*" funnel steps). Returns true if it was logged.
    @discardableResult
    static func logOnce(_ event: Event, _ params: [String: Any] = [:]) -> Bool {
        let key = "analytics.once." + event.rawValue
        guard !UserDefaults.standard.bool(forKey: key) else { return false }
        UserDefaults.standard.set(true, forKey: key)
        log(event, params)
        return true
    }

    /// Subscription state for RevenueCat's charts (observer mode syncs the
    /// transactions itself; this only labels the user as paying or not in
    /// Firebase so retention can be split by it).
    static func setIsPro(_ isPro: Bool) {
        #if canImport(FirebaseAnalytics)
        FirebaseAnalytics.Analytics.setUserProperty(isPro ? "pro" : "free", forName: "tier")
        #endif
    }

    /// Label the user with their A/B variant so every event can be split
    /// by it (Firebase: Analytics ▸ Comparisons ▸ user property `exp_<name>`).
    static func setExperiment(_ name: String, variant: String) {
        #if canImport(FirebaseAnalytics)
        FirebaseAnalytics.Analytics.setUserProperty(variant, forName: "exp_" + name)
        #endif
        #if DEBUG
        print("🧪 experiment \(name) → \(variant)")
        #endif
    }

    // MARK: - Install date (for days_since_install on every event)

    private static let installDateKey = "analytics.installDate"

    private static func markInstallDateIfNeeded() {
        if UserDefaults.standard.object(forKey: installDateKey) == nil {
            UserDefaults.standard.set(Date(), forKey: installDateKey)
        }
    }

    static var daysSinceInstall: Int {
        guard let d = UserDefaults.standard.object(forKey: installDateKey) as? Date else { return 0 }
        return Calendar.current.dateComponents([.day], from: d, to: Date()).day ?? 0
    }
}
