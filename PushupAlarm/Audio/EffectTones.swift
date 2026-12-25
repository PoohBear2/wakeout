import Foundation

/// The feedback sounds themselves, as samples: plain arithmetic, so they can
/// be measured without playing them (Tests/SoundTests/effects.sh).
enum EffectTones {
    static let sampleRate = 44_100.0

    /// The deeper, longer, softer ding — a mellow C5 bell that rings out
    /// slowly (like a small gong).
    static func bottom() -> [Float] {
        chime(start: 523.25, end: 523.25, duration: 0.80, decayRate: 4.0, partialRatio: 2.0, partialLevel: 0.10)
    }

    /// The shorter, brighter (but still warm) ding — a gentle marimba-like
    /// A5. Clearly different from the bottom bell.
    static func rep() -> [Float] { chime(start: 880, end: 880, duration: 0.42) }

    /// Through a pipe: a quick, happy two-note hop up (D6, then A6).
    static func point() -> [Float] {
        let first = chime(start: 1174.66, end: 1174.66, duration: 0.10, decayRate: 14, partialRatio: 2, partialLevel: 0.35, tail: 0)
        let second = chime(start: 1760, end: 1760, duration: 0.36, decayRate: 9, partialRatio: 2, partialLevel: 0.40)
        return mix([(0, first), (0.075, second)], peak: 0.92)
    }

    /// Into a pipe: a knock, and a springy "boi-oing" falling away under it.
    /// Kept above 200 Hz where it matters — a phone's speaker has no bass.
    static func crash() -> [Float] {
        let count = Int(0.55 * sampleRate)
        var samples: [Float] = []
        var spring = 0.0, knock = 0.0, noise: UInt32 = 0x2545F491, dull = 0.0
        for i in 0..<count {
            let t = Double(i) / sampleRate
            // The spring: 520 → 210 Hz with a wobble that slows down.
            let glide = 210 + 310 * exp(-t * 7)
            spring += 2 * .pi * glide * (1 + 0.10 * exp(-t * 3) * sin(2 * .pi * 17 * t)) / sampleRate
            let boing = (sin(spring) + 0.45 * sin(2 * spring) + 0.25 * sin(3 * spring)) * exp(-t * 6.5) * min(1, t / 0.006)
            // The knock: a very short low thump and a puff of dull noise.
            knock += 2 * .pi * (150 + 260 * exp(-t * 55)) / sampleRate
            noise ^= noise << 13; noise ^= noise >> 17; noise ^= noise << 5
            dull += 0.22 * (Double(noise) / Double(UInt32.max) * 2 - 1 - dull)
            let thump = (sin(knock) + 1.6 * dull) * exp(-t * 38) * min(1, t / 0.0015)
            // Leaned on, like a cartoon boing: loud for its peak level.
            samples.append(Float(tanh(2.6 * (0.62 * boing + 0.55 * thump))))
        }
        return mix([(0, samples)], peak: 0.80)
    }

    /// One soft chime: a raised-cosine attack (no click), a slow exponential
    /// decay, a pair of barely-detuned fundamentals (the gentle shimmer of a
    /// struck tine, instead of a sterile beep), and only a hint of one upper
    /// partial — warm and round rather than sharp.
    ///
    /// `start`/`end` set the pitch (equal = a steady note; different = a
    /// smooth sweep over the first ~90 ms). `decayRate` sets how slowly the
    /// tail fades (lower = longer, mellower ring). `partialRatio`/`Level`
    /// shape the one upper partial: 2.0 (the octave) is round and bell-like,
    /// 3.0 (the twelfth) is brighter. Phase is accumulated sample-by-sample
    /// so everything is perfectly continuous — no steps, no clicks.
    static func chime(start: Double, end: Double, duration: Double, decayRate: Double = 6.0,
                      partialRatio: Double = 3.0, partialLevel: Double = 0.12, tail: Double = 0.12) -> [Float] {
        let glideTime = 0.09
        var samples: [Float] = []
        var phase = 0.0        // main fundamental
        var phaseD = 0.0       // detuned twin
        var phaseH = 0.0       // upper partial
        for i in 0..<Int(duration * sampleRate) {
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
            let v = 0.5 * sin(phase) + 0.5 * sin(phaseD) + partialLevel * exp(-t * 16.0) * sin(phaseH)
            samples.append(Float(v * attack * decay * 0.85))
        }
        // A little silence so the tail never clips at the buffer edge.
        samples.append(contentsOf: [Float](repeating: 0, count: Int(tail * sampleRate)))
        return samples
    }

    /// Sounds laid over each other (start time in seconds), brought to one
    /// peak level, the last few milliseconds eased to nothing.
    private static func mix(_ parts: [(at: Double, samples: [Float])], peak: Float) -> [Float] {
        var out = [Float](repeating: 0, count: parts.map { Int($0.at * sampleRate) + $0.samples.count }.max() ?? 0)
        for part in parts {
            let from = Int(part.at * sampleRate)
            for (i, v) in part.samples.enumerated() { out[from + i] += v }
        }
        let top = max(out.map(abs).max() ?? 1, 0.001), ease = min(out.count, 400)
        for i in out.indices {
            out[i] *= peak / top
            if out.count - i < ease { out[i] *= Float(out.count - 1 - i) / Float(ease) }
        }
        return out
    }

    /// Raw mono samples as a 16-bit PCM WAV file.
    static func wav(_ samples: [Float]) -> Data {
        var pcm = Data(capacity: samples.count * 2)
        for s in samples {
            var v = Int16(max(-1, min(1, s)) * Float(Int16.max)).littleEndian
            withUnsafeBytes(of: &v) { pcm.append(contentsOf: $0) }
        }
        func le32(_ v: Int) -> Data { withUnsafeBytes(of: UInt32(v).littleEndian) { Data($0) } }
        func le16(_ v: Int) -> Data { withUnsafeBytes(of: UInt16(v).littleEndian) { Data($0) } }
        let rate = Int(sampleRate)
        var d = Data()
        d.append(contentsOf: Array("RIFF".utf8)); d.append(le32(36 + pcm.count))
        d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); d.append(le32(16))
        d.append(le16(1))                    // PCM
        d.append(le16(1))                    // mono
        d.append(le32(rate))
        d.append(le32(rate * 2))             // byte rate
        d.append(le16(2))                    // block align
        d.append(le16(16))                   // bits per sample
        d.append(contentsOf: Array("data".utf8)); d.append(le32(pcm.count))
        d.append(pcm)
        return d
    }
}
