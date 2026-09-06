import Foundation
import AVFoundation

/// Owns the app's alarm audio.
///
/// ## Why this exists
/// AlarmKit (the system) delivers the alarm in every app state, but its alert
/// has a mandatory Stop button. The moment our own code is running, the engine
/// takes over: it silences the system alert and plays OUR looping tone through
/// an `AVAudioSession` in the **`.playback`** category — which ignores the
/// silent switch and keeps playing over the lock screen — with no stop control
/// anywhere but finishing the pushups. The **`audio`** background mode in
/// Info.plist covers the one legitimate case of background audio: an actively
/// ringing, audible alarm while the user leaves the app mid-challenge.
///
/// (The old near-silent "keep-alive" background loop is gone: with AlarmKit
/// owning delivery it bought nothing, drained battery, and risked App Review.)
///
/// This class provides:
///   1. **The loud ringtone** — a looping alarm tone at full volume, chosen
///      per alarm.
///   2. **Preview** — plays a sound once for the picker (Milestone 5).
@MainActor
final class RingtonePlayer: NSObject {
    static let shared = RingtonePlayer()

    private var ringPlayer: AVAudioPlayer?
    private var previewPlayer: AVAudioPlayer?
    /// Pending volume restore after a `duck(for:)` call.
    private var unduckWorkItem: DispatchWorkItem?

    private(set) var isRinging = false

    private override init() { super.init() }

    // MARK: - Audio session

    /// Activate a `.playback` session so our audio plays over the ring/silent
    /// switch and continues in the background. Idempotent.
    private func activateSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            // .playback ignores the mute switch. .duckOthers quiets other audio
            // instead of stopping it. We intentionally do NOT use .mixWithOthers
            // so the alarm owns the output route.
            try session.setCategory(.playback, mode: .default, options: [.duckOthers])
            try session.setActive(true)
        } catch {
#if DEBUG
            print("RingtonePlayer: failed to activate audio session — \(error)")
#endif
        }
    }

    /// Release the session only when nothing needs it.
    private func deactivateSessionIfIdle() {
        guard !isRinging, previewPlayer == nil else { return }
        do {
            try AVAudioSession.sharedInstance()
                .setActive(false, options: [.notifyOthersOnDeactivation])
        } catch {
#if DEBUG
            print("RingtonePlayer: failed to deactivate audio session — \(error)")
#endif
        }
    }

    // MARK: - Loud ringtone (the challenge's unstoppable ring)

    /// Start the loud, looping alarm tone using the given bundle file. Safe to
    /// call repeatedly (the sound is locked in for the duration of a ring).
    /// `calm` is the bedtime alarm: the volume floor is lower (45 % instead
    /// of 70 %) so a soft tone stays soft.
    func startRinging(fileName: String = AlarmSound.default.fileName, calm: Bool = false) {
        // Re-assert rather than early-return on `isRinging`: if something (e.g.
        // the camera starting) silenced the player, this restarts it. No-op only
        // when audio is genuinely still playing.
        if let player = ringPlayer, player.isPlaying { return }
        // Bring the media volume up so a phone left at 0 still rings — ONCE
        // per (re)start, not on every watchdog tick: re-pinning the level
        // every 2 s fought the hardware buttons for the whole challenge and
        // is the kind of behaviour App Review flags. See SystemVolume.
        SystemVolume.shared.boostForAlarm(to: calm ? 0.45 : 0.7)
        stopPreview()
        activateSession()
        guard let url = Self.url(forFile: fileName) ?? Self.url(forFile: AlarmSound.default.fileName) else {
#if DEBUG
            print("RingtonePlayer: ringtone file missing from bundle: \(fileName)")
#endif
            return
        }
        do {
            let player = try AVAudioPlayer(contentsOf: url)
            player.numberOfLoops = -1          // loop until stopped
            player.volume = 1.0
            player.prepareToPlay()
            player.play()
            ringPlayer = player
            isRinging = true
        } catch {
#if DEBUG
            print("RingtonePlayer: failed to start ringtone — \(error)")
#endif
        }
    }

    /// Momentarily drop the ringtone's volume so a short feedback sound
    /// (the rep dings) is clearly LOUDER than the alarm, then fade back up.
    /// Safe to call repeatedly — overlapping ducks just extend each other.
    /// (System volume stays boosted; only our own player dips.)
    func duck(for duration: TimeInterval) {
        guard isRinging, let player = ringPlayer else { return }
        unduckWorkItem?.cancel()
        player.setVolume(0.15, fadeDuration: 0.04)
        let item = DispatchWorkItem { [weak self] in
            self?.ringPlayer?.setVolume(1.0, fadeDuration: 0.30)
        }
        unduckWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: item)
    }

    /// Stop the loud ringtone (called the moment the pushups are completed).
    func stopRinging() {
        unduckWorkItem?.cancel()
        unduckWorkItem = nil
        ringPlayer?.stop()
        ringPlayer = nil
        isRinging = false
        SystemVolume.shared.restore()   // put the user's pre-alarm volume back
        deactivateSessionIfIdle()
    }

    // MARK: - Preview (sound picker)

    /// Play a sound once, loudly, for the picker. Stops any prior preview.
    func preview(fileName: String) {
        stopPreview()
        activateSession()
        guard let url = Self.url(forFile: fileName) else {
#if DEBUG
            print("RingtonePlayer: preview file missing from bundle: \(fileName)")
#endif
            return
        }
        do {
            let player = try AVAudioPlayer(contentsOf: url)
            player.numberOfLoops = 0
            player.volume = 1.0
            player.prepareToPlay()
            player.play()
            previewPlayer = player
        } catch {
#if DEBUG
            print("RingtonePlayer: failed to preview — \(error)")
#endif
        }
    }

    func stopPreview() {
        previewPlayer?.stop()
        previewPlayer = nil
        deactivateSessionIfIdle()
    }

    // MARK: - Bundle lookup

    /// Look up a bundled resource given a full file name like "radar.wav".
    private static func url(forFile fileName: String) -> URL? {
        let name = (fileName as NSString).deletingPathExtension
        let ext = (fileName as NSString).pathExtension
        return Bundle.main.url(forResource: name, withExtension: ext.isEmpty ? nil : ext)
    }
}
