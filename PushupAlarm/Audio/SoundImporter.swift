import Foundation
import AVFoundation
import Accelerate

/// Why a picked file could not become an alarm sound. Each case reads as a
/// sentence the user can act on.
enum SoundImportError: LocalizedError, Equatable {
    case unreadable      // couldn't be copied out of Files / iCloud
    case notAudio        // not something Core Audio can decode
    case protected       // DRM (an Apple Music / old iTunes purchase)
    case empty           // decodes, but holds no audio
    case silent          // decodes, but every sample is (near) zero

    var errorDescription: String? {
        switch self {
        case .unreadable: return L("That file couldn't be read. If it's in iCloud, download it in Files first, then try again.")
        case .notAudio:   return L("That file isn't audio this app can play. Try an MP3, M4A or WAV.")
        case .protected:  return L("That song is copy-protected, so it can't be used as an alarm. Try an MP3, M4A or WAV.")
        case .empty:      return L("That file has no audio in it.")
        case .silent:     return L("That file is silent, so it can't wake you up. Pick another one.")
        }
    }
}

/// Turns any audio file the user picks into a file the alarm can ALWAYS
/// play, and play loudly.
///
/// Field report: "I uploaded my own sound and can't hear it." Imports used
/// to be copied in as-is with no check at all, so a file the player could
/// not open (protected, half-downloaded from iCloud, an odd container)
/// became an alarm that rang in silence, a file with an unlisted extension
/// (.m4r, .flac…) vanished from the shelf, and a quietly mastered recording
/// rang far below the bundled tones. Now every import is:
///
///   1. read through a file coordinator (which also pulls it down from
///      iCloud), 2. fully DECODED — if it can't be decoded it is refused
///      with a reason, right at import, 3. peak-normalised so a quiet voice
///      memo rings as loud as a mastered song, 4. written as AAC `.m4a`
///      (one known-good format), and 5. opened with `AVAudioPlayer` — the
///      very class that rings it — before it is accepted.
///
/// No app dependencies beyond `L()`, so the whole pipeline runs under the
/// command-line stress test (Tests/SoundTests).
enum SoundImporter {
    /// Normalised peak. A hair under full scale so AAC's overshoot never clips.
    static let targetPeak: Float = 0.89          // ≈ −1 dBFS
    /// A peak under this (−60 dBFS) is treated as a silent file.
    static let silencePeak: Float = 0.001
    /// The most a file is ever amplified: exactly enough to bring the
    /// quietest file that isn't "silent" up to full loudness.
    static let maxGain: Float = targetPeak / silencePeak
    private static let chunk: AVAudioFrameCount = 32_768

    /// Import `source` into `directory`. Returns the new file's URL.
    /// Blocking (decodes the whole file twice) — call it off the main thread.
    static func importAudio(from source: URL, into directory: URL) throws -> URL {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }

        // A private working copy first: the coordinated read waits for an
        // iCloud download, and nothing later depends on the picker's URL.
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("import-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }
        let picked = work.appendingPathComponent("original." + (source.pathExtension.isEmpty ? "audio" : source.pathExtension))

        var coordError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &coordError) { url in
            do { try fm.copyItem(at: url, to: picked) } catch { copyError = error }
        }
        if coordError != nil || copyError != nil || !fm.fileExists(atPath: picked.path) {
            throw SoundImportError.unreadable
        }
        let size = (try? fm.attributesOfItem(atPath: picked.path)[.size] as? Int) ?? 0
        guard size > 0 else { throw SoundImportError.empty }

        // Decode + measure. A file that can't be opened here can't ring.
        guard let (opened, original) = open(picked, in: work) else {
            throw isProtected(picked) ? SoundImportError.protected : SoundImportError.notAudio
        }
        let ext = original.pathExtension
        guard opened.length > 0 else { throw SoundImportError.empty }
        let seconds = Double(opened.length) / opened.processingFormat.sampleRate
        let format = opened.processingFormat
        let peak: Float
        do { peak = try measurePeak(original) } catch let e as SoundImportError where e == .empty {
            throw e
        } catch {
            throw isProtected(original) ? SoundImportError.protected : SoundImportError.notAudio
        }
        guard peak >= silencePeak else { throw SoundImportError.silent }
        let gain = min(maxGain, targetPeak / peak)

