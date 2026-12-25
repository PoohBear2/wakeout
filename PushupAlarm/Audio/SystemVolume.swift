import Foundation
import MediaPlayer
import AVFoundation
import UIKit

/// Holds the **system media volume** at one fixed level for as long as the
/// alarm rings in the app, so a phone left at volume 0 still rings — and the
/// volume buttons cannot turn the alarm down (or up).
///
/// ## Scope
/// The moment the app owns a ring (every challenge, and from the instant the
/// lock-screen alert is dismissed — see `AlarmEngine.ringRequested`), the
/// sound is our own `AVAudioPlayer` on the MEDIA channel, which obeys the
/// media volume. This lock is therefore on the hot path of every alarm.
///
/// ## How it works
/// iOS has no API to block the volume buttons, and none to set the output
/// volume directly. The lock is built from what there is:
///   • `AVAudioSession.outputVolume` is observed, so every change — a
///     button, Control Centre, a headset remote — is seen as it happens,
///     with the phone locked too (the ring keeps the process running);
///   • the level is written straight back through the `UISlider` inside a
///     hidden `MPVolumeView`, in the same main-queue turn that reports it;
///   • the ringer's own gain cancels a press that made the phone louder
///     until the write has landed (`VolumeLockPolicy.compensation`);
///   • a 10 Hz re-check catches a write that did not land.
///
/// ## Limits
///   • The LOCK-SCREEN alert is AlarmKit's, not ours: it is played by the
///     system and a hardware button dismisses it. Nothing here can change
///     that — the app's answer is to start ITS ringer the moment that alert
///     goes away (the stop intent), which this lock then holds.
///   • Apple's guidelines discourage changing volume without direct user
///     action, so this carries some App Store review risk. Everything is
///     isolated in this file and the calls in `RingtonePlayer`.
@MainActor
final class SystemVolume {
    static let shared = SystemVolume()

    /// Where the iPhone's volume is held while a wake-up alarm rings in the
    /// app: the same level every time, whatever it was set to before.
    static let alarmLevel: Float = 0.75
    /// The bedtime wind-down is deliberately soft.
    static let calmLevel: Float = 0.45

    /// Off-screen, near-invisible host for the volume slider. Must live in a
    /// window (and not be hidden) for setting the slider to affect real
    /// volume. While it is in a window iOS also keeps its own volume
    /// indicator off screen, so a button press that is undone shows nothing.
    private let volumeView = MPVolumeView(
        frame: CGRect(x: -4000, y: -4000, width: 1, height: 1))
    /// When the slider last went into a window: it ignores a value set in
    /// the same runloop pass, so the first write after that waits a tick.
    private var attachedAt: Date?

    /// What each audio route's level was before the lock first wrote to it,
    /// keyed by route. The speaker's level is put back on the speaker, the
    /// headphones' on the headphones — never one on the other.
    private var savedLevels: [String: Float] = [:]

    /// The level being held (nil when no alarm is ringing).
    private var lockedLevel: Float?
    private var observation: NSKeyValueObservation?
    private var pinTimer: Timer?
    private var observers: [NSObjectProtocol] = []

    var isLocked: Bool { lockedLevel != nil }

    private init() {
        volumeView.alpha = 0.001
        volumeView.isUserInteractionEnabled = false
    }

    private var slider: UISlider? {
        volumeView.subviews.compactMap { $0 as? UISlider }.first
    }

