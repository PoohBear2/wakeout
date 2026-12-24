#if DEBUG
import Foundation

/// A synthetic player for the two camera games, from the hips up, close to
/// the phone: the counterpart of `PoseSynth` for flying and dancing. Used by
/// `Tests/PlayTests` and by the Simulator, which has no camera.
///
/// Positions are in shoulder widths around the middle of the chest, and are
/// projected into the same normalized keypoints the pose model gives, with
/// its jitter and its occasional lost or misplaced joint.
struct PlaySynth {
    /// Shoulder width in frame heights (0.45 = phone at arm's length,
    /// 0.12 = across the room).
    var size = 0.32
    /// Where the chest is in the picture, 0…1, y up.
    var chest = (x: 0.5, y: 0.42)
    /// Portrait 3:4 camera frame.
    var width = 1080.0, height = 1440.0
    /// Standard deviation of the jitter, in frame heights.
    var noise = 0.0022
    var dropout = 0.01
    var teleport = 0.002
    var rng: SplitMix64

    init(seed: UInt64) { rng = SplitMix64(seed: seed) }

    struct Pose {
        /// Whole upper body, shoulder widths.
        var sway = 0.0, bounce = 0.0
        /// Head on top of that (a nod, a tilt).
        var headX = 0.0, headY = 0.0
        /// Arms: 0 = hanging, 1 = straight out to the side, 2 = overhead.
        var left = 0.15, right = 0.15
        var turn = 0.0
    }

    mutating func frame(_ p: Pose, at t: Double, visible: Bool = true) -> PoseFrame {
        var points = Array(repeating: Keypoint.missing, count: Joint.allCases.count)
        guard visible else {
            // An empty room: low-scoring points scattered about.
            for i in points.indices {
                points[i] = Keypoint(x: rng.uniform(), y: rng.uniform(), score: rng.uniform(0.02, 0.22))
            }
            return PoseFrame(points: points, time: t, width: width, height: height)
        }
        let aspect = width / height
        func put(_ j: Joint, _ x: Double, _ y: Double, _ score: Double = 0.75) {
            // Shoulder widths → frame.
            var px = chest.x + (p.sway + x) * size / aspect
            var py = chest.y + (p.bounce + y) * size
            px += rng.gauss() * noise / aspect
            py += rng.gauss() * noise
            var s = score + rng.uniform(-0.12, 0.12)
            if rng.uniform() < dropout { s = rng.uniform(0.03, 0.15) }
            if rng.uniform() < teleport { px = rng.uniform(); py = rng.uniform() }
            if px < 0 || px > 1 || py < 0 || py > 1 { s = min(s, 0.12) }
            points[j.rawValue] = Keypoint(x: px, y: py, score: s)
        }
        let cosTurn = cos(p.turn)
        let hx = p.headX, hy = 0.62 + p.headY
        put(.nose, hx, hy, 0.85)
        put(.leftEye, hx + 0.08 * cosTurn, hy + 0.085, 0.85); put(.rightEye, hx - 0.08 * cosTurn, hy + 0.085, 0.85)
        put(.leftEar, hx + 0.185 * cosTurn, hy + 0.045); put(.rightEar, hx - 0.185 * cosTurn, hy + 0.045)
        put(.leftShoulder, 0.5 * cosTurn, 0, 0.85); put(.rightShoulder, -0.5 * cosTurn, 0, 0.85)
        for (side, raise, elbow, wrist) in [(1.0, p.left, Joint.leftElbow, Joint.leftWrist), (-1.0, p.right, .rightElbow, .rightWrist)] {
            let a = raise * .pi / 2
            let ex = 0.5 * side * cosTurn + side * sin(a) * 0.72, ey = -cos(a) * 0.72
            put(elbow, ex, ey)
            put(wrist, ex + side * sin(a * 1.05) * 0.6, ey - cos(a * 1.05) * 0.6, 0.65)
        }
        put(.leftHip, 0.3 * cosTurn, -1.35, 0.5); put(.rightHip, -0.3 * cosTurn, -1.35, 0.5)
        return PoseFrame(points: points, time: t, width: width, height: height)
    }

