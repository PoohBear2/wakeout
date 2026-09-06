import Foundation
import MediaPlayer
import AVFoundation
import UIKit

/// Nudges the **system media volume** up when the alarm rings, so a phone left at
/// volume 0 still makes noise on the app's own (fallback) ringer.
///
/// ## Scope
/// AlarmKit's own alert plays on the system *alarm* channel at full alarm
/// volume regardless of the media level. But the moment the app takes a ring
/// over (every challenge), the sound is our own `AVAudioPlayer` on the MEDIA
/// channel — which obeys the media volume — so this helper is on the hot path
/// of every alarm, not a fallback.
///
/// ## How it works, and its limits
/// iOS has no public API to set output volume. The only mechanism is to host an
/// `MPVolumeView` and drive its embedded `UISlider`. Consequences:
///   • It reliably takes effect only while the app is in the **foreground**. A
///     raise attempted while backgrounded may not land until the app is frontmost.
///   • Apple's guidelines discourage changing volume without direct user action,
///     so this carries some App Store review risk. Everything is isolated in this
///     one file so it's trivial to remove if that becomes a problem: delete this
///     file and the two `SystemVolume.shared` calls in `RingtonePlayer`.
@MainActor
final class SystemVolume {
    static let shared = SystemVolume()

    /// Off-screen, near-invisible host for the volume slider. Must live in a
    /// window (and not be hidden) for setting the slider to affect real volume.
    private let volumeView = MPVolumeView(
        frame: CGRect(x: -4000, y: -4000, width: 1, height: 1))
    private var savedVolume: Float?
    private var attached = false

    private init() {
        volumeView.alpha = 0.001
        volumeView.isUserInteractionEnabled = false
    }

    private var slider: UISlider? {
        volumeView.subviews.compactMap { $0 as? UISlider }.first
    }

    /// Add the volume view to a live window the first time we need it.
    private func attachIfNeeded() {
        guard !attached else { return }
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
        guard let window = windows.first(where: { $0.isKeyWindow }) ?? windows.first
        else { return }
        window.addSubview(volumeView)
        attached = true
    }

    /// Raise media volume to at least 70% of max for the alarm, remembering
    /// the user's level first so we can put it back afterwards. Only ever
    /// raises — a phone already louder than the target is left alone — and
    /// is called once per ring (re)start, so the hardware buttons still work
    /// during the challenge.
    func boostForAlarm(to target: Float = 0.7) {
        attachIfNeeded()
        let current = AVAudioSession.sharedInstance().outputVolume
        if savedVolume == nil { savedVolume = current }
        guard current < target else { return }
        setVolume(target)
    }

    /// Restore whatever the user had before the alarm. No-op if we never boosted.
    func restore() {
        guard let saved = savedVolume else { return }
        setVolume(saved)
        savedVolume = nil
        // Once the level has landed (setVolume applies it a tick later), take
        // the hidden slider back out of the window; `boostForAlarm` re-attaches
        // it the next time it's needed.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.savedVolume == nil else { return }
                self.volumeView.removeFromSuperview()
                self.attached = false
            }
        }
    }

    private func setVolume(_ value: Float) {
        // A tick later: the slider ignores a value set in the same runloop pass as
        // its attachment to the window.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            self?.slider?.value = value
            self?.slider?.sendActions(for: .valueChanged)
        }
    }
}
