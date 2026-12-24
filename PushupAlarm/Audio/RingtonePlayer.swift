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
    /// Returns false when iOS refused the session (it does for an app that
    /// tries to start audio from the background without leave to).
    @discardableResult
    private func activateSession() -> Bool {
        sessionRelease?.cancel()
        sessionRelease = nil
        observeSessionEvents()
        let session = AVAudioSession.sharedInstance()
        do {
            // .playback ignores the mute switch. .duckOthers quiets other audio
            // instead of stopping it. We intentionally do NOT use .mixWithOthers
            // so the alarm owns the output route.
            try session.setCategory(.playback, mode: .default, options: [.duckOthers])
            try session.setActive(true)
            return true
        } catch {
            AlarmEngine.trace("audio session refused: \(error.localizedDescription)")
            return false
        }
    }

    private var sessionObservers: [NSObjectProtocol] = []

    /// A phone call, Siri or another app's audio interrupts the ring; the
    /// audio system itself can restart. The ring comes back the moment
    /// either is over, rather than on the engine watchdog's next tick.
    private func observeSessionEvents() {
        guard sessionObservers.isEmpty else { return }
        let center = NotificationCenter.default
        sessionObservers.append(center.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { note in
                let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                guard raw == AVAudioSession.InterruptionType.ended.rawValue else { return }
                MainActor.assumeIsolated { RingtonePlayer.shared.resumeAfterInterruption(rebuild: false) }
            })
        sessionObservers.append(center.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { RingtonePlayer.shared.resumeAfterInterruption(rebuild: true) }
            })
    }

    private func resumeAfterInterruption(rebuild: Bool) {
        guard isRinging, let request = ringRequest else { return }
        AlarmEngine.trace("ring: resuming after \(rebuild ? "an audio reset" : "an interruption")")
        if rebuild { ringPlayer = nil }   // players do not survive a reset
        startRinging(fileName: request.fileName, calm: request.calm)
    }

    /// What the current ring was asked to play (nil when silent).
    private var ringRequest: (fileName: String, calm: Bool)?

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
    /// `calm` is the bedtime alarm: the iPhone's volume is held lower (45 %
    /// instead of 75 %) so a soft tone stays soft.
    ///
    /// The ring is ALWAYS at full strength from its first instant, at one
    /// fixed system volume that the buttons cannot move (see
    /// `SystemVolume.lockForAlarm`). There is no fade-in anywhere.
    ///
    /// Returns whether the tone is ACTUALLY playing when this returns. The
    /// engine relies on that: it only stands the system's own alarm down
    /// once ours is confirmed audible (see `AlarmEngine.beginRinging`).
    @discardableResult
    func startRinging(fileName: String = AlarmSound.default.fileName, calm: Bool = false) -> Bool {
        let level = calm ? SystemVolume.calmLevel : SystemVolume.alarmLevel
        // Re-assert rather than early-return on `isRinging`: if something (e.g.
        // the camera starting) silenced the player, this restarts it. No-op only
        // when audio is genuinely still playing.
        if let player = ringPlayer, player.isPlaying {
            // Hold the volume — on every call, including the watchdog's:
            // cheap, and it re-arms the lock if anything dropped it.
            SystemVolume.shared.lockForAlarm(at: level)
            return true
        }
        stopPreview()
        let sessionUp = activateSession()
        // The lock goes on BEFORE the first sample: the ring starts at its
        // fixed level, not at whatever the phone was left on.
        SystemVolume.shared.lockForAlarm(at: level)
        // A player that was silenced (an interruption, the camera starting)
        // is resumed where it was; otherwise the user's sound — or, if that
        // file cannot be opened or will not start (a damaged or protected
        // import), the Classic tone. An alarm NEVER rings in silence because
        // of the file behind it.
        var candidate: (AVAudioPlayer, String)?
        if let player = ringPlayer, let file = ringingFile, ringRequest?.fileName == fileName {
            candidate = (player, file)
        }
        if candidate == nil || !(candidate!.0.play()) {
            candidate = Self.loopingPlayer(for: song.map { [$0, fileName] } ?? [fileName])
        }
        guard let (player, played) = candidate, player.isPlaying || player.play() else {
            AlarmEngine.trace("ring: could NOT start \(fileName) (session \(sessionUp ? "up" : "refused"))")
            // Nothing is ringing: do not leave the phone's volume held, and
            // do not claim a ring. The caller keeps the system alarm armed.
            if !isRinging { SystemVolume.shared.restore() }
            return false
        }
        ringRequest = (fileName, calm)
        player.volume = (ducked ? Self.duckedVolume : 1) * compensation
        ringPlayer = player
        ringingFile = played
        isRinging = true
        AlarmEngine.trace("ring: playing \(played)\(played == fileName ? "" : " (FALLBACK for \(fileName))") "
                          + String(format: "%.1fs loop, volume %.2f, started=%d",
                                   player.duration, player.volume, player.isPlaying ? 1 : 0))
        #if DEBUG
        startVolumeTrace()
        #endif
        return player.isPlaying
    }

    /// Is the ring audible right now?
    var isAudible: Bool { ringPlayer?.isPlaying ?? false }

    // MARK: - Gain (rep-ding duck × volume-lock compensation)

    /// Cancels a system volume that sits ABOVE the lock until the lock has
    /// put it back (1 = nothing to cancel). See `VolumeLockPolicy`.
    private var compensation: Float = 1
    private var ducked = false

    func setCompensation(_ gain: Float) {
        guard gain != compensation else { return }
        compensation = gain
        // Applied at once, not faded: the whole point is to beat the press.
        // (A duck fade in flight is simply cut to its end value.)
        ringPlayer?.volume = (ducked ? Self.duckedVolume : 1) * gain
    }

    /// The file the ring is actually playing right now (nil when silent).
    /// Differs from the requested one only when the fallback kicked in.
    private(set) var ringingFile: String?

    /// A looping player for the first of `files` that is PROVEN to open and
    /// hold audio, else one for the Classic tone. Returns the file it
    /// settled on.
    private static func loopingPlayer(for files: [String]) -> (AVAudioPlayer, String)? {
        var tried = Set<String>()
        for candidate in files + [AlarmSound.default.fileName] where tried.insert(candidate).inserted {
            guard let url = url(forFile: candidate) else {
                AlarmEngine.trace("ring: \(candidate) not found")
                continue
            }
            do {
                let player = try AppAudioPlayer(contentsOf: url)
                player.numberOfLoops = -1          // loop until stopped
                guard player.duration > 0.02, player.prepareToPlay() else {
                    AlarmEngine.trace("ring: \(candidate) opened but holds no playable audio")
                    continue
                }
                return (player, candidate)
            } catch {
                AlarmEngine.trace("ring: \(candidate) failed to open: \(error.localizedDescription)")
            }
        }
        return nil
    }

    #if DEBUG
    /// `-debugTraceVolume 1`: print the ring player's volume every half
    /// second, so the dips for rep dings can be checked from the console.
    private var volumeTrace: Timer?
    private func startVolumeTrace() {
        guard UserDefaults.standard.bool(forKey: "debugTraceVolume"), volumeTrace == nil else { return }
        let started = Date()
        volumeTrace = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, let player = self.ringPlayer, self.isRinging else {
                    timer.invalidate(); self?.volumeTrace = nil; return
                }
                DebugHooks.log(String(format: "🔊 t=%5.1f volume=%.2f system=%.2f playing=%d",
                             Date().timeIntervalSince(started), player.volume,
                             AVAudioSession.sharedInstance().outputVolume, player.isPlaying ? 1 : 0))
            }
        }
    }
    #endif

    /// Momentarily drop the ringtone's volume so a short feedback sound
    /// (the rep dings) is clearly LOUDER than the alarm, then fade back up.
    /// Safe to call repeatedly — overlapping ducks just extend each other.
    /// (System volume stays locked; only our own player dips.)
    func duck(for duration: TimeInterval) {
        guard isRinging, let player = ringPlayer else { return }
        unduckWorkItem?.cancel()
        ducked = true
        player.setVolume(Self.duckedVolume * compensation, fadeDuration: 0.04)
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.ducked = false
                self.ringPlayer?.setVolume(self.compensation, fadeDuration: 0.30)
            }
        }
        unduckWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: item)
    }

    /// Stop the loud ringtone (called the moment the pushups are completed).
    func stopRinging() {
        unduckWorkItem?.cancel()
        unduckWorkItem = nil
        ducked = false
        ringRequest = nil
        song = nil
        if let player = ringPlayer {
            // Silent at once; the (blocking) teardown happens off the main
            // thread so the success screen is responsive immediately.
            player.volume = 0
            DispatchQueue.global(qos: .userInitiated).async { player.stop() }
        }
        ringPlayer = nil
        ringingFile = nil
        isRinging = false
        SystemVolume.shared.restore()   // put the user's pre-alarm volume back
        deactivateSessionIfIdle()
    }

    // MARK: - Dance mode's song

    /// The song dance mode wants during this ring. It takes the alarm
    /// tone's place in the SAME player slot, so everything that protects
    /// the ring — the volume lock, the watchdog, coming back after a call,
    /// falling back when a file won't play — protects the song too.
    private var song: String?

    /// Swap the ring over to a song. If the song can't be played the alarm
    /// simply keeps ringing with its own tone.
    func setRingSong(_ fileName: String) {
        guard song != fileName else { return }
        song = fileName
        guard isRinging, ringPlayer?.isPlaying == true, ringingFile != fileName else { return }
        // Opening a song takes a moment, and the dance floor is about to
        // draw its first frame: load it aside, and swap when it is ready.
        // The alarm's own tone rings on until then.
        guard let url = Self.url(forFile: fileName) else { return }
        Task {
            guard let player = await Task.detached(priority: .userInitiated, operation: { LoadedSong(url) }).value.player else {
                AlarmEngine.trace("ring: the dance song \(fileName) won't play; the alarm tone goes on")
                return
            }
            // The alarm may have ended, or another song been picked, meanwhile.
            guard isRinging, song == fileName, ringPlayer?.isPlaying == true, ringingFile != fileName else { return }
            player.volume = (ducked ? Self.duckedVolume : 1) * compensation
            guard player.play() else { return }
            let old = ringPlayer
            ringPlayer = player
            ringingFile = fileName
            DispatchQueue.global(qos: .userInitiated).async { old?.stop() }
            AlarmEngine.trace("ring: now playing the dance song \(fileName)")
        }
    }

    /// A looping player opened away from the main thread and then handed to
    /// it, used by nobody else in between. Nil when the file holds no audio.
    private struct LoadedSong: @unchecked Sendable {
        let player: AVAudioPlayer?
        nonisolated init(_ url: URL) {
            let player = try? AppAudioPlayer(contentsOf: url)
            player?.numberOfLoops = -1
            self.player = player.flatMap { $0.duration > 0.02 && $0.prepareToPlay() ? $0 : nil }
        }
    }

    /// Practice and try-outs: the song on its own, looping, at the phone's
    /// normal volume.
    func startPracticeSong(_ fileName: String) {
        guard !isRinging else { return }
        if preview(fileName: fileName) || preview(fileName: DanceTrack.all[0].fileName) {
            previewPlayer?.numberOfLoops = -1
        }
    }

    /// Where the song is, in seconds: what the lights and Wakey dance to.
    var songTime: TimeInterval? {
        let player = isRinging ? ringPlayer : previewPlayer
        guard let player, player.isPlaying else { return nil }
        return player.currentTime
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

    /// The ring's level under a rep ding.
    private static let duckedVolume: Float = 0.15

    /// Play a sound for the picker (looping, so the seam is audible too).
    /// Stops any prior preview. False when the file cannot be played.
    @discardableResult
    func preview(fileName: String) -> Bool {
        previewPlayer?.stop()
        previewPlayer = nil
        if !previewSessionOpen { activateSession() }
        guard let url = Self.url(forFile: fileName),
              let player = try? AppAudioPlayer(contentsOf: url),
              player.duration > 0.02 else {
            return false
        }
        // A short tone loops so its seam can be judged; a song plays once.
        player.numberOfLoops = player.duration < 60 ? 2 : 0
        player.volume = 1
        player.prepareToPlay()
        guard player.play() else { return false }
        previewPlayer = player
        return true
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
