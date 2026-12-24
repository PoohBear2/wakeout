import CoreGraphics
import Foundation
import ImageIO

// The item hunt, checked with real photos through the app's own recogniser
// (Apple's on-device classifier; the same one runs on the phone).
//
//   run.sh <folder>    photos named <item>_<n>.jpg; any other name (hand_1,
//                      wall_1 …) is something that is none of the items
//
// For each photo: is it accepted as what it is, and is it refused as
// everything it is not? A photo may truly show two items (a laptop on a
// desk), so "also seen" is listed for a human to judge, not failed.

setvbuf(stdout, nil, _IONBF, 0)
var checks = 0, failures = 0
func check(_ ok: Bool, _ what: String) {
    checks += 1
    if !ok { failures += 1; print("  ✗ \(what)") }
}

// ── The catalogue and the draw ──
print("── the machine")
let suite = "hunt-tests"
let defaults = UserDefaults(suiteName: suite)!
defaults.removePersistentDomain(forName: suite)
check(HuntItem.allCases.count >= 12, "enough items to keep it interesting")
for item in HuntItem.allCases {
    check(!item.labels.isEmpty && item.labels.values.allSatisfy { $0 > 0.1 && $0 < 0.9 }, "\(item.rawValue) has sane labels")
}
check(Set(HuntItem.allCases.map(\.name)).count == HuntItem.allCases.count, "no two items share a name")

var seen = Set<HuntItem>(), last: HuntItem?, repeats = 0
for _ in 0..<2000 {
    let item = HuntStore.draw(defaults)
    if item == last { repeats += 1 }
    last = item
    seen.insert(item)
}
check(repeats == 0, "never the same item twice in a row (\(repeats) repeats)")
check(seen == Set(HuntItem.allCases), "every item comes up")

let gone: Set<HuntItem> = [.toilet, .clock, .desk]
HuntStore.setExcluded(gone, defaults)
check((0..<2000).allSatisfy { _ in !gone.contains(HuntStore.draw(defaults)) }, "an item you don't own never comes up")
HuntStore.setExcluded(Set(HuntItem.allCases.dropFirst(HuntStore.fewest)), defaults)
check(HuntStore.available(defaults).count == HuntStore.fewest, "three items is enough")
HuntStore.setExcluded(Set(HuntItem.allCases.dropFirst(1)), defaults)
check(HuntStore.available(defaults).count == HuntItem.allCases.count, "with too few left it uses them all")

let owed = HuntStore.Current(item: .mug, spinsLeft: 1, at: Date())
HuntStore.setCurrent(owed, defaults)
check(HuntStore.current(defaults)?.item == .mug, "the item owed survives closing the app")
check(HuntStore.current(now: Date().addingTimeInterval(4 * 3600), defaults) == nil, "…but not until the next morning")
HuntStore.setCurrent(nil, defaults)
check(HuntStore.current(defaults) == nil, "…and is gone once found")
defaults.removePersistentDomain(forName: suite)

// ── The photos ──
if CommandLine.arguments.count > 1 {
    print("── real photos")
    let folder = CommandLine.arguments[1]
    let files = (try? FileManager.default.contentsOfDirectory(atPath: folder))?.filter { $0.hasSuffix(".jpg") }.sorted() ?? []
    var found: [HuntItem: (Int, Int)] = [:], wrong = 0, asked = 0
    for file in files {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: folder + "/" + file) as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { check(false, "\(file) can be read"); continue }
        let truth = HuntItem(rawValue: String(file.prefix { $0 != "_" }))
        var also: [String] = [], own = 0.0
        for item in HuntItem.allCases {
            guard let verdict = try? ItemRecognizer.look(at: image, for: item) else { check(false, "\(file) can be checked"); continue }
            if item == truth {
                own = verdict.strength
                let had = found[item] ?? (0, 0)
                found[item] = (had.0 + (verdict.found ? 1 : 0), had.1 + 1)
            } else {
                asked += 1
                if verdict.found { also.append("\(item.rawValue) \(String(format: "%.1f", verdict.strength))"); wrong += 1 }
            }
        }
        let mark = truth == nil ? "none" : own >= 1 ? "✓ \(String(format: "%.1f", own))" : "✗ \(String(format: "%.2f", own))"
        print("  \(file.padding(toLength: 18, withPad: " ", startingAt: 0)) \(mark.padding(toLength: 8, withPad: " ", startingAt: 0)) \(also.isEmpty ? "" : "also seen: " + also.joined(separator: ", "))")
        if truth == nil { check(also.isEmpty, "\(file) is none of the items") }
    }
    // The same photos as a sleepy hand takes them.
    let space = CGColorSpaceCreateDeviceRGB()
    func redraw(_ image: CGImage, _ paint: (CGContext, CGRect) -> Void) -> CGImage {
        let k = 700 / Double(max(image.width, image.height))
        let box = CGRect(x: 0, y: 0, width: Double(image.width) * k, height: Double(image.height) * k)
        let c = CGContext(data: nil, width: Int(box.width), height: Int(box.height), bitsPerComponent: 8, bytesPerRow: 0,
                          space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(CGColor(red: 0.45, green: 0.42, blue: 0.40, alpha: 1)); c.fill(box)
        paint(c, box)
        return c.makeImage()!
    }
    let hard: [(String, (CGImage) -> CGImage)] = [
        ("dim", { image in redraw(image) { c, r in
            c.draw(image, in: r); c.setFillColor(CGColor(red: 0.02, green: 0.02, blue: 0.04, alpha: 0.72)); c.fill(r) } }),
        ("tilted 20°", { image in redraw(image) { c, r in
            c.translateBy(x: r.midX, y: r.midY); c.rotate(by: 0.35); c.translateBy(x: -r.midX, y: -r.midY); c.draw(image, in: r) } }),
        ("half size", { image in redraw(image) { c, r in c.draw(image, in: r.insetBy(dx: r.width * 0.25, dy: r.height * 0.25)) } }),
    ]
    for (name, change) in hard {
        var good = 0, all = 0, lost: [String] = []
        for file in files {
            guard let truth = HuntItem(rawValue: String(file.prefix { $0 != "_" })),
                  let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: folder + "/" + file) as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
                  (try? ItemRecognizer.look(at: image, for: truth))?.found == true else { continue }
            all += 1
            if (try? ItemRecognizer.look(at: change(image), for: truth))?.found == true { good += 1 } else { lost.append(file) }
        }
        print("  — \(name): still recognised \(good) of \(all)\(lost.isEmpty ? "" : "  (lost: " + lost.joined(separator: ", ") + ")")")
    }
    print("  — recognised:")
    for item in HuntItem.allCases where found[item] != nil { print("    \(item.rawValue): \(found[item]!.0) of \(found[item]!.1)") }
    print("  — accepted as something it isn't labelled as: \(wrong) of \(asked)")
}

print(failures == 0 ? "ALL PASSED (\(checks) checks)" : "\(failures) FAILED of \(checks)")
exit(failures == 0 ? 0 : 1)
