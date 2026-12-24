import Foundation
import AVFoundation

/// The tiny feedback blips of the challenges:
///
///   • `bottom()` — a deeper, longer, very mellow ding the instant the
///     bottom position registers ("that one counted, now push back up").
///   • `rep()` — a single short, brighter **check-off** ding when the top is
///     reached and the rep is counted.
///
/// Both tones are synthesized in memory at init (16-bit mono WAV) — no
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
    private let crashPlayer: AVAudioPlayer?

    private init() {
        // Bottom: the deeper, longer, softer ding — a mellow C5 bell that
        // rings out slowly (like a small gong).
        bottomPlayer = Self.makePlayer(
            start: 523.25, end: 523.25, duration: 0.80,      // C5, steady
            decayRate: 4.0, partialRatio: 2.0, partialLevel: 0.10)
        // Rep counted: the shorter, brighter (but still warm) ding — a
        // gentle marimba-like A5. Clearly different from the bottom bell.
        repPlayer = Self.makePlayer(
            start: 880.00, end: 880.00, duration: 0.42)      // A5, steady
        // Flew into a pipe: a soft comic "bonk", falling a fifth.
        crashPlayer = Self.makePlayer(
            start: 330.00, end: 155.56, duration: 0.45,
            decayRate: 7.0, partialRatio: 1.5, partialLevel: 0.30)
        crashPlayer?.prepareToPlay()
        bottomPlayer?.prepareToPlay()
        repPlayer?.prepareToPlay()
    }

    /// Ding — the bottom position just registered.
    func bottom() { play(bottomPlayer) }

    /// Check-off — back at the top, one rep counted.
    func rep() { play(repPlayer) }

    /// Bonk — the flying game's crash; the score is back to zero.
    func crash() { play(crashPlayer) }

    private func play(_ player: AVAudioPlayer?) {
        guard let player else { return }
        // If the alarm is ringing its .playback session is already active
        // and MUST NOT be reconfigured mid-ring — instead, dip the ringtone
        // for the length of the ding so the ding is clearly the louder of
        // the two. Otherwise make sure the blips are audible over the
        // silent switch.
        if RingtonePlayer.shared.isRinging {
            RingtonePlayer.shared.duck(for: 0.65)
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

    // MARK: - Tone synthesis

    /// Build a player for one soft chime: a raised-cosine attack (no click),
    /// a slow exponential decay, a pair of barely-detuned fundamentals (the
    /// gentle shimmer of a struck tine, instead of a sterile beep), and only
    /// a hint of one upper partial — warm and round rather than sharp.
    ///
    /// `start`/`end` set the pitch (equal = a steady note; different = a
    /// smooth sweep over the first ~90 ms). `decayRate` sets how slowly the
    /// tail fades (lower = longer, mellower ring). `partialRatio`/`Level`
    /// shape the one upper partial: 2.0 (the octave) is round and bell-like,
    /// 3.0 (the twelfth) is brighter. Phase is accumulated sample-by-sample
    /// so everything is perfectly continuous — no steps, no clicks.
    private static func makePlayer(
        start: Double, end: Double, duration: Double,
        decayRate: Double = 6.0,
        partialRatio: Double = 3.0, partialLevel: Double = 0.12
    ) -> AVAudioPlayer? {
        let sampleRate = 44_100.0
        let glideTime = 0.09
        var samples: [Float] = []
        let count = Int(duration * sampleRate)
        var phase = 0.0        // main fundamental
        var phaseD = 0.0       // detuned twin
        var phaseH = 0.0       // upper partial
        for i in 0..<count {
            let t = Double(i) / sampleRate
            // 12 ms raised-cosine attack — completely click-free.
            let attack = t >= 0.012 ? 1.0 : 0.5 - 0.5 * cos(.pi * t / 0.012)
            // Slow decay; the tail fades instead of getting cut off.
            let decay = exp(-t * decayRate)
            // Exponential pitch sweep start → end over the glide window.
            let sweep = min(1.0, t / glideTime)
            let f = start * pow(end / start, sweep)
            phase  += 2 * .pi * f / sampleRate
            phaseD += 2 * .pi * f * 1.004 / sampleRate
            phaseH += 2 * .pi * f * partialRatio / sampleRate
            let v = 0.5 * sin(phase)
                + 0.5 * sin(phaseD)
                + partialLevel * exp(-t * 16.0) * sin(phaseH)
            samples.append(Float(v * attack * decay * 0.85))
        }
        // 120 ms of silence so the tail never clips at the buffer edge.
        samples.append(contentsOf: [Float](repeating: 0, count: Int(0.12 * sampleRate)))

        let data = wavData(samples: samples, sampleRate: Int(sampleRate))
        return try? AppAudioPlayer(data: data, fileTypeHint: AVFileType.wav.rawValue)
    }

    /// Wrap raw mono float samples into a 16-bit PCM WAV blob.
    private static func wavData(samples: [Float], sampleRate: Int) -> Data {
        var pcm = Data(capacity: samples.count * 2)
        for s in samples {
            let clamped = max(-1, min(1, s))
            var v = Int16(clamped * Float(Int16.max)).littleEndian
            withUnsafeBytes(of: &v) { pcm.append(contentsOf: $0) }
        }
        func le32(_ v: Int) -> Data { withUnsafeBytes(of: UInt32(v).littleEndian) { Data($0) } }
        func le16(_ v: Int) -> Data { withUnsafeBytes(of: UInt16(v).littleEndian) { Data($0) } }
        var d = Data()
        d.append(contentsOf: Array("RIFF".utf8)); d.append(le32(36 + pcm.count))
        d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); d.append(le32(16))
        d.append(le16(1))                    // PCM
        d.append(le16(1))                    // mono
        d.append(le32(sampleRate))
        d.append(le32(sampleRate * 2))       // byte rate
        d.append(le16(2))                    // block align
        d.append(le16(16))                   // bits per sample
        d.append(contentsOf: Array("data".utf8)); d.append(le32(pcm.count))
        d.append(pcm)
        return d
    }
}
