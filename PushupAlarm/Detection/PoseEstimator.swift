import Foundation
import CoreGraphics
import CoreImage
import CoreML
import CoreVideo
import Vision

/// Runs the pose model on one camera frame and returns all 17 keypoints.
///
/// ## Pose backend: MoveNet Thunder (Core ML) — the ONLY backend
///
/// MoveNet SinglePose Thunder (Google, Apache-2.0) is a fitness-focused pose
/// model with no face reliance, bundled as `MoveNetThunder.mlpackage` (fp16
/// Core ML, runs on the Neural Engine through `VNCoreMLRequest`). Output is
/// 17 COCO keypoints as (y, x, score), y measured DOWNWARD from the
/// top-left, normalized to the model input.
///
/// There is deliberately NO fallback to Apple's
/// `VNDetectHumanBodyPoseRequest`: it anchors person detection on the FACE,
/// so with the head down (the normal way to do a pushup) it loses the body
/// or misplaces the arm joints. The model ships inside the app bundle and
/// runs fully on-device (no network, no service); if it is missing the
/// build is broken and detection reports nothing rather than degrading.
///
/// ## Person crop
///
/// Google's reference pipeline doesn't feed the whole frame: it crops to the
/// person found on the previous frame so they fill the model's 256×256
/// input, which is what keeps the keypoints accurate at ANY distance.
/// Without it, a user a few metres back is a few dozen pixels tall after
/// letterboxing and the joints fall below the confidence gate.
///
/// Not tied to the camera: the same class is driven by `AVCaptureSession`
/// frames in the app and by decoded video frames in `Tests/VideoCheck`.
/// One instance per stream; call from one serial queue.
final class PoseEstimator {
    /// Which joints steer the crop.
    enum Focus {
        /// The six arm joints (pushups: the phone is close and the legs
        /// trail away out of sight).
        case arms
        /// The whole body.
        case body
    }

    private let focus: Focus
    private let request: VNCoreMLRequest?

    /// Square crop in ORIGINAL-FRAME pixels (origin bottom-left, y up). May
    /// extend past the frame; the overhang is padded black so the model has
    /// room to place joints that are cut off. nil → full-frame letterbox.
    private(set) var cropRect: CGRect?
    private var cropMisses = 0
    /// After this many misses the crop is dropped for the full frame, so a
    /// stale crop can't lock us out.
    private let cropMaxMisses = 8
    /// The crop square's side is the joints' bounding box × this.
    private var cropScale: CGFloat { focus == .arms ? 2.2 : 1.5 }
    /// Never crop tighter than this fraction of the frame's short edge.
    /// Whole-body exercises may zoom much further in, so someone at the
    /// far end of the room still fills the model's input.
    private var cropMinFraction: CGFloat { focus == .arms ? 0.5 : 0.18 }
    /// Body focus, nobody found: which zoomed-in view to try next (see
    /// `searchCrop`).
    private var searchStep = 0
    /// The crop centre is eased toward each new target to stop it jumping.
    private let cropEase: CGFloat = 0.5
    /// Joints at least this sure steer the crop.
    private let cropMinConfidence: Double = 0.18
    private let lockConfidence: Double = 0.3

    private static let armJoints: [Joint] = [.leftShoulder, .rightShoulder, .leftElbow, .rightElbow,
                                             .leftWrist, .rightWrist]

    /// MoveNet from the app bundle, loaded once for the process.
    static let bundledModel: VNCoreMLModel? = {
        guard let url = Bundle.main.url(forResource: "MoveNetThunder", withExtension: "mlmodelc") else {
            return nil
        }
        return loadModel(at: url)
    }()

    static func loadModel(at url: URL) -> VNCoreMLModel? {
        let config = MLModelConfiguration()
        config.computeUnits = .all
        guard let model = try? MLModel(contentsOf: url, configuration: config) else { return nil }
        return try? VNCoreMLModel(for: model)
    }

