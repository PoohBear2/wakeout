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
        sessionRelease?.cancel()
        sessionRelease = nil
        let session = AVAudioSession.sharedInstance()
        do {
            // .playback ignores the mute switch. .duckOthers quiets other audio
            // instead of stopping it. We intentionally do NOT use .mixWithOthers
            // so the alarm owns the output route.
            try session.setCategory(.playback, mode: .default, options: [.duckOthers])
            try session.setActive(true)
        } catch {
        }
    }

    private var isIdle: Bool { !isRinging && previewPlayer == nil && !previewSessionOpen }
    private var sessionRelease: DispatchWorkItem?

    /// Release the session only when nothing needs it — a moment LATER, and
    /// OFF the main thread. `setActive(false)` is a blocking call, and it
    /// blocks longest while audio is still running: the last rep's ding is
    /// playing at the exact moment the alarm stops, so releasing the session
    /// right there stalled the main thread just as the success screen
    /// appeared (the Done button could not be pressed). Waiting a second
    /// lets the ding finish; doing it on a background queue means even a
    /// slow release never touches the UI.
    private func deactivateSessionIfIdle() {
        sessionRelease?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.isIdle else { return }
                self.sessionRelease = nil
                DispatchQueue.global(qos: .utility).async {
                    try? AVAudioSession.sharedInstance()
                        .setActive(false, options: [.notifyOthersOnDeactivation])
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated {
                            // Something started in the meantime (a new ring,
                            // a preview): it needs the session back.
                            if !self.isIdle { self.activateSession() }
                        }
                    }
                }
            }
        }
        sessionRelease = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: work)
    }

    // MARK: - Loud ringtone (the challenge's unstoppable ring)

    /// Start the loud, looping alarm tone using the given bundle file. Safe to
    /// call repeatedly (the sound is locked in for the duration of a ring).
    /// `calm` is the bedtime alarm: the volume floor is lower (45 % instead
    /// of 70 %) so a soft tone stays soft.
    /// When the current ring (first) started — the gentle wake-up ramp is
    /// measured from here, so a watchdog restart mid-ramp resumes at the
    /// right loudness instead of dropping back to a whisper.
    private var ringStartedAt: Date?
    private var rampSeconds: TimeInterval = 0

    /// `fadeIn` > 0 is Gentle wake-up: the tone starts near-silent and
    /// ramps to full volume over that many seconds.
    func startRinging(fileName: String = AlarmSound.default.fileName, calm: Bool = false,
                      fadeIn: TimeInterval = 0) {
        // Re-assert rather than early-return on `isRinging`: if something (e.g.
        // the camera starting) silenced the player, this restarts it. No-op only
        // when audio is genuinely still playing.
        if let player = ringPlayer, player.isPlaying { return }
        if !isRinging || ringStartedAt == nil {
            ringStartedAt = Date()
            rampSeconds = fadeIn
        }
        // Bring the media volume up so a phone left at 0 still rings — ONCE
        // per (re)start, not on every watchdog tick: re-pinning the level
        // every 2 s fought the hardware buttons for the whole challenge and
        // is the kind of behaviour App Review flags. See SystemVolume.
        SystemVolume.shared.boostForAlarm(to: calm ? 0.45 : 0.7)
        stopPreview()
        activateSession()
        guard let url = Self.url(forFile: fileName) ?? Self.url(forFile: AlarmSound.default.fileName) else {
            return
        }
        do {
            let player = try AVAudioPlayer(contentsOf: url)
            player.numberOfLoops = -1          // loop until stopped
            player.prepareToPlay()
            // Gentle wake-up: pick up the ramp where it left off.
            let elapsed = Date().timeIntervalSince(ringStartedAt ?? Date())
            if rampSeconds > 0, elapsed < rampSeconds {
                let progress = Float(elapsed / rampSeconds)
                player.volume = max(0.05, progress)
                player.play()
                player.setVolume(1.0, fadeDuration: rampSeconds - elapsed)
            } else {
                player.volume = 1.0
                player.play()
            }
            ringPlayer = player
            isRinging = true
            #if DEBUG
            startVolumeTrace()
            #endif
        } catch {
        }
    }

    #if DEBUG
    /// `-debugTraceVolume 1`: print the ring player's volume every half
    /// second, so the gentle wake-up ramp (and the dips for rep dings) can
    /// be checked from the console.
    private var volumeTrace: Timer?
    private func startVolumeTrace() {
        guard UserDefaults.standard.bool(forKey: "debugTraceVolume"), volumeTrace == nil else { return }
        let started = Date()
        volumeTrace = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, let player = self.ringPlayer, self.isRinging else {
                    timer.invalidate(); self?.volumeTrace = nil; return
                }
                DebugHooks.log(String(format: "🔊 t=%5.1f volume=%.2f ramp=%.2f playing=%d",
                             Date().timeIntervalSince(started), player.volume, self.rampLevel(), player.isPlaying ? 1 : 0))
            }
        }
    }
    #endif

    /// Momentarily drop the ringtone's volume so a short feedback sound
    /// (the rep dings) is clearly LOUDER than the alarm, then fade back up.
    /// Safe to call repeatedly — overlapping ducks just extend each other.
    /// (System volume stays boosted; only our own player dips.)
    ///
    /// Gentle wake-up aware: the dip is relative to wherever the ramp is
    /// right now, and afterwards the ring returns to the RAMP — not to full
    /// volume. (It used to restore to 1.0, so the first rep's ding ended a
    /// five-minute fade-in on the spot.)
    func duck(for duration: TimeInterval) {
        guard isRinging, let player = ringPlayer else { return }
        unduckWorkItem?.cancel()
        player.setVolume(min(0.15, rampLevel() * 0.4), fadeDuration: 0.04)
        let item = DispatchWorkItem { [weak self] in
            self?.resumeRamp()
        }
        unduckWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: item)
    }

    /// Where the gentle wake-up ramp says the volume should be right now
    /// (1 when there is no ramp, or once it has finished).
    private func rampLevel() -> Float {
        guard rampSeconds > 0, let start = ringStartedAt else { return 1 }
        let progress = Float(Date().timeIntervalSince(start) / rampSeconds)
        return min(1, max(0.05, progress))
    }

    /// Come back up to the ramp's current level, then keep climbing to full
    /// volume over whatever is left of it.
    private func resumeRamp() {
        guard let player = ringPlayer else { return }
        let level = rampLevel()
        player.setVolume(level, fadeDuration: 0.30)
        guard level < 1, let start = ringStartedAt else { return }
        let item = DispatchWorkItem { [weak self] in
            guard let self, let player = self.ringPlayer else { return }
            let left = self.rampSeconds - Date().timeIntervalSince(start)
            player.setVolume(1.0, fadeDuration: max(0.1, left))
        }
        unduckWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.32, execute: item)
    }

    /// Stop the loud ringtone (called the moment the pushups are completed).
    func stopRinging() {
        unduckWorkItem?.cancel()
        unduckWorkItem = nil
        if let player = ringPlayer {
            // Silent at once; the (blocking) teardown happens off the main
            // thread so the success screen is responsive immediately.
            player.volume = 0
            DispatchQueue.global(qos: .userInitiated).async { player.stop() }
        }
        ringPlayer = nil
        isRinging = false
        ringStartedAt = nil
        rampSeconds = 0
        SystemVolume.shared.restore()   // put the user's pre-alarm volume back
        deactivateSessionIfIdle()
    }

    // MARK: - Preview (sound picker)

    /// While the sound picker is open the audio session stays active between
    /// previews: re-activating it on every tap was the ~200 ms delay before
    /// each sound started.
    private var previewSessionOpen = false

    func beginPreviewSession() {
        previewSessionOpen = true
        activateSession()
    }

    func endPreviewSession() {
        previewSessionOpen = false
        stopPreview()
    }

    /// Play a sound for the picker (looping, so the seam is audible too).
    /// Stops any prior preview.
    func preview(fileName: String) {
        previewPlayer?.stop()
        previewPlayer = nil
        if !previewSessionOpen { activateSession() }
        guard let url = Self.url(forFile: fileName) else {
            return
        }
        do {
            let player = try AVAudioPlayer(contentsOf: url)
            player.numberOfLoops = 2          // long enough to judge it
            player.volume = 1.0
            player.prepareToPlay()
            player.play()
            previewPlayer = player
        } catch {
        }
    }

    /// Whether a picker preview is currently audible.
    var isPreviewing: Bool { previewPlayer?.isPlaying ?? false }

    func stopPreview() {
        previewPlayer?.stop()
        previewPlayer = nil
        if !previewSessionOpen { deactivateSessionIfIdle() }
    }

    // MARK: - Bundle lookup

    /// Look up a bundled resource given a full file name like "radar.wav".
    /// Imported ("My own") sounds aren't in the bundle: they live in the
    /// custom sounds folder, which is checked second.
    private static func url(forFile fileName: String) -> URL? {
        let name = (fileName as NSString).deletingPathExtension
        let ext = (fileName as NSString).pathExtension
        if let bundled = Bundle.main.url(forResource: name, withExtension: ext.isEmpty ? nil : ext) {
            return bundled
        }
        let custom = AlarmSound.customDirectory.appendingPathComponent(fileName)
        return FileManager.default.fileExists(atPath: custom.path) ? custom : nil
    }
}
