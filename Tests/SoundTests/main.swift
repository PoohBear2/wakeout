import Foundation
import AVFoundation

// Stress test for IMPORTED alarm sounds. Field report: "I uploaded my own
// sound and I can't hear it." The rule this suite enforces: a picked file
// either becomes a sound that the ringer's own player opens, loops and
// plays LOUDLY — with a valid ≤ 30 s copy for the notification channel —
// or it is refused at import with a reason. Nothing is ever accepted and
// then rings in silence.
//
//   Tests/SoundTests/run.sh [verbose]

var failures: [String] = []
var checks = 0
let verbose = CommandLine.arguments.contains("verbose")
func check(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
    checks += 1
    if !ok { failures.append("\(name)  \(detail())"); print("  ✗ \(name)  \(detail())") }
    else if verbose { print("  ✓ \(name)  \(detail())") }
}
func section(_ title: String) { print("\n== \(title)") }

let fm = FileManager.default
let fixtures = URL(fileURLWithPath: CommandLine.arguments[1])
let good = fixtures.appendingPathComponent("good")
let bad = fixtures.appendingPathComponent("bad")
let work = fixtures.deletingLastPathComponent().appendingPathComponent("out-\(UUID().uuidString.prefix(6))")
func freshDir(_ name: String) -> URL {
    let d = work.appendingPathComponent(name)
    try? fm.removeItem(at: d); try? fm.createDirectory(at: d, withIntermediateDirectories: true)
    return d
}
func files(_ dir: URL) -> [URL] {
    ((try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [])) ?? [])
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
}

struct Audio { var seconds: Double; var peak: Float; var rms: Float; var channels: Int }
/// Decode a whole file the way the ringer would hear it.
func decode(_ url: URL) -> Audio? {
    guard let f = try? AVAudioFile(forReading: url), f.length > 0,
          let buf = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: 65_536) else { return nil }
    var peak: Float = 0; var sum: Double = 0; var n = 0
    var read: AVAudioFramePosition = 0
    while read < f.length {
        guard (try? f.read(into: buf, frameCount: 65_536)) != nil, buf.frameLength > 0,
              let d = buf.floatChannelData else { break }
        read += AVAudioFramePosition(buf.frameLength)
        for c in 0..<Int(f.processingFormat.channelCount) {
            for i in 0..<Int(buf.frameLength) { let v = d[c][i]; peak = max(peak, abs(v)); sum += Double(v * v); n += 1 }
        }
    }
    guard n > 0 else { return nil }
    return Audio(seconds: Double(f.length) / f.processingFormat.sampleRate, peak: peak,
                 rms: Float((sum / Double(n)).squareRoot()), channels: Int(f.processingFormat.channelCount))
}