    /// - Parameter model: defaults to the bundled MoveNet.
    init(focus: Focus, model: VNCoreMLModel? = PoseEstimator.bundledModel) {
        self.focus = focus
        // ONE reusable request: building a new VNCoreMLRequest per frame
        // leaked request state at 30 fps until jetsam killed the app.
        if let model {
            let r = VNCoreMLRequest(model: model)
            // The input handed to Vision is already a letterboxed SQUARE, so
            // scaling it to the model's square input is distortion-free.
            r.imageCropAndScaleOption = .scaleFill
            request = r
        } else {
            request = nil
        }
    }

    var isAvailable: Bool { request != nil }

    /// Detect the pose in `pixelBuffer` (already rotated so the user is
    /// upright). Keypoints come back normalized to the frame, y up.
    func estimate(_ pixelBuffer: CVPixelBuffer, time: TimeInterval) -> PoseFrame {
        let width = CGFloat(CVPixelBufferGetWidth(pixelBuffer))
        let height = CGFloat(CVPixelBufferGetHeight(pixelBuffer))

        // Model input: the person crop, or the letterboxed full frame.
        // Either way MoveNet gets a black-padded SQUARE (undistorted) whose
        // origin in original-frame pixels (bottom-left, y up) is `origin`
        // and whose side is `side`.
        let frameSquare = max(width, height)
        let fullFrame = CGRect(x: -(frameSquare - width) / 2, y: -(frameSquare - height) / 2,
                               width: frameSquare, height: frameSquare)
        let input = cropRect ?? fullFrame
        let origin = input.origin, side = input.width
        let square = CIImage(cvPixelBuffer: pixelBuffer)
            .cropped(to: input)
            .transformed(by: CGAffineTransform(translationX: -origin.x, y: -origin.y))
            .composited(over: CIImage(color: .black))
            .cropped(to: CGRect(x: 0, y: 0, width: side, height: side))
        let handler = VNImageRequestHandler(ciImage: square, orientation: .up)

        var points = Array(repeating: Keypoint.missing, count: Joint.allCases.count)
        if let request {
            try? handler.perform([request])
            // MoveNet's output is [1, 1, 17, 3]; refuse to index anything
            // else rather than trap on a mismatched model file.
            if let arr = (request.results?.first as? VNCoreMLFeatureValueObservation)?
                    .featureValue.multiArrayValue,
               arr.shape.count == 4, arr.shape[2].intValue == 17 {
                for joint in Joint.allCases {
                    let k = NSNumber(value: joint.rawValue)
                    let y = arr[[0, 0, k, 0]].doubleValue
                    let x = arr[[0, 0, k, 1]].doubleValue
                    let score = arr[[0, 0, k, 2]].doubleValue
                    // Square coords (y-down) → original-frame pixels (y-up)
                    // → normalized to the frame.
                    let px = origin.x + CGFloat(x) * side
                    let pyUp = origin.y + (1 - CGFloat(y)) * side
                    points[joint.rawValue] = Keypoint(x: Double(px / width), y: Double(pyUp / height),
                                                      score: score)
                }
            }
        }
        updateCrop(points, width: width, height: height, fullFrame: fullFrame)
        return PoseFrame(points: points, time: time, width: Double(width), height: Double(height))
    }

