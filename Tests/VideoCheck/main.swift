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
let expected = rest.compactMap { Int($0) }.first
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

var frames = 0, judged = 0
var log: [String] = []
while let sample = output.copyNextSampleBuffer() {
    guard let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
    let t = CMSampleBufferGetPresentationTimeStamp(sample).seconds
    let pose = estimator.estimate(buffer, time: t)
    let events = tracker.ingest(pose, phoneSteady: true, voidRep: false)
    frames += 1
    if tracker.state.bodyVisible { judged += 1 }
    for e in events {
        log.append(String(format: "  %6.2fs  %@", t, "\(e)"))
    }
    if rest.contains("--dump"), frames % 12 == 0 {
        func d(_ j: Joint) -> String { let k = pose[j]; return String(format: "(%.2f,%.2f|%.2f)", k.x, k.y, k.score) }
        print(String(format: "%5.2f", t), "sh", d(.leftShoulder), d(.rightShoulder), "hip", d(.leftHip), d(.rightHip),
              "knee", d(.leftKnee), d(.rightKnee), "ank", d(.leftAnkle), d(.rightAnkle))
    }
    if trace {
        let s = tracker.state
        print(String(format: "%6.2f vis %d track %d cue %@ count %d", t, s.bodyVisible ? 1 : 0, s.isTracking ? 1 : 0, "\(s.cue)", s.count))
    }
}
print("video: \(videoURL.lastPathComponent)  exercise: \(exercise.rawValue)/\(difficulty.rawValue)\(raw ? " (raw, no stabilizer)" : "")")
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
