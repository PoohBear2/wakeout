import Foundation
import UIKit

/// The app-wide light/dark override. Applied at the UIKit window level, which
/// is instant and animated by the system; SwiftUI reads the resulting trait
/// through `colorScheme` exactly as if `.preferredColorScheme` had been used.
enum AppTheme {
    /// "light" | "dark" | "system" (Automatic: follow the device).
    static func style(for raw: String) -> UIUserInterfaceStyle {
        raw == "dark" ? .dark : raw == "light" ? .light : .unspecified
    }

    /// The saved choice — Light for anyone who has never made one. For
    /// windows made outside the SwiftUI scene (the alarm's challenge
    /// window), which can come up before the main window has been styled.
    static var currentStyle: UIUserInterfaceStyle {
        style(for: UserDefaults.standard.string(forKey: AppSettings.appTheme) ?? AppSettings.defaultTheme)
    }

    @MainActor
    static func apply(_ raw: String) {
        let style = style(for: raw)
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for window in scene.windows where window.overrideUserInterfaceStyle != style {
                window.overrideUserInterfaceStyle = style
            }
        }
    }
}

/// Wakeout is one full-screen app on an iPad too: its window can't be dragged
/// smaller than the screen, so there is no floating, resizable Wakeout.
enum FullScreenWindow {
    @MainActor
    static func enforce() {
        guard UIDevice.current.userInterfaceIdiom == .pad else { return }
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            // `screen.bounds` follows the orientation, so this is re-applied on rotation.
            let size = scene.screen.bounds.size
            if scene.sizeRestrictions?.minimumSize != size {
                scene.sizeRestrictions?.minimumSize = size
            }
        }
    }
}

/// iPadOS puts a Mac-style menu bar (File, Edit, View, Window, Help) over
/// every app. Wakeout has no documents, windows or text editing, so those
/// menus are removed: what is left is the app's own name.
final class WakeoutAppDelegate: UIResponder, UIApplicationDelegate {
    /// The alarm engine is wired to its stores HERE, before any scene
    /// exists: a launch made only to run the alert's stop intent (phone
    /// locked, app not running) never builds the SwiftUI tree, and the
    /// engine must still know the alarms to ring one.
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        AlarmEngine.shared.attach(store: .shared, stats: .shared)
        AlarmWindowPresenter.shared.start()
        return true
    }

    override func buildMenu(with builder: any UIMenuBuilder) {
        super.buildMenu(with: builder)
        guard builder.system == .main else { return }
        for menu: UIMenu.Identifier in [.file, .edit, .format, .view, .window, .help] {
            builder.remove(menu: menu)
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
    /// Onboarding answers. The goal drives what onboarding recommends, the
    /// "your plan" screen and the paywall headline; the wake time is the
    /// first alarm's (see `OnboardingPlan` for the rest of that alarm).
    static let quizWakeHour    = "onboarding.quiz.wakeHour"
    static let quizWakeMinute  = "onboarding.quiz.wakeMinute"
    static let quizSnoozes     = "onboarding.quiz.snoozes"
    static let quizGoal        = "onboarding.quiz.goal"
    /// "light" | "dark" | "system". Nothing is saved until the user picks
    /// one in Settings; until then `defaultTheme` applies.
    static let appTheme = "appTheme"
    /// Wakeout is a light app unless the user says otherwise (Settings ▸
    /// Appearance still offers Automatic and Dark). Never written to disk,
    /// so an explicit choice — including Automatic — is always kept.
    static let defaultTheme = "light"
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
