import Foundation
import AVFoundation
import CoreVideo
import Vision

// Runs the REAL pose model (MoveNet, Core ML) over a video file and feeds
// the keypoints to an exercise tracker — the same code path as the app's
// camera, minus the camera.
//
//   Tests/VideoCheck/run.sh <video> <exercise> [difficulty] [expectedCount] [--rotate 90|180|270] [--trace]
//
// Exits 1 if an expected count is given and not matched.

let args = CommandLine.arguments
guard args.count >= 4 else {
    print("usage: videocheck <model.mlmodelc> <video> <exercise> [difficulty] [expected] [--trace]")
    exit(2)
}
let modelURL = URL(fileURLWithPath: args[1])
let videoURL = URL(fileURLWithPath: args[2])
guard let exercise = Exercise(rawValue: args[3]) else { print("unknown exercise \(args[3])"); exit(2) }
let rest = Array(args.dropFirst(4))
let difficulty = rest.compactMap { Difficulty(rawValue: $0) }.first ?? .standard
let expected = rest.prefix { !$0.hasPrefix("--") }.compactMap { Int($0) }.first
let trace = rest.contains("--trace")
let raw = rest.contains("--raw")

guard let model = PoseEstimator.loadModel(at: modelURL) else { print("could not load model"); exit(2) }
let estimator = PoseEstimator(focus: exercise == .pushup ? .arms : .body, model: model)
let tracker = ExerciseTrackerFactory.make(exercise, difficulty: difficulty)
if raw, let p = tracker as? PushupTracker { p.stabilizes = false }