        // The normalised AAC copy; the original (already proven decodable)
        // is the fallback if this encoder can't take the format.
        let stem = safeStem(source.deletingPathExtension().lastPathComponent)
        var product = original
        var productExt = ext
        for (i, settings) in encodings(for: format).enumerated() {
            let encoded = work.appendingPathComponent("encoded\(i).m4a")
            guard (try? transcode(original, to: encoded, settings: settings, gain: gain)) != nil,
                  playable(encoded), sameLength(encoded, seconds: seconds) else { continue }
            // A lossy encoder can overshoot the peak it was given (it does on
            // noisy material); if the result would clip, encode once more
            // with the gain pulled back by exactly that much.
            if let got = try? measurePeak(encoded), got > 1.0 {
                let retry = work.appendingPathComponent("encoded\(i)b.m4a")
                // …but never below the original's own level: a song that is
                // already loud keeps its loudness.
                let eased = max(min(1, gain), gain * targetPeak / got)
                if (try? transcode(original, to: retry, settings: settings, gain: eased)) != nil,
                   playable(retry), sameLength(retry, seconds: seconds) {
                    product = retry; productExt = "m4a"
                    break
                }
            }
            product = encoded
            productExt = "m4a"
            break
        }
        guard playable(product) else { throw SoundImportError.notAudio }

