import Foundation
import UIKit

/// The app-wide light/dark override. Applied at the UIKit window level, which
/// is instant and animated by the system; SwiftUI reads the resulting trait
/// through `colorScheme` exactly as if `.preferredColorScheme` had been used.
enum AppTheme {
    @MainActor
    static func apply(_ raw: String) {
        let style: UIUserInterfaceStyle = raw == "dark" ? .dark : raw == "light" ? .light : .unspecified
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for window in scene.windows where window.overrideUserInterfaceStyle != style {
                window.overrideUserInterfaceStyle = style
            }
        }
    }
}

/// Central definitions for user-tunable app settings (Milestone 8).
///
/// Settings are stored in `UserDefaults` and read both by SwiftUI (`@AppStorage`
/// in `SettingsView`) and by `AlarmEngine`. Keeping the keys + defaults here means
/// there's one source of truth. Call `AppSettings.registerDefaults()` once at
/// launch so unset values read as the intended defaults everywhere.
enum AppSettings {
    // Keys
    static let bedtimeEnabled  = "settings.bedtimeEnabled"
    static let bedtimeHour     = "settings.bedtimeHour"
    static let bedtimeMinute   = "settings.bedtimeMinute"
    /// Reps the bedtime alarm asks for (kept small — it's a wind-down).
    static let bedtimeReps     = "settings.bedtimeReps"
    /// Which exercise the bedtime alarm asks for (raw `Exercise`).
    static let bedtimeExercise = "settings.bedtimeExercise"
    static let streakNudgeEnabled = "settings.streakNudgeEnabled"

    /// Has the user completed first-launch onboarding? (`UserDefaults.standard`)
    static let onboarded = "onboarded.v1"
    /// Has the post-onboarding paywall been shown? (once per install)
    static let onboardingPaywallShown = "onboardingPaywallShown.v1"
    /// Onboarding quiz answers (Milestone 14). The wake time pre-fills the
    /// first alarm; the rest personalise the "your plan" page and the paywall.
    static let quizWakeHour    = "onboarding.quiz.wakeHour"
    static let quizWakeMinute  = "onboarding.quiz.wakeMinute"
    static let quizSnoozes     = "onboarding.quiz.snoozes"
    static let quizGoal        = "onboarding.quiz.goal"
    /// Times the user has closed a paywall without buying (all contexts).
    static let paywallDismissals = "paywall.dismissals"
    /// "system" until the user first taps the theme toggle; then "light"/"dark".
    static let appTheme = "appTheme"
    /// `UserDefaults.standard` key the lock-screen "Do workout" App Intent
    /// writes (the app alarm id) so the engine knows which alarm to challenge
    /// once the app is frontmost.
    static let pendingChallengeKey = "pendingAlarmChallengeID"

    static func registerDefaults(_ defaults: UserDefaults = .standard) {
        defaults.register(defaults: [
            bedtimeEnabled: false,
            bedtimeHour: 22,
            bedtimeMinute: 30,
            bedtimeReps: 5,
            bedtimeExercise: Exercise.pushup.rawValue,
            streakNudgeEnabled: true,
        ])
    }
}
