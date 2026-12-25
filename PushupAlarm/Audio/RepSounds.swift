import Foundation
import AVFoundation

/// The tiny feedback blips of the challenges:
///
///   • `bottom()` — a deeper, longer, very mellow ding the instant the
///     bottom position registers ("that one counted, now push back up").
///   • `rep()` — a single short, brighter **check-off** ding when the top is
///     reached and the rep is counted;
///   • `point()` / `crash()` — the flying game: through a pipe, into a pipe.
///
/// The tones are synthesized in memory at init (`EffectTones`) — no
/// bundled assets, nothing to forget in a build — and played through
/// pre-prepared `AVAudioPlayer`s so the latency from "position reached" to
/// "sound heard" is a few milliseconds.
///
/// ## Audio session
/// During an alarm the challenge runs while `RingtonePlayer` already owns an
/// active `.playback` session (loud, ignores the silent switch); these blips
/// just play into it — and `play` momentarily DUCKS the ringtone (via
/// `RingtonePlayer.duck`) so each ding is clearly louder than the alarm. When no alarm is ringing (a practice
/// run), a `.playback` session with `.mixWithOthers` is activated on first
/// play so the blips are audible even with the silent switch on, without
/// stopping the user's music.
@MainActor
final class RepSounds {
    static let shared = RepSounds()

    private let bottomPlayer: AVAudioPlayer?
    private let repPlayer: AVAudioPlayer?
    private let pointPlayer: AVAudioPlayer?
    private let crashPlayer: AVAudioPlayer?

    private init() {
        bottomPlayer = Self.player(EffectTones.bottom())
        repPlayer = Self.player(EffectTones.rep())
        pointPlayer = Self.player(EffectTones.point())
        crashPlayer = Self.player(EffectTones.crash())
    }

    /// Ding — the bottom position just registered.
    func bottom() { play(bottomPlayer, "bottom") }

    /// Check-off — back at the top, one rep counted.
    func rep() { play(repPlayer, "rep") }

    /// Bling — the flying game: through a pipe, one point.
    func point() { play(pointPlayer, "point", for: 0.35) }

    /// Bonk — the flying game's crash; the score is back to zero.
    func crash() { play(crashPlayer, "crash") }

    private func play(_ player: AVAudioPlayer?, _ name: String, for length: TimeInterval = 0.65) {
        guard let player else { return }
        #if DEBUG
        DebugHooks.log("🔔 effect \(name) over “\(RingtonePlayer.shared.debugNowPlaying)”")
        #endif
        // If the alarm is ringing its .playback session is already active
        // and MUST NOT be reconfigured mid-ring — instead, dip the ringtone
        // for the length of the ding so the ding is clearly the louder of
        // the two. Otherwise make sure the blips are audible over the
        // silent switch.
        if RingtonePlayer.shared.isRinging || RingtonePlayer.shared.isPlayingPracticeMusic {
            RingtonePlayer.shared.duck(for: length)
        } else {
            // Re-apply only when needed: a ring in between switches the
            // session to `.duckOthers` (RingtonePlayer), which would otherwise
            // keep ducking the user's music on every practice ding.
            let session = AVAudioSession.sharedInstance()
            if session.category != .playback || !session.categoryOptions.contains(.mixWithOthers) {
                try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            }
            try? session.setActive(true)
        }
        player.currentTime = 0
        player.volume = 1.0
        player.play()
    }

    private static func player(_ samples: [Float]) -> AVAudioPlayer? {
        let player = try? AppAudioPlayer(data: EffectTones.wav(samples), fileTypeHint: AVFileType.wav.rawValue)
        player?.prepareToPlay()
        return player
    }
}