    /// Keep the slider in a LIVE window. Checked before every write, not
    /// once: the window it went into first can go away under it (the alarm's
    /// own window is torn down and rebuilt between rings, a scene can be
    /// discarded), and a slider in a dead window writes nothing.
    private func attachIfNeeded() {
        if let window = volumeView.window, !window.isHidden, window.windowScene != nil { return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let windows = (scenes.filter { $0.activationState == .foregroundActive }
                       + scenes.filter { $0.activationState != .foregroundActive })
            .flatMap { $0.windows }
            .filter { !$0.isHidden }
        guard let window = windows.first(where: { $0.isKeyWindow }) ?? windows.first else { return }
        volumeView.removeFromSuperview()
        window.addSubview(volumeView)
        attachedAt = Date()
    }

    private static var routeKey: String {
        AVAudioSession.sharedInstance().currentRoute.outputs
            .map { $0.portType.rawValue + ":" + $0.uid }.sorted().joined(separator: "|")
    }

    /// Hold the iPhone's volume at `level` until `restore()`, remembering
    /// the user's own level first so it can be put back afterwards. Any
    /// change that is not ours is undone at once. Safe to call repeatedly.
    func lockForAlarm(at level: Float = SystemVolume.alarmLevel) {
        let session = AVAudioSession.sharedInstance()
        // (Still remembered from the last alarm while its victory tune
        // plays: then what is set now is ours, not the user's.)
        if lockedLevel == nil, savedLevels.isEmpty {
            savedLevels = [Self.routeKey: session.outputVolume]
        }
        lockedLevel = level
        if observation == nil {
            observation = session.observe(\.outputVolume, options: [.new]) { _, _ in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { SystemVolume.shared.pin() }
                }
            }
        }
        if pinTimer == nil {
            let timer = Timer(timeInterval: 0.1, repeats: true) { _ in
                MainActor.assumeIsolated { SystemVolume.shared.pin() }
            }
            timer.tolerance = 0.02
            RunLoop.main.add(timer, forMode: .common)
            pinTimer = timer
        }
        if observers.isEmpty {
            // Coming to the front, a new output (headphones in or out), the
            // audio system restarting: each can leave the level somewhere
            // else, so each is a reason to look again right away.
            for name in [UIApplication.didBecomeActiveNotification,
                         AVAudioSession.routeChangeNotification,
                         AVAudioSession.mediaServicesWereResetNotification] {
                observers.append(NotificationCenter.default.addObserver(
                    forName: name, object: nil, queue: .main) { _ in
                        MainActor.assumeIsolated { SystemVolume.shared.pin() }
                    })
            }
        }
        pin()
    }

    /// Put the volume back on the lock if it has moved, and until that has
    /// landed let the ringer's own gain cancel what it can of the move.
    private func pin() {
        guard let level = lockedLevel else { return }
        attachIfNeeded()   // kept warm, so the write below is immediate
        let actual = AVAudioSession.sharedInstance().outputVolume
        RingtonePlayer.shared.setCompensation(VolumeLockPolicy.compensation(actual: actual, target: level))
        guard VolumeLockPolicy.needsPin(actual: actual, target: level) else { return }
        // First write on this route: what it had is what goes back later.
        let route = Self.routeKey
        if savedLevels[route] == nil { savedLevels[route] = actual }
        setVolume(level)
    }

    /// Let go of the lock but leave the volume where it is for the moment
    /// (the buttons work again); `restore()` still puts the user's level back.
    func unlock() {
        guard lockedLevel != nil else { return }
        lockedLevel = nil
        observation?.invalidate()
        observation = nil
        pinTimer?.invalidate()
        pinTimer = nil
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
        RingtonePlayer.shared.setCompensation(1)
    }

    /// Let go of the lock and restore whatever the user had before the
    /// alarm on the output that is in use now. No-op if nothing was locked.
    func restore() {
        guard lockedLevel != nil || !savedLevels.isEmpty else { return }
        unlock()
        let saved = savedLevels[Self.routeKey]
        savedLevels = [:]
        guard let saved else { return }
        attachIfNeeded()
        setVolume(saved, force: true)
        // Once the level has landed, take the hidden slider back out of the
        // window; `lockForAlarm` re-attaches it the next time it's needed.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.lockedLevel == nil else { return }
                self.volumeView.removeFromSuperview()
                self.attachedAt = nil
            }
        }
    }

    /// `force` is the restore: applied even though the lock is gone. A pin
    /// is dropped if the alarm stopped in the tick before it lands.
    private func setVolume(_ value: Float, force: Bool = false) {
        let apply = { [weak self] in
            guard let self, force || self.lockedLevel == value else { return }
            self.slider?.value = value
            self.slider?.sendActions(for: .valueChanged)
        }
        // Immediately when the slider is settled in its window — that is
        // what makes a button press inaudible rather than briefly heard.
        // Only a slider attached in THIS runloop pass needs the tick.
        if let attachedAt, Date().timeIntervalSince(attachedAt) >= 0.05 {
            apply()
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                MainActor.assumeIsolated { apply() }
            }
        }
    }
}
