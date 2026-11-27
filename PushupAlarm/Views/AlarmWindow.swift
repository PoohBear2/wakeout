import SwiftUI
import UIKit
import Combine

/// The ringing alarm's own window.
///
/// The challenge used to be a `fullScreenCover` on the root tab view. A
/// cover can only present when nothing else is presenting from the same
/// place — and an alarm goes off whenever it likes: with the alarm editor
/// open, the paywall up, a quick-alarm sheet showing, a practice session
/// running. In every one of those states the cover silently failed to
/// appear, which read as "the alarm went off but the exercise page never
/// came up". A window at alert level sits above every sheet, cover and
/// popover the app can show, so the challenge ALWAYS comes up — and comes
/// down again on its own when the alarm is finished.
///
/// The window FOLLOWS the engine's ring state; it is not shown once and
/// hoped to stay. `reconcile()` compares what should be on screen with what
/// is, and is run on every event that can change either: a ring starting or
/// ending, a scene connecting or coming to the front, the app becoming
/// active. A ring that began with no scene to show it on (the stop intent
/// starts the ring behind the lock screen) therefore appears the moment
/// there is one, and a window whose scene has gone is rebuilt on the next.
@MainActor
final class AlarmWindowPresenter {
    static let shared = AlarmWindowPresenter()
    private init() {}

    private var window: UIWindow?
    /// Which ring the window is showing.
    private var ring: UUID?
    var isPresented: Bool { window != nil }

    /// Builds the challenge screen for an alarm. Supplied by the root view
    /// (it owns the environment the screen needs); until it is, there is
    /// no UI at all and nothing to show a window on.
    var makeContent: ((Alarm) -> AnyView)?

    /// Practice holds the camera, and the challenge needs it: while the
    /// practice cover is still on its way out the window waits, and comes
    /// up the instant this is cleared.
    var heldForPractice = false {
        didSet { if oldValue, !heldForPractice { reconcile() } }
    }

    private var observers: [NSObjectProtocol] = []
    private var subscriptions: [AnyCancellable] = []

    /// Begin following the engine and the scene lifecycle. Called once at
    /// process launch (the app delegate); idempotent.
    func start() {
        guard observers.isEmpty else { return }
        for name in [UIScene.willConnectNotification, UIScene.didActivateNotification,
                     UIScene.willEnterForegroundNotification, UIScene.didDisconnectNotification,
                     UIApplication.didBecomeActiveNotification] {
            observers.append(NotificationCenter.default.addObserver(
                forName: name, object: nil, queue: .main) { _ in
                    // A tick later: a scene that is just connecting has no
                    // windows of its own yet.
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated { AlarmWindowPresenter.shared.reconcile() }
                    }
                })
        }
        let engine = AlarmEngine.shared
        // `@Published` reports BEFORE the value is stored; hop to the next
        // main-queue turn so `reconcile` reads the new state.
        engine.$ringingAlarm.map { $0?.id }.removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { _ in MainActor.assumeIsolated { AlarmWindowPresenter.shared.reconcile() } }
            .store(in: &subscriptions)
        engine.$ringToken.removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { _ in MainActor.assumeIsolated { AlarmWindowPresenter.shared.reconcile() } }
            .store(in: &subscriptions)
    }

    /// Make the screen match the engine: the challenge window up for the
    /// ring that is on, down when nothing is. Cheap and idempotent.
    func reconcile() {
        let engine = AlarmEngine.shared
        guard let alarm = engine.ringingAlarm else {
            dismiss()
            return
        }
        guard !heldForPractice, let makeContent else { return }
        present(ring: engine.ringToken, makeContent(alarm))
    }

    private static func bestScene() -> UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        // Foreground scenes only. A ring can begin while the app is still
        // in the background (the stop intent rings behind the lock screen);
        // the challenge — camera, rep counting, its timers — must not start
        // on a screen nobody can see. `reconcile` runs again the moment a
        // scene enters the foreground.
        return scenes.first(where: { $0.activationState == .foregroundActive })
            ?? scenes.first(where: { $0.activationState == .foregroundInactive })
    }

    /// Put `content` up above everything, for the ring identified by
    /// `ring`. A no-op while that same ring is already presented on a live
    /// scene; a NEW ring replaces what the window shows (it used to be
    /// ignored, leaving the previous alarm's screen up for an alarm it did
    /// not belong to).
    func present<Content: View>(ring: UUID, _ content: Content) {
        if let existing = window {
            // The window's scene may have been discarded under it (the
            // system reclaimed it, or the app was reopened into a new one).
            // A window on a dead scene shows nothing: start again.
            let alive = existing.windowScene.map { UIApplication.shared.connectedScenes.contains($0) } ?? false
            if !alive {
                AlarmEngine.trace("challenge window lost its scene — rebuilding")
                existing.isHidden = true
                existing.rootViewController = nil
                window = nil
                self.ring = nil
            }
        }
        if let window {
            guard self.ring != ring else { return }
            self.ring = ring
            let host = UIHostingController(rootView: content)
            host.view.backgroundColor = .black
            window.rootViewController = host
            AlarmEngine.trace("challenge window shows a new ring")
            return
        }
        guard let scene = Self.bestScene() else {
            // No scene in the foreground yet. `reconcile` runs again the
            // moment one is.
            AlarmEngine.trace("challenge window waiting for a foreground scene")
            return
        }
        let host = UIHostingController(rootView: content)
        host.view.backgroundColor = .black
        let w = UIWindow(windowScene: scene)
        w.windowLevel = .alert + 1
        w.rootViewController = host
        // Same light/dark choice as the app's main window (see AppTheme).
        w.overrideUserInterfaceStyle = AppTheme.currentStyle
        w.alpha = 0
        w.makeKeyAndVisible()
        window = w
        self.ring = ring
        AlarmEngine.trace("challenge window UP")
        UIView.animate(withDuration: 0.2) { w.alpha = 1 }
    }

    /// Take the window down (fading), handing key status back to the app.
    func dismiss() {
        guard let w = window else { return }
        window = nil
        ring = nil
        AlarmEngine.trace("challenge window down")
        let scene = w.windowScene
        UIView.animate(withDuration: 0.25, animations: { w.alpha = 0 }) { _ in
            w.isHidden = true
            w.rootViewController = nil
            w.windowScene = nil
        }
        scene?.windows.first(where: { $0 !== w && !$0.isHidden })?.makeKey()
    }
}
