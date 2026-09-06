import Foundation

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
    static let streakNudgeEnabled = "settings.streakNudgeEnabled"

    /// Has the user completed first-launch onboarding? (`UserDefaults.standard`)
    static let onboarded = "onboarded.v1"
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
            streakNudgeEnabled: true,
        ])
    }
}
