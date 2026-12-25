import Foundation
import AVFoundation

/// Local-notification sounds must be aiff/wav/caf, ≤ 30 s, in the bundle or
/// in the app container's `Library/Sounds`. The bundled library is IMA4 CAF
/// already, so this matters for IMPORTED songs (mp3/m4a) and for the few
/// bundled songs longer than that, which iOS would replace with its own
/// sound: they get a CAF copy written into `Library/Sounds` the first time
/// they are scheduled (the first 29 s), then reused.
enum NotificationSoundExporter {
    /// Longest a notification sound may be. Anything longer is cut.
    private static let maxSeconds: Double = 29

    static var soundsDirectory: URL {
        let lib = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        let dir = lib.appendingPathComponent("Sounds", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// The notification sound file name for `sound`, exporting it if needed.
    /// Bundled tones that are short enough are usable as-is. Returns nil when
    /// the export fails (caller falls back to the Classic tone).
    static func notificationSoundName(for sound: AlarmSound) -> String? {
        if !needsCopy(sound) { return sound.fileName }
        guard let source = sound.url else { return nil }

        // Key on the file's name + size so a re-imported song with the same
        // name but different content gets a fresh export.
        let size = (try? FileManager.default.attributesOfItem(atPath: source.path)[.size] as? Int) ?? 0
        let stem = sound.isCustom
            ? "custom2-\(source.deletingPathExtension().lastPathComponent)-\(size)"
            : "short-" + (sound.fileName as NSString).deletingPathExtension
        let safeStem = stem.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" ? $0 : "_" }
        let name = String(safeStem) + ".caf"
        let dest = soundsDirectory.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: dest.path) { return name }

        do {
            try export(from: source, to: dest)
            return name
        } catch {
            try? FileManager.default.removeItem(at: dest)
            return nil
        }
    }

    /// Whether iOS can't play this sound's own file for an alarm or a banner:
    /// it isn't in the bundle, isn't a format it takes there, or is too long.
    static func needsCopy(_ sound: AlarmSound) -> Bool {
        if sound.isCustom { return true }
        lock.lock(); defer { lock.unlock() }
        if let known = needsCopy[sound.fileName] { return known }
        let ext = (sound.fileName as NSString).pathExtension.lowercased()
        var needed = !["caf", "wav", "aiff", "aif"].contains(ext)
        if !needed, let url = sound.url, let file = try? AVAudioFile(forReading: url) {
            needed = Double(file.length) / file.processingFormat.sampleRate > maxSeconds
        }
        needsCopy[sound.fileName] = needed
        return needed
    }
    private static let lock = NSLock()
    private static var needsCopy: [String: Bool] = [:]

    /// Decode `source` to 16-bit PCM and write it as a CAF, capped at
    /// `maxSeconds` and peak-normalised (an import from before the importer
    /// normalised them may be very quiet; a banner's sound has no volume
    /// control of ours to make up for it). Throws rather than write a copy
    /// with no audio in it — the caller then falls back to the Classic tone.
    static func export(from source: URL, to dest: URL) throws {
        let input = try AVAudioFile(forReading: source)
        let format = input.processingFormat
        let frames = min(input.length, AVAudioFramePosition(format.sampleRate * maxSeconds))
        guard frames > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try input.read(into: buffer, frameCount: AVAudioFrameCount(frames))
        let got = Int(buffer.frameLength)
        guard got > 0, let data = buffer.floatChannelData else { throw CocoaError(.fileReadCorruptFile) }

        var peak: Float = 0
        for c in 0..<Int(format.channelCount) {
            for i in 0..<got { let v = abs(data[c][i]); if v.isFinite, v > peak { peak = v } }
        }
        guard peak >= SoundImporter.silencePeak else { throw CocoaError(.fileReadCorruptFile) }
        let gain = min(SoundImporter.maxGain, SoundImporter.targetPeak / peak)
        if abs(gain - 1) > 0.01 {
            for c in 0..<Int(format.channelCount) {
                for i in 0..<got { data[c][i] = max(-1, min(1, data[c][i] * gain)) }
            }
        }

        // A song cut short bows out instead of breaking off.
        if input.length > frames {
            let fade = min(got, Int(format.sampleRate * 1.5))
            for c in 0..<Int(format.channelCount) {
                for i in 0..<fade { data[c][got - fade + i] *= Float(fade - i) / Float(fade) }
            }
        }

        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: Int(format.channelCount),
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        let output = try AVAudioFile(forWriting: dest, settings: settings,
                                     commonFormat: format.commonFormat, interleaved: format.isInterleaved)
        try output.write(from: buffer)
    }
}