    /// Re-aim the person crop from this frame's keypoints.
    private func updateCrop(_ points: [Keypoint], width: CGFloat, height: CGFloat, fullFrame: CGRect) {
        let steering: [Joint] = focus == .arms ? Self.armJoints : Joint.allCases
        // Every steering joint the model is at least somewhat sure of. One
        // placed absurdly far outside the frame is a hallucination and
        // would drag the crop off the user.
        var pts: [CGPoint] = []
        for joint in steering {
            let k = points[joint.rawValue]
            guard k.score > cropMinConfidence,
                  (-0.5...1.5).contains(k.x), (-0.5...1.5).contains(k.y) else { continue }
            pts.append(CGPoint(x: k.x * width, y: k.y * height))
        }
        // What must be solidly seen for the crop to lock on.
        let locked: Bool
        switch focus {
        case .arms:
            locked = [Joint.leftElbow, .rightElbow].allSatisfy { points[$0.rawValue].score > lockConfidence }
                && pts.count >= 4
        case .body:
            let torso = [Joint.leftShoulder, .rightShoulder, .leftHip, .rightHip]
                .filter { points[$0.rawValue].score > lockConfidence }.count
            locked = torso >= 2 && pts.count >= 6
        }
        guard locked else {
            cropMisses += 1
            guard cropMisses >= cropMaxMisses else { return }
            if focus == .body {
                // Nobody in the full frame may just mean somebody SMALL in
                // the full frame: letterboxed to the model's 256 px input,
                // a person across the room is a couple of dozen pixels
                // tall. Look through zoomed-in views in turn until one
                // finds them; the normal crop then takes over.
                if (cropMisses - cropMaxMisses) % 3 == 0 {
                    searchStep = (searchStep + 1) % 4
                    cropRect = searchCrop(searchStep, width: width, height: height)
                }
            } else if cropRect != nil {
                cropRect = nil
            }
            return
        }
        cropMisses = 0
        searchStep = 0

        var minX = pts.map(\.x).min()!, maxX = pts.map(\.x).max()!
        var minY = pts.map(\.y).min()!, maxY = pts.map(\.y).max()!
        var margin = cropScale
        if focus == .body {
            // Field recording: with only the upper body found, a crop built
            // around the joints that WERE found cut the legs out of the
            // model's view — so they could never be found, however plainly
            // they were in the picture. The crop must hold the whole
            // person, seen or not: from the torso's length, everywhere a
            // limb could reach (feet below, hands overhead, or the body
            // laid out either way along the floor).
            func mid(_ a: Joint, _ b: Joint) -> CGPoint? {
                let seen = [a, b].map { points[$0.rawValue] }.filter { $0.score > cropMinConfidence }
                guard !seen.isEmpty else { return nil }
                return CGPoint(x: seen.map(\.x).reduce(0, +) / Double(seen.count) * width,
                               y: seen.map(\.y).reduce(0, +) / Double(seen.count) * height)
            }
            guard let shoulders = mid(.leftShoulder, .rightShoulder), let hips = mid(.leftHip, .rightHip) else {
                // No torso to measure from: look at everything.
                cropRect = nil
                return
            }
            let torso = hypot(shoulders.x - hips.x, shoulders.y - hips.y)
            let reach = torso * 2.8
            minX = min(minX, hips.x - reach); maxX = max(maxX, hips.x + reach)
            minY = min(minY, hips.y - reach); maxY = max(maxY, hips.y + reach)
            margin = 1.1
        }
        let target = CGPoint(x: (minX + maxX) / 2, y: (minY + maxY) / 2)
        // Square around the joints with margin, never tighter than half the
        // short edge and never larger than the letterboxed full frame.
        let wanted = max(maxX - minX, maxY - minY) * margin
        let side = min(max(wanted, min(width, height) * cropMinFraction), fullFrame.width)
        let center: CGPoint
        if let c = cropRect {
            center = CGPoint(x: c.midX + (target.x - c.midX) * cropEase,
                             y: c.midY + (target.y - c.midY) * cropEase)
        } else {
            center = target
        }
        // Keep most of the square over real pixels: the overhang past the
        // frame is padding for cut-off joints, not a view of nothing.
        let maxOverhang = side * 0.35
        let x = min(max(center.x - side / 2, -maxOverhang), width - side + maxOverhang)
        let y = min(max(center.y - side / 2, -maxOverhang), height - side + maxOverhang)
        cropRect = side >= fullFrame.width - 1 ? nil : CGRect(x: x, y: y, width: side, height: side)
    }

    /// The views tried while searching for a far-away person: the full
    /// frame, then squares of 1×, 0.55× and 0.3× the short edge around the
    /// middle of the picture (where someone who has stepped back to fit
    /// in ends up).
    private func searchCrop(_ step: Int, width: CGFloat, height: CGFloat) -> CGRect? {
        let short = min(width, height)
        let side: CGFloat
        switch step {
        case 1: side = short
        case 2: side = short * 0.55
        case 3: side = short * 0.3
        default: return nil
        }
        return CGRect(x: (width - side) / 2, y: (height - side) / 2, width: side, height: side)
    }
}
