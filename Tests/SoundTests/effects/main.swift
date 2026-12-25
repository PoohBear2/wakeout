import Foundation

// The flying game's effects, measured instead of played: loud enough to
// stand out over the music, no clicks, nothing cut off, pipe and crash
// impossible to mix up. `effects.sh <dir>` also leaves them there as WAVs.

var failed = 0
func check(_ ok: Bool, _ what: String) { print(ok ? "  ✓ \(what)" : "  ✗ \(what)"); if !ok { failed += 1 } }

func rms(_ x: ArraySlice<Float>) -> Float { (x.reduce(0) { $0 + $1 * $1 } / Float(max(1, x.count))).squareRoot() }
/// The strongest pitch between 100 Hz and 4 kHz in a stretch (Goertzel).
func pitch(_ x: ArraySlice<Float>) -> Double {
    var best = (f: 0.0, p: -1.0)
    for f in stride(from: 100.0, through: 4000, by: 10) {
        let w = 2 * cos(2 * .pi * f / EffectTones.sampleRate)
        var a = 0.0, b = 0.0
        for v in x { (a, b) = (Double(v) + w * a - b, a) }
        let p = a * a + b * b - w * a * b
        if p > best.p { best = (f, p) }
    }
    return best.f
}

let all = ["bottom": EffectTones.bottom(), "rep": EffectTones.rep(), "point": EffectTones.point(), "crash": EffectTones.crash()]
for (name, x) in all.sorted(by: { $0.key < $1.key }) {
    let peak = x.map(abs).max()!, seconds = Double(x.count) / EffectTones.sampleRate
    print("\(name): \(String(format: "%.2f s, peak %.2f, loudest 100 ms %.2f", seconds, peak, stride(from: 0, to: x.count - 4410, by: 1000).map { rms(x[$0..<$0 + 4410]) }.max()!))")
    check(peak > 0.5 && peak <= 1, "\(name): strong, not clipped")
    check(abs(x.first!) < 0.01 && abs(x.last!) < 0.005, "\(name): starts and ends in silence (no click)")
    check(seconds < 1, "\(name): short")
    check(EffectTones.wav(x).count == 44 + x.count * 2, "\(name): a whole WAV file")
}
func at(_ x: [Float], _ from: Double, _ to: Double) -> Double { pitch(x[Int(from * 44100)..<Int(to * 44100)]) }
let point = all["point"]!, crash = all["crash"]!
let hop = (at(point, 0.02, 0.07), at(point, 0.15, 0.30)), fall = (at(crash, 0.05, 0.12), at(crash, 0.35, 0.50))
print("point goes \(hop.0) → \(hop.1) Hz, crash goes \(fall.0) → \(fall.1) Hz")
check(hop.1 > hop.0 * 1.3, "a point goes UP")
check(fall.1 < fall.0 * 0.8, "a crash goes DOWN")
check(hop.0 > fall.0 * 1.5, "the two are far apart")
if CommandLine.arguments.count > 1 {
    for (name, x) in all { try! EffectTones.wav(x).write(to: URL(fileURLWithPath: CommandLine.arguments[1]).appending(path: name + ".wav")) }
}
print(failed == 0 ? "ALL PASSED" : "\(failed) FAILED")
exit(failed == 0 ? 0 : 1)
