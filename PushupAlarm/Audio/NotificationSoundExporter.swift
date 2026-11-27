import Foundation
import AVFoundation

/// Local-notification sounds must be aiff/wav/caf, ≤ 30 s, in the bundle or
/// in the app container's `Library/Sounds`. The bundled library is IMA4 CAF
/// already, so this only matters for IMPORTED songs (mp3/m4a): the
/// notification "volley" — the audible channel on an UNLOCKED phone — gets a
/// CAF copy written into `Library/Sounds` the first time the song is
/// scheduled (trimmed to the first 29 s), then reused.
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
    /// Bundled .wav tones are usable as-is. Returns nil when the export
    /// fails (caller falls back to the Classic tone).
    static func notificationSoundName(for sound: AlarmSound) -> String? {
        // Bundled IMA4 .caf / .wav files are already valid notification sounds.
        if !sound.isCustom {
            let ext = (sound.fileName as NSString).pathExtension.lowercased()
            if ["caf", "wav", "aiff", "aif"].contains(ext) { return sound.fileName }
        }
        guard let source = sound.url else { return nil }

        // Key on the file's name + size so a re-imported song with the same
        // name but different content gets a fresh export.
        let size = (try? FileManager.default.attributesOfItem(atPath: source.path)[.size] as? Int) ?? 0
        let stem = sound.isCustom
            ? "custom2-\(source.deletingPathExtension().lastPathComponent)-\(size)"
            : (sound.fileName as NSString).deletingPathExtension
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