        try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        var dest = directory.appendingPathComponent("\(stem).\(productExt)")
        var n = 2
        while fm.fileExists(atPath: dest.path) {
            dest = directory.appendingPathComponent("\(stem) \(n).\(productExt)")
            n += 1
        }
        do { try fm.moveItem(at: product, to: dest) } catch { throw SoundImportError.unreadable }
        // Readable by a background launch on a locked phone (re-arms export
        // the notification copy from here).
        try? fm.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                              ofItemAtPath: dest.path)
        return dest
    }

    /// Open the working copy for decoding. Core Audio trusts a file's
    /// extension, so a WAV that someone named `.mp3` fails to open under its
    /// own name; when that happens the copy is retried under each common
    /// extension, and the one that opens is the name it keeps.
    private static func open(_ file: URL, in work: URL) -> (AVAudioFile, URL)? {
        if let f = try? AVAudioFile(forReading: file) { return (f, file) }
        for ext in ["m4a", "mp3", "wav", "aiff", "caf", "flac", "aac", "mp4", "3gp", "amr"]
        where ext != file.pathExtension.lowercased() {
            let alias = work.appendingPathComponent("original-as." + ext)
            try? FileManager.default.removeItem(at: alias)
            guard (try? FileManager.default.linkItem(at: file, to: alias)) != nil else { continue }
            if let f = try? AVAudioFile(forReading: alias), f.length > 0 { return (f, alias) }
        }
        return nil
    }

    /// Can `AVAudioPlayer` — the class that rings the alarm — open this
    /// file and find audio in it?
    static func playable(_ url: URL) -> Bool {
        guard let player = try? AVAudioPlayer(contentsOf: url) else { return false }
        return player.duration > 0.02 && player.prepareToPlay()
    }

    /// Highest absolute sample in the file (0…1+).
    ///
    /// Every pass over a file opens it afresh and reads straight through:
    /// `framePosition` — setting it OR reading it — on a damaged file makes
    /// Core Audio raise an Objective-C exception, which Swift cannot catch:
    /// it would take the app down in the middle of an import. So nothing
    /// here ever touches it; the loops count the frames they have read.
    static func measurePeak(_ url: URL) throws -> Float {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else {
            throw SoundImportError.notAudio
        }
        var peak: Float = 0
        var decoded: AVAudioFramePosition = 0
        let length = file.length
        while decoded < length {
            try file.read(into: buffer, frameCount: chunk)
            let frames = Int(buffer.frameLength)
            if frames == 0 { break }
            decoded += AVAudioFramePosition(frames)
            guard let channels = buffer.floatChannelData else { throw SoundImportError.notAudio }
            for c in 0..<Int(format.channelCount) {
                var m: Float = 0
                vDSP_maxmgv(channels[c], 1, &m, vDSP_Length(frames))
                if m.isFinite, m > peak { peak = m }
            }
        }
        if decoded == 0 { throw SoundImportError.empty }
        return peak
    }

    /// The encodings to try, best first. AAC where it is at home (music
    /// rates, mono/stereo); Apple Lossless for everything else — it takes
    /// any sample rate and up to 8 channels, and low-rate files are small
    /// anyway. The encoder refusing one just moves on to the next.
    private static func encodings(for format: AVAudioFormat) -> [[String: Any]] {
        let channels = Int(format.channelCount)
        let base: [String: Any] = [AVSampleRateKey: format.sampleRate, AVNumberOfChannelsKey: channels]
        var list: [[String: Any]] = []
        if channels <= 2, (32_000...48_000).contains(format.sampleRate) {
            list.append(base.merging([AVFormatIDKey: kAudioFormatMPEG4AAC,
                                      AVEncoderBitRateKey: channels == 1 ? 96_000 : 160_000]) { $1 })
            list.append(base.merging([AVFormatIDKey: kAudioFormatMPEG4AAC]) { $1 })
        }
        if channels <= 8 {
            list.append(base.merging([AVFormatIDKey: kAudioFormatAppleLossless]) { $1 })
        }
        return list
    }

    /// The encoded copy holds the whole song (not a truncated write).
    private static func sameLength(_ url: URL, seconds want: Double) -> Bool {
        guard let out = try? AVAudioFile(forReading: url) else { return false }
        let got = Double(out.length) / out.processingFormat.sampleRate
        return abs(got - want) <= max(0.1, want * 0.02)
    }

    /// Write `input` × `gain` with `settings`. Throws if the encoder refuses.
    private static func transcode(_ source: URL, to dest: URL, settings: [String: Any], gain: Float) throws {
        let input = try AVAudioFile(forReading: source)
        let format = input.processingFormat
        let channels = Int(format.channelCount)
        let output = try AVAudioFile(forWriting: dest, settings: settings,
                                     commonFormat: format.commonFormat, interleaved: format.isInterleaved)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else {
            throw SoundImportError.notAudio
        }
        let length = input.length
        var done: AVAudioFramePosition = 0
        while done < length {
            try input.read(into: buffer, frameCount: chunk)
            let frames = Int(buffer.frameLength)
            if frames == 0 { break }
            done += AVAudioFramePosition(frames)
            if let data = buffer.floatChannelData, abs(gain - 1) > 0.01 {
                var g = gain, lo: Float = -1, hi: Float = 1
                for c in 0..<channels {
                    vDSP_vsmul(data[c], 1, &g, data[c], 1, vDSP_Length(frames))
                    vDSP_vclip(data[c], 1, &lo, &hi, data[c], 1, vDSP_Length(frames))
                }
            }
            try output.write(from: buffer)
        }
    }

    /// DRM check, used only to word the error.
    private static func isProtected(_ url: URL) -> Bool {
        if url.pathExtension.lowercased() == "m4p" { return true }
        return AVURLAsset(url: url).hasProtectedContent
    }

    /// A file name that is safe everywhere it travels (the alarm's stored
    /// sound id, the fingerprint, a notification sound name).
    static func safeStem(_ raw: String) -> String {
        let cleaned = raw.unicodeScalars.map { scalar -> Character in
            let bad = CharacterSet(charactersIn: "/\\:?%*|\"<>").union(.controlCharacters).union(.newlines)
            return bad.contains(scalar) ? "_" : Character(scalar)
        }
        var stem = String(cleaned).trimmingCharacters(in: .whitespaces)
        while stem.hasPrefix(".") { stem.removeFirst() }
        if stem.count > 60 { stem = String(stem.prefix(60)).trimmingCharacters(in: .whitespaces) }
        return stem.isEmpty ? "My sound" : stem
    }
}