let asset = AVURLAsset(url: videoURL)
let sem = DispatchSemaphore(value: 0)
var track: AVAssetTrack?
Task {
    track = try? await asset.loadTracks(withMediaType: .video).first
    sem.signal()
}
sem.wait()
guard let track, let reader = try? AVAssetReader(asset: asset) else { print("could not open video"); exit(2) }
let output = AVAssetReaderTrackOutput(track: track, outputSettings:
    [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
reader.add(output)
reader.startReading()

// --strip a b: feed the model only the vertical strip of the picture
// between fractions a and b of its width — a way to get REAL footage of
// a room with nobody in it out of a video that has somebody in it.
import CoreImage
let strip: (Double, Double)? = {
    guard let i = rest.firstIndex(of: "--strip"), rest.count > i + 2,
          let a = Double(rest[i + 1]), let b = Double(rest[i + 2]) else { return nil }
    return (a, b)
}()
// --rotate 90|180|270: turn the picture (a phone recording stored on its
// side). --crop l b r t: keep only that part of the (turned) picture, as
// fractions measured from the left and the BOTTOM — a way to cut the feet,
// the head or a side off real footage and see what the model then says.
let rotation: Int = {
    guard let i = rest.firstIndex(of: "--rotate"), rest.count > i + 1 else { return 0 }
    return Int(rest[i + 1]) ?? 0
}()
let cropBox: (Double, Double, Double, Double)? = {
    guard let i = rest.firstIndex(of: "--crop"), rest.count > i + 4,
          let l = Double(rest[i + 1]), let b = Double(rest[i + 2]),
          let r = Double(rest[i + 3]), let t = Double(rest[i + 4]) else { return nil }
    return (l, b, r, t)
}()
let ciContext = CIContext(options: [.cacheIntermediates: false])
if rest.contains("--cal") { RepTracker.trace = { print($0) } }
func render(_ image: CIImage) -> CVPixelBuffer {
    let e = image.extent.integral
    let moved = image.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
    var out: CVPixelBuffer?
    CVPixelBufferCreate(nil, Int(e.width), Int(e.height), kCVPixelFormatType_32BGRA,
                        [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &out)
    ciContext.render(moved, to: out!)
    return out!
}
func cropped(_ buffer: CVPixelBuffer, _ s: (Double, Double)) -> CVPixelBuffer {
    let w = CGFloat(CVPixelBufferGetWidth(buffer)), h = CGFloat(CVPixelBufferGetHeight(buffer))
    return render(CIImage(cvPixelBuffer: buffer).cropped(to: CGRect(x: w * s.0, y: 0, width: w * (s.1 - s.0), height: h)))
}
func prepared(_ buffer: CVPixelBuffer) -> CVPixelBuffer {
    guard rotation != 0 || cropBox != nil else { return buffer }
    var image = CIImage(cvPixelBuffer: buffer)
    switch rotation {
    case 90: image = image.oriented(.right)
    case 180: image = image.oriented(.down)
    case 270: image = image.oriented(.left)
    default: break
    }
    if let c = cropBox {
        let e = image.extent
        image = image.cropped(to: CGRect(x: e.minX + e.width * c.0, y: e.minY + e.height * c.1,
                                         width: e.width * (c.2 - c.0), height: e.height * (c.3 - c.1)))
    }
    // The pose model looks at a few hundred pixels a side; a 4K recording
    // is brought down before it is drawn, not after.
    let long = max(image.extent.width, image.extent.height)
    if long > 1280 {
        let k = 1280 / long
        image = image.transformed(by: CGAffineTransform(scaleX: k, y: k))
    }
    return render(image)
}
var frames = 0, judged = 0, saidTracking = 0, personFrames = 0
// --joints [from to]: how often each joint was found (score ≥ 0.15 / ≥ 0.10)
// and its mean score, over the given seconds of the video.
let jointStats = rest.contains("--joints")
let window: (Double, Double) = {
    guard let i = rest.firstIndex(of: "--joints"), rest.count > i + 2,
          let a = Double(rest[i + 1]), let b = Double(rest[i + 2]) else { return (0, .infinity) }
    return (a, b)
}()
var seen15 = [Int](repeating: 0, count: 17), seen10 = [Int](repeating: 0, count: 17)
var sum = [Double](repeating: 0, count: 17), statFrames = 0
var log: [String] = []
// One frame at a time: everything a frame allocates (a 4K picture, its
// rotated / cropped copy) is released before the next one is read.
while let sample = output.copyNextSampleBuffer() { autoreleasepool {
    guard var buffer = CMSampleBufferGetImageBuffer(sample) else { return }
    buffer = prepared(buffer)
    if let strip { buffer = cropped(buffer, strip) }
    let t = CMSampleBufferGetPresentationTimeStamp(sample).seconds
    let pose = estimator.estimate(buffer, time: t)
    let events = tracker.ingest(pose, phoneSteady: true, voidRep: false)
    frames += 1
    if jointStats, t >= window.0, t <= window.1 {
        statFrames += 1
        for j in Joint.allCases {
            let k = pose[j]
            sum[j.rawValue] += k.score
            if k.score >= 0.15 { seen15[j.rawValue] += 1 }
            if k.score >= 0.10 { seen10[j.rawValue] += 1 }
        }
    }
    if tracker.state.bodyVisible { judged += 1 }
    for e in events {
        log.append(String(format: "  %6.2fs  %@", t, "\(e)"))
    }
    if rest.contains("--save"), frames == 60 {
        let rep = CIImage(cvPixelBuffer: buffer)
        try? ciContext.writeJPEGRepresentation(of: rep, to: URL(fileURLWithPath: NSTemporaryDirectory() + "videocheck-frame.jpg"),
                                               colorSpace: CGColorSpaceCreateDeviceRGB())
    }
    if rest.contains("--dump"), frames % 12 == 0 {
        func d(_ j: Joint) -> String { let k = pose[j]; return String(format: "(%.2f,%.2f|%.2f)", k.x, k.y, k.score) }
        print(String(format: "%5.2f", t), "sh", d(.leftShoulder), d(.rightShoulder), "hip", d(.leftHip), d(.rightHip),
              "knee", d(.leftKnee), d(.rightKnee), "ank", d(.leftAnkle), d(.rightAnkle),
              "wr", d(.leftWrist), d(.rightWrist))
    }
    if trace {
        let s = tracker.state
        print(String(format: "%6.2f vis %d track %d cue %@ count %d", t, s.bodyVisible ? 1 : 0, s.isTracking ? 1 : 0, "\(s.cue)", s.count))
    }
    if tracker.state.cue == .go || tracker.state.aligning { saidTracking += 1 }
    if pose.hasPerson { personFrames += 1 }
    if false {
    }
} }
if jointStats, statFrames > 0 {
    for j in Joint.allCases where j.rawValue >= 5 {
        print(String(format: "  %-14@ found %3d%% (≥0.10: %3d%%)  mean %.2f", "\(j)" as NSString,
                     seen15[j.rawValue] * 100 / statFrames, seen10[j.rawValue] * 100 / statFrames,
                     sum[j.rawValue] / Double(statFrames)))
    }
}
print("video: \(videoURL.lastPathComponent)  exercise: \(exercise.rawValue)/\(difficulty.rawValue)\(raw ? " (raw, no stabilizer)" : "")")
print("person seen in \(personFrames) frames; said tracking / lining up in \(saidTracking) frames")
print("frames: \(frames), judgeable: \(judged) (\(frames > 0 ? judged * 100 / frames : 0)%)")
log.forEach { print($0) }
print("COUNT: \(tracker.state.count)" + (exercise.kind == .hold ? String(format: "  HELD: %.1fs", tracker.state.heldSeconds) : ""))
if let report = FormCoach.analyze(exercise: exercise, reps: tracker.repForms, hold: tracker.holdForm) {
    print("coach: \(report.tip) — \(report.message)  [score \(report.score ?? -1), wins \(report.wins.map(\.rawValue))]")
}
if let expected, expected != tracker.state.count {
    print("FAILED: expected \(expected)")
    exit(1)
}
