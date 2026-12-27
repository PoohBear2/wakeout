import SwiftUI

/// App entry point.
///
/// Owns the app-wide objects as `@StateObject` so they live for the whole app
/// lifetime and are injected into the view tree via the environment:
///   • `AlarmStore`    — the list of alarms + persistence.
///   • `StatsStore`    — recorded fires/completions for the Stats screen (M5).
///   • `StoreManager`  — in-app purchases / the Pro entitlement (M6).
///   • `AlarmEngine`   — scheduling / ringing / the "unsatisfied alarm" flag.
///
/// Scene-phase changes are forwarded to the engine: on activation it picks up
/// any alerting system alarm and enforces missed fires; on backgrounding it
/// just stops its foreground poll. Alarm DELIVERY is entirely the system's
/// job (AlarmKit) and needs nothing from the app lifecycle.
@main
struct PushupAlarmApp: App {
    @UIApplicationDelegateAdaptor(WakeoutAppDelegate.self) private var appDelegate
    @StateObject private var store = AlarmStore.shared
    @StateObject private var stats = StatsStore.shared
    @StateObject private var storeManager = StoreManager.shared
    @StateObject private var engine = AlarmEngine.shared
    @StateObject private var l10n = L10n.shared
    @AppStorage(AppSettings.appTheme) private var appTheme = AppSettings.defaultTheme
    @Environment(\.scenePhase) private var scenePhase

    init() {
        Season.applyFirstLaunchDefault()
        Analytics.configure()
        // The pose model is got ready now, in the background, so a challenge
        // never waits for it (the first load after an install takes seconds).
        Task.detached(priority: .utility) {
            #if DEBUG
            let began = Date()
            #endif
            _ = PoseEstimator.bundledModel
            #if DEBUG
            DebugHooks.log(String(format: "📷 pose model loaded in %.2f s", Date().timeIntervalSince(began)))
            #endif
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .id(l10n.language)   // rebuild the whole tree on language change
                .environmentObject(store)
                .environmentObject(stats)
                .environmentObject(storeManager)
                .environmentObject(engine)
                .environmentObject(l10n)
                .environmentObject(RemoteConfig.shared)
                // Every date/time/number formatter in the tree follows the
                // in-app language (charts, pickers, relative dates), not the
                // device language — otherwise one screen mixes both.
                .environment(\.locale, l10n.language.locale)
                // Appearance is applied to the WINDOW (see `AppTheme.apply`),
                // not with `.preferredColorScheme`: the latter re-resolves
                // the whole tree's environment on every flip, which on this
                // screen (materials, blurs, the animated orb, a List) made
                // the second and later toggles lag visibly.
                .task { await storeManager.start() }
                .task { await RemoteConfig.shared.refresh() }
                // The first swipe down from the top edge is the app's, not the
                // iPad menu bar's: it takes a deliberate second pull to show it.
                .defersSystemGestures(on: .top)
                .onAppear {
                    AppTheme.apply(appTheme)
                    FullScreenWindow.enforce()
                }
                .onGeometryChange(for: CGSize.self) { $0.size } action: { _ in
                    FullScreenWindow.enforce()   // rotation, or a window restored small
                }
                .onChange(of: appTheme) { _, value in AppTheme.apply(value) }
                .onChange(of: scenePhase) { _, phase in
                    switch phase {
                    case .background: engine.appMovedToBackground()
                    case .active:
                        AppTheme.apply(appTheme)   // the window exists by now
                        FullScreenWindow.enforce()
                        engine.appBecameActive()
                        Analytics.log(.appOpen)
                        // Pick up renewals / refunds / purchases made elsewhere.
                        Task { await storeManager.refreshEntitlements() }
                    default:          break
                    }
                }
        }
    }
}
