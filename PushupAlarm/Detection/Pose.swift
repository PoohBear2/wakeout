import Foundation

/// The 17 COCO keypoints MoveNet outputs, in model order.
enum Joint: Int, CaseIterable {
    case nose = 0, leftEye, rightEye, leftEar, rightEar
    case leftShoulder, rightShoulder
    case leftElbow, rightElbow
    case leftWrist, rightWrist
    case leftHip, rightHip
    case leftKnee, rightKnee
    case leftAnkle, rightAnkle
}

/// One detected joint. `x`/`y` are normalized to the camera frame with the
/// origin at the BOTTOM-left and y pointing UP (Vision's convention), so
/// "higher on screen" is always "larger y". May lie slightly outside 0…1
/// when the model extrapolates a joint that is cut off by the frame edge.
struct Keypoint: Equatable {
    var x: Double
    var y: Double
    var score: Double

    static let missing = Keypoint(x: 0, y: 0, score: 0)
}

/// A 2-D point in "frame heights": y is the normalized y, x is the
/// normalized x multiplied by the frame's aspect ratio — so one unit is the
/// same physical length on both axes and angles/lengths are undistorted.
struct Vec: Equatable {
    var x: Double
    var y: Double

    static func + (a: Vec, b: Vec) -> Vec { Vec(x: a.x + b.x, y: a.y + b.y) }
    static func - (a: Vec, b: Vec) -> Vec { Vec(x: a.x - b.x, y: a.y - b.y) }
    static func * (a: Vec, k: Double) -> Vec { Vec(x: a.x * k, y: a.y * k) }
    var length: Double { (x * x + y * y).squareRoot() }

    static func mid(_ a: Vec, _ b: Vec) -> Vec { Vec(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2) }
    static func distance(_ a: Vec, _ b: Vec) -> Double { (a - b).length }

    /// Interior angle at `b` between the rays to `a` and `c`, in degrees.
    static func angle(_ a: Vec, _ b: Vec, _ c: Vec) -> Double? {
        let u = a - b, v = c - b
        let mu = u.length, mv = v.length
        guard mu > 1e-6, mv > 1e-6 else { return nil }
        let cosine = max(-1, min(1, (u.x * v.x + u.y * v.y) / (mu * mv)))
        return acos(cosine) * 180 / .pi
    }
}

/// Everything the pose model said about one camera frame. This is the ONLY
/// input the exercise trackers see, which is what makes them testable
/// without a camera: a test (or the DEBUG pose simulator) just fabricates
/// `PoseFrame`s.
struct PoseFrame {
    /// 17 keypoints in `Joint` order.
    var points: [Keypoint]
    /// Presentation time, seconds (monotonic).
    var time: TimeInterval
    /// Frame size in pixels (after the detection rotation, i.e. as the user
    /// appears upright).
    var width: Double
    var height: Double
    /// Joints the stabilizer is carrying on their last position because
    /// this frame did not show them (see `PoseStabilizer`). Good enough to
    /// bridge a flicker; not evidence of where the joint is NOW.
    var coasting: Set<Joint> = []

    var aspect: Double { height > 0 ? width / height : 1 }

    init(points: [Keypoint], time: TimeInterval, width: Double, height: Double) {
        self.points = points.count == Joint.allCases.count
            ? points
            : Array(repeating: .missing, count: Joint.allCases.count)
        self.time = time
        self.width = width
        self.height = height
    }

    subscript(_ joint: Joint) -> Keypoint { points[joint.rawValue] }

    /// The joint in frame-height units, or nil when the model is not sure of
    /// it (`minScore`) or placed it outside the picture (beyond `margin`,
    /// normalized). A joint outside the image is a guess, not a sighting.
    func pt(_ joint: Joint, minScore: Double = PoseFrame.defaultMinScore,
            margin: Double = 0.02) -> Vec? {
        let k = points[joint.rawValue]
        guard k.score >= minScore,
              k.x >= -margin, k.x <= 1 + margin,
              k.y >= -margin, k.y <= 1 + margin else { return nil }
        return Vec(x: k.x * aspect, y: k.y)
    }

    /// Midpoint of a left/right pair when BOTH are visible.
    func mid(_ a: Joint, _ b: Joint, minScore: Double = PoseFrame.defaultMinScore,
             margin: Double = 0.02) -> Vec? {
        guard let p = pt(a, minScore: minScore, margin: margin),
              let q = pt(b, minScore: minScore, margin: margin) else { return nil }
        return Vec.mid(p, q)
    }

    /// Midpoint of a pair, falling back to whichever side is visible. Used
    /// for side-on exercises, where the far-side joint is routinely hidden
    /// behind the body.
    func midOrEither(_ a: Joint, _ b: Joint, minScore: Double = PoseFrame.defaultMinScore,
                     margin: Double = 0.02) -> Vec? {
        let p = pt(a, minScore: minScore, margin: margin)
        let q = pt(b, minScore: minScore, margin: margin)
        if let p, let q { return Vec.mid(p, q) }
        return p ?? q
    }

    /// Is there really a person in this frame?
    ///
    /// The model ALWAYS returns 17 points: pointed at an empty room it
    /// scatters them over the furniture with low scores, and now and then
    /// a couple of them score well. Field report: jumping jacks counted
    /// with nobody in the picture. So before any rule looks at any joint,
    /// the frame as a whole has to look like a body: a shoulder and a hip
    /// the model is sure of, and most of the twelve body joints at least
    /// plausibly placed inside the picture.
    var hasPerson: Bool {
        func sure(_ a: Joint, _ b: Joint, _ score: Double) -> Bool {
            pt(a, minScore: score) != nil || pt(b, minScore: score) != nil
        }
        // Half the body joints is enough: mid-rep, limbs blur and hide
        // behind each other, and a real person must not flicker out.
        guard sure(.leftShoulder, .rightShoulder, 0.3), sure(.leftHip, .rightHip, 0.25) else { return false }
        let found = PoseFrame.bodyJoints.filter { pt($0, minScore: 0.2, margin: 0.08) != nil }.count
        return found >= 6
    }

    /// Head and both shoulders: all that dance mode and the flying game need.
    var hasUpperBody: Bool {
        pt(.leftShoulder, minScore: 0.30, margin: 0.04) != nil && pt(.rightShoulder, minScore: 0.30, margin: 0.04) != nil
            && (pt(.nose, minScore: 0.30) != nil || mid(.leftEye, .rightEye, minScore: 0.30) != nil)
    }

    static let bodyJoints: [Joint] = [
        .leftShoulder, .rightShoulder, .leftElbow, .rightElbow, .leftWrist, .rightWrist,
        .leftHip, .rightHip, .leftKnee, .rightKnee, .leftAnkle, .rightAnkle,
    ]

    /// MoveNet's scores stay meaningful without a visible face, so a real
    /// gate is safe; 0.25 sits between Google's samples (0.3) and the floor
    /// below which positions are noise (~0.15).
    static let defaultMinScore = 0.25
}
