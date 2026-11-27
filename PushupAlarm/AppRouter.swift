import SwiftUI

/// The tabs along the bottom.
enum AppTab: Hashable {
    case alarms, exercises, coach, stats, settings
}

/// App-level navigation that any screen can ask for: switch tab, start a
/// practice session. Presentation itself lives in ONE place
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
    /// The exercise being practised full-screen. nil = not practising.
    @Published var practice: Exercise?
    /// Open the alarm editor (new alarm, or the user's alarm) preset to this
    /// exercise — "use this for my alarm" from the catalog.
    @Published var alarmPreset: Exercise?
}