    // MARK: - Ways of behaving

    enum Dance: String, CaseIterable {
        /// Side-to-side with arms, about 110 BPM.
        case groove
        /// Hardly any arms, just a relaxed sway.
        case sway
        /// Arms up and down, bouncing.
        case hands
        /// Standing there, breathing, shifting weight a little.
        case still
        /// Still body, one hand waving.
        case wave
        /// Sitting up in bed scrolling: small head moves, a hand now and then.
        case phone
    }

    static func pose(_ dance: Dance, at t: Double) -> Pose {
        var p = Pose()
        switch dance {
        case .groove:
            p.sway = 0.22 * sin(t * 5.8); p.bounce = 0.07 * abs(sin(t * 5.8)); p.headX = 0.08 * sin(t * 5.8 + 0.6)
            p.left = 0.9 + 0.6 * sin(t * 5.8); p.right = 0.9 - 0.6 * sin(t * 5.8)
        case .sway:
            p.sway = 0.20 * sin(t * 3.9); p.headX = 0.07 * sin(t * 3.9 + 0.5); p.bounce = 0.03 * sin(t * 7.8)
            p.left = 0.2 + 0.08 * sin(t * 3.9); p.right = 0.2 - 0.08 * sin(t * 3.9)
        case .hands:
            p.bounce = 0.10 * abs(sin(t * 6.5)); p.left = 1.5 + 0.4 * sin(t * 6.5); p.right = 1.5 + 0.4 * sin(t * 6.5 + 0.8)
            p.headY = 0.03 * sin(t * 6.5)
        case .still:
            p.bounce = 0.012 * sin(t * 1.6); p.sway = 0.02 * sin(t * 0.5); p.headX = 0.012 * sin(t * 0.9)
        case .wave:
            p.bounce = 0.012 * sin(t * 1.6); p.right = 1.6 + 0.35 * sin(t * 8)
        case .phone:
            p.headX = 0.03 * sin(t * 0.8); p.headY = 0.03 * sin(t * 0.55); p.right = 0.55 + 0.05 * max(0, sin(t * 0.9))
        }
        return p
    }
}

/// Plays the flying game the way a person would: sees the next opening,
/// reacts a moment later, moves the head no faster than a head can move.
struct FlightPilot {
    /// Head position, shoulder widths from rest.
    private(set) var head = 0.0
    var reaction = 0.22
    /// Shoulder widths per second.
    var quickness = 1.5
    /// How far off it aims, in screen heights.
    var sloppiness = 0.0
    private var seen: [(t: Double, y: Double)] = []
    private var lastTime: Double?

    init() {}

    /// Where the head is at `t`, given the game on screen.
    mutating func move(_ tracker: FlightTracker, travel: HeadTracker.Travel, at t: Double) -> Double {
        let dt = lastTime.map { min(0.1, max(0, t - $0)) } ?? 0
        lastTime = t
        let game = tracker.game
        // Aim for the opening ahead; far from anything, ease back to rest.
        var want = FlightGame.rest
        if let next = game.nextPipe, next.x - game.wakeyX < game.tuning.spacing { want = next.gapCentre }
        seen.append((t, want))
        seen.removeAll { t - $0.t > 1 }
        guard tracker.head.target != nil else { return head }
        let goal = (seen.last { t - $0.t >= reaction } ?? seen[0]).y + sloppiness * sin(t * 1.3)
        // A person corrects by eye: move until Wakey is level with the gap.
        let rest = FlightGame.rest
        let error = goal - game.wakeyY
        let perHeight = error >= 0 ? travel.up / (1 - rest) : travel.down / rest
        head += max(-quickness * dt, min(quickness * dt, error * perHeight * min(1, dt * 9)))
        return head
    }
}
#endif