/// The full life of one import, exactly as the app drives it:
/// import → the ringer's player (looping) → notification copy.
@discardableResult
func exercise(_ source: URL, into dir: URL, label: String, expectLoud: Bool = true, noise: Bool = false) -> URL? {
    let src = decode(source)
    let out: URL
    do { out = try SoundImporter.importAudio(from: source, into: dir) }
    catch { check("\(label): imports", false, "refused: \(error.localizedDescription)"); return nil }
    check("\(label): lands in the sounds folder", out.deletingLastPathComponent().resolvingSymlinksInPath().path == dir.resolvingSymlinksInPath().path
          && fm.fileExists(atPath: out.path), out.path)
    check("\(label): file name is safe", !out.lastPathComponent.contains("/") && !out.lastPathComponent.contains(":")
          && !out.lastPathComponent.hasPrefix(".") && out.lastPathComponent.utf8.count < 200, out.lastPathComponent)

    // 1. The ringer: AVAudioPlayer, looping forever.
    guard let player = try? AVAudioPlayer(contentsOf: out) else {
        check("\(label): the ringer's player opens it", false, out.lastPathComponent); return out
    }
    player.numberOfLoops = -1
    check("\(label): player has audio", player.duration > 0.02, "duration \(player.duration)")
    check("\(label): player prepares", player.prepareToPlay())
    player.volume = 0                               // never out loud: the level is measured below
    let started = player.play()
    check("\(label): player starts", started && player.isPlaying)
    player.stop()

    // 2. What it sounds like.
    guard let got = decode(out) else { check("\(label): decodes after import", false); return out }
    if let src {
        let tol = max(0.15, src.seconds * 0.03)
        check("\(label): whole song kept", abs(got.seconds - src.seconds) <= tol,
              String(format: "%.2fs → %.2fs", src.seconds, got.seconds))
        if expectLoud {
            check("\(label): rings loud", got.peak >= 0.55 && got.peak <= (noise ? 1.8 : 1.12),
                  String(format: "peak %.3f → %.3f", src.peak, got.peak))
            check("\(label): never quieter than the original", got.rms >= src.rms * 0.85,
                  String(format: "rms %.4f → %.4f", src.rms, got.rms))
        }
    }
    check("\(label): not silent", got.peak >= 0.05, String(format: "peak %.4f", got.peak))

    // 3. The notification / lock-screen copy.
    let caf = work.appendingPathComponent("caf-\(UUID().uuidString).caf")
    do {
        try NotificationSoundExporter.export(from: out, to: caf)
        if let n = decode(caf) {
            check("\(label): notification copy ≤ 30 s", n.seconds <= 29.6 && n.seconds > 0.02, String(format: "%.2fs", n.seconds))
            check("\(label): notification copy is loud", n.peak >= 0.5, String(format: "peak %.3f", n.peak))
            check("\(label): notification copy mono/stereo or as source", n.channels >= 1)
        } else { check("\(label): notification copy decodes", false) }
        try? fm.removeItem(at: caf)
    } catch { check("\(label): notification copy exports", false, "\(error)") }
    return out
}

// MARK: - 1. Every file a user might pick

section("Every format, sample rate, loudness, length and file name")
let dir1 = freshDir("all")
let clock = Date()
for f in files(good) {
    let t = Date()
    exercise(f, into: dir1, label: f.lastPathComponent.count > 40 ? String(f.lastPathComponent.prefix(40)) + "…" : f.lastPathComponent)
    let took = Date().timeIntervalSince(t)
    check("\(f.lastPathComponent.prefix(30)): imports in reasonable time", took < 120, String(format: "%.1fs", took))
}
print(String(format: "  %d files in %.1fs", files(good).count, Date().timeIntervalSince(clock)))
check("one sound per picked file", files(dir1).count == files(good).count, "\(files(dir1).count) vs \(files(good).count)")
check("no work files left behind", !files(dir1).contains { $0.lastPathComponent.hasPrefix("original.") || $0.lastPathComponent.hasPrefix("encoded") })

// MARK: - 2. Files that must be refused (never accepted-and-silent)

section("Files that cannot ring are refused at import")
let dir2 = freshDir("bad")
for f in files(bad) {
    do {
        let out = try SoundImporter.importAudio(from: f, into: dir2)
        // Accepting is only OK if it genuinely plays audio.
        let a = decode(out)
        check("\(f.lastPathComponent): refused (or genuinely audible)", (a?.peak ?? 0) >= 0.05 && SoundImporter.playable(out),
              "accepted as \(out.lastPathComponent), peak \(a?.peak ?? 0)")
    } catch let e as SoundImportError {
        check("\(f.lastPathComponent): refused with a reason", !(e.errorDescription ?? "").isEmpty, "\(e)")
    } catch { check("\(f.lastPathComponent): refused with a SoundImportError", false, "\(error)") }
}
check("a refused file leaves nothing in the folder", files(dir2).allSatisfy { SoundImporter.playable($0) }, "\(files(dir2).map(\.lastPathComponent))")
do {
    _ = try SoundImporter.importAudio(from: fixtures.appendingPathComponent("does-not-exist.mp3"), into: dir2)
    check("missing file: refused", false)
} catch { check("missing file: refused as unreadable", (error as? SoundImportError) == .unreadable, "\(error)") }
check("all_zero.wav is called silent", { do { _ = try SoundImporter.importAudio(from: bad.appendingPathComponent("all_zero.wav"), into: dir2); return false } catch { return (error as? SoundImportError) == .silent } }())
check("empty.mp3 is called empty", { do { _ = try SoundImporter.importAudio(from: bad.appendingPathComponent("empty.mp3"), into: dir2); return false } catch { return (error as? SoundImportError) == .empty } }())

