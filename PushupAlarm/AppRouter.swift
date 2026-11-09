import SwiftUI

/// The tabs along the bottom.
enum AppTab: Hashable {
    case alarms, exercises, coach, stats, settings
}

/// App-level navigation that any screen can ask for: switch tab, open the
/// paywall, start a practice session. Presentation itself lives in ONE place
/// (`ContentView`), because the alarm's full-screen challenge must always be
/// able to take over — two covers can't be up at once, and only the root
/// knows what else is showing.
@MainActor
final class AppRouter: ObservableObject {
    /// Changing the language rebuilds the whole view tree (and this router
    /// with it); the tab is remembered here so the user stays where they
    /// were — on Settings, now in the new language.
    private static var lastTab: AppTab = .alarms
    @Published var tab: AppTab = AppRouter.lastTab {
        didSet { AppRouter.lastTab = tab }
    }
    /// The paywall sheet, tagged with WHY it was opened. nil = not showing.
    @Published var paywall: PaywallContext?
    /// The exercise being practised full-screen. nil = not practising.
    @Published var practice: Exercise?
    /// Open the alarm editor (new alarm, or the user's alarm) preset to this
    /// exercise — "use this for my alarm" from the catalog.
    @Published var alarmPreset: Exercise?

    /// Start practising `exercise`, or explain why not: a free user who has
    /// used their free tries of a Pro exercise gets the paywall instead.
    func startPractice(_ exercise: Exercise, store: StoreManager) {
        if store.canPractice(exercise) {
            practice = exercise
        } else {
            Analytics.log(.workoutLocked, ["exercise": exercise.rawValue])
            paywall = .exercise
        }
    }
}