// MARK: - 3. Same song twice, many at once

section("Duplicates and concurrent imports")
let dir3 = freshDir("dupes")
let song = good.appendingPathComponent("aac.m4a")
var names = Set<String>()
for _ in 0..<6 { if let u = exercise(song, into: dir3, label: "duplicate") { names.insert(u.lastPathComponent) } }
check("six imports of one song are six distinct sounds", names.count == 6 && files(dir3).count == 6, "\(names.sorted())")
let dir3b = freshDir("concurrent")
let pool = Array(files(good).filter { $0.pathExtension == "wav" }.prefix(12))
let lock = NSLock(); var landed: [URL] = []
DispatchQueue.concurrentPerform(iterations: pool.count * 2) { i in
    if let u = try? SoundImporter.importAudio(from: pool[i % pool.count], into: dir3b) { lock.lock(); landed.append(u); lock.unlock() }
}
check("concurrent imports all land", landed.count == pool.count * 2, "\(landed.count)/\(pool.count * 2)")
check("concurrent imports are all playable", files(dir3b).allSatisfy { SoundImporter.playable($0) })
check("concurrent imports never overwrite each other", Set(landed.map(\.lastPathComponent)).count == landed.count)

// MARK: - 4. Damaged files: random corruption must never produce a silent alarm

section("Fuzz: 700 damaged files")
var rng = SystemRandomNumberGenerator()
var seed: UInt64 = 20261121
func rnd(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int((seed >> 33) % UInt64(max(1, n))) }
let dir4 = freshDir("fuzz"); let fuzzSrc = freshDir("fuzz-src")
let victims = ["aac.m4a", "cbr128.mp3", "wav_44100_2ch.wav", "ima4.caf", "lossless.flac", "big_endian.aiff", "alac.m4a",
               "adts.aac", "amr_voice.3gp", "wav_named.mp3", "compressed.aifc", "ulaw.wav"]
    .map { good.appendingPathComponent($0) }.filter { fm.fileExists(atPath: $0.path) }
var accepted = 0, refused = 0
for i in 0..<700 {
    let v = victims[i % victims.count]
    guard var data = try? Data(contentsOf: v) else { continue }
    switch rnd(4) {
    case 0: data = data.prefix(rnd(data.count))                                   // truncated download
    case 1: for _ in 0..<(1 + rnd(40)) { data[rnd(data.count)] = UInt8(rnd(256)) } // bit rot
    case 2: let at = rnd(min(4096, data.count)); for j in at..<min(data.count, at + 64 + rnd(2000)) { data[j] = 0 } // header damage
    default: data = Data(data.suffix(data.count - rnd(data.count / 2)))           // head chopped off
    }
    let f = fuzzSrc.appendingPathComponent("fuzz\(i).\(v.pathExtension)")
    try? data.write(to: f)
    do {
        let out = try SoundImporter.importAudio(from: f, into: dir4)
        accepted += 1
        let a = decode(out)
        check("fuzz\(i) (\(v.lastPathComponent)): accepted ⇒ audible and playable",
              SoundImporter.playable(out) && (a?.peak ?? 0) >= 0.05, "peak \(a?.peak ?? 0)")
    } catch is SoundImportError { refused += 1 }
    catch { check("fuzz\(i): refused with a SoundImportError", false, "\(error)") }
}
print("  accepted \(accepted), refused \(refused)")
check("fuzz exercised both outcomes", accepted > 10 && refused > 10)

// MARK: - 5. Random recordings

section("Fuzz: 150 random recordings (rate, channels, length, loudness)")
let dir5 = freshDir("random"); let randSrc = freshDir("random-src")
for i in 0..<150 {
    let sr = [8000.0, 11025, 12000, 16000, 22050, 24000, 32000, 44100, 48000, 88200, 96000][rnd(11)]
    let ch = AVAudioChannelCount(1 + rnd(2))
    let seconds = [0.08, 0.25, 0.7, 2.0, 5.0, 12.0][rnd(6)]
    let amp = Float([0.002, 0.01, 0.03, 0.1, 0.3, 0.7, 1.0][rnd(7)])
    let fmt = AVAudioFormat(standardFormatWithSampleRate: sr, channels: ch)!
    let n = AVAudioFrameCount(sr * seconds)
    let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: n)!; buf.frameLength = n
    let noise = rnd(2) == 0
    for c in 0..<Int(ch) { for k in 0..<Int(n) {
        buf.floatChannelData![c][k] = noise ? amp * (Float(rnd(20001)) / 10000 - 1)
                                            : amp * sinf(2 * .pi * 523 * Float(k) / Float(sr))
    } }
    let kinds: [(String, [String: Any])] = [
        ("wav", [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false]),
        ("caf", [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true]),
        ("aiff", [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 24, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: true]),
        ("m4a", [AVFormatIDKey: kAudioFormatAppleLossless]),
    ]
    let (ext, extra) = kinds[rnd(kinds.count)]
    var settings: [String: Any] = [AVSampleRateKey: sr, AVNumberOfChannelsKey: Int(ch)]
    settings.merge(extra) { $1 }
    let f = randSrc.appendingPathComponent("rand\(i).\(ext)")
    do { let w = try AVAudioFile(forWriting: f, settings: settings); try w.write(from: buf) } catch { continue }
    exercise(f, into: dir5, label: "rand\(i) \(Int(sr))Hz \(ch)ch \(seconds)s amp \(amp) \(ext)", noise: noise)
}

// MARK: - 6b. The songs that ship with the app

section("Bundled songs: iOS gets one it can play")
let library = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../PushupAlarm/Audio").standardizedFileURL
var shortened = 0
for file in files(library) where file.pathExtension == "caf" {
    let sound = AlarmSound(fileName: file.lastPathComponent, isCustom: false, url: file)
    guard let whole = decode(file), let name = NotificationSoundExporter.notificationSoundName(for: sound) else {
        check("\(file.lastPathComponent): has a lock-screen sound", false); continue
    }
    if name == sound.fileName { check("\(name): short enough as it is", whole.seconds <= 29.6, "\(whole.seconds) s"); continue }
    shortened += 1
    let copy = NotificationSoundExporter.soundsDirectory.appendingPathComponent(name)
    if let cut = decode(copy) {
        check("\(name): only for a song that is too long", whole.seconds > 29)
        check("\(name): 29 s, loud", cut.seconds <= 29.6 && cut.seconds > 28 && cut.peak >= 0.5, "\(cut.seconds) s, peak \(cut.peak)")
    } else { check("\(name): decodes", false) }
    try? FileManager.default.removeItem(at: copy)
}
check("the long songs were found", shortened >= 4, "\(shortened)")

// MARK: - 7. Names

section("File names")
for (raw, want) in [("song", "song"), ("", "My sound"), ("...", "My sound"), ("a/b\\c:d", "a_b_c_d"),
                    ("  padded  ", "padded"), (".hidden", "hidden"), ("line\nbreak", "line_break")] {
    check("safeStem(\(raw.debugDescription))", SoundImporter.safeStem(raw) == want, SoundImporter.safeStem(raw))
}
check("long names are cut", SoundImporter.safeStem(String(repeating: "é", count: 400)).count <= 60)

try? fm.removeItem(at: work)
print("\n\(checks) checks, \(failures.count) failed")
if !failures.isEmpty { print("\nFAILED:"); failures.forEach { print("  ✗ \($0)") }; exit(1) }
print("ALL PASSED")
