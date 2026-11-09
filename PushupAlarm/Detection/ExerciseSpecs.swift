import Foundation

/// The geometry of each exercise: what "start", "far end" and "back" look
/// like in pose keypoints. Every number is RELATIVE to the user's own body
/// as measured during setup (`Calibration`), so nothing depends on height,
/// build, or how far away the phone is.
///
/// Design rules shared by all of them:
///   • Only the two ends of a move are judged — never the path between.
///   • Thresholds are generous on depth (a tier decides how much), strict on
///     "did the body actually do it" (hips really dropped, feet really
///     spread) so waving a hand or nodding can never count.
///   • A frame that can't be read is skipped, never punished.

// MARK: - Shared helpers

/// A standing body, fully in view. Used as the start pose of every
/// standing exercise.
struct StandingPose {
    var shoulder: Vec
    var hip: Vec
    var knee: Vec
    var ankle: Vec
    var width: Double      // shoulder width
    var torso: Double      // shoulder–hip
    var thigh: Double      // hip–knee, vertical
    var frontal: Bool

    /// Either the pose, or the cue that explains what is missing.
    static func find(in f: PoseFrame) -> (pose: StandingPose?, cue: TrackerCue) {
        let sh = f.mid(.leftShoulder, .rightShoulder)
        let hip = f.mid(.leftHip, .rightHip)
        let knee = f.midOrEither(.leftKnee, .rightKnee)
        let ankle = f.mid(.leftAnkle, .rightAnkle)
        guard let sh, let hip else { return (nil, .showWholeBody) }
        guard let knee, let ankle else { return (nil, .showFeet) }
        guard let ls = f.pt(.leftShoulder), let rs = f.pt(.rightShoulder) else {
            return (nil, .showWholeBody)
        }
        let torso = Vec.distance(sh, hip)
        let thigh = hip.y - knee.y
        let shin = knee.y - ankle.y
        // Big enough in the picture to measure honestly. (The camera crops
        // in on the person, so this is a generous floor: it only refuses
        // someone standing at the far end of the room.)
        guard sh.y - ankle.y >= 0.14 else { return (nil, .comeCloser) }
        // Upright: stacked top to bottom, legs straight, not leaning over.
        guard sh.y > hip.y, thigh > 0, shin > 0,
              thigh >= 0.6 * shin,
              abs(sh.x - hip.x) <= 0.5 * torso else { return (nil, .getInStart) }
        let width = Vec.distance(ls, rs)
        // Shaped like a standing person. Someone on the floor facing the
        // phone (a pushup) is read by the model as a squashed "standing"
        // body — real footage shows shoulders wider than the torso is tall
        // and shins a quarter the length of the thighs. A real standing
        // body is nothing like that from any distance or phone height.
        guard shin >= 0.5 * thigh,
              width <= 1.15 * torso,
              sh.y - ankle.y >= 2.0 * width else { return (nil, .getInStart) }
        return (StandingPose(shoulder: sh, hip: hip, knee: knee, ankle: ankle,
                             width: width, torso: torso, thigh: thigh,
                             frontal: width >= 0.45 * torso), .holdStart)
    }

    var calibration: Calibration {
        Calibration(scale: thigh, floorY: ankle.y, height: hip.y - ankle.y,
                    anchor: hip, width: width, torso: torso, frontal: frontal)
    }
}

/// How far the hips have dropped toward knee height: 0 standing, ≈1 with
/// the thighs parallel to the floor. Measured against the floor line found
/// at setup, so it needs only the hips — feet hidden behind the knees at
/// the bottom of a squat don't matter.
private func hipDrop(_ f: PoseFrame, _ cal: Calibration) -> (depth: Double, hip: Vec)? {
    guard let hip = f.mid(.leftHip, .rightHip, minScore: 0.2), cal.scale > 0.01 else { return nil }
    return ((cal.height - (hip.y - cal.floorY)) / cal.scale, hip)
}

/// The user is still where they set up, at the same distance: they have
/// not walked toward or away from the phone (which changes every image
/// height and would otherwise read as a squat or a stand).
private func stillInPlace(_ f: PoseFrame, _ cal: Calibration, hip: Vec, minWidth: Double) -> Bool {
    guard abs(hip.x - cal.anchor.x) <= 1.3 * cal.scale else { return false }
    if let ankle = f.mid(.leftAnkle, .rightAnkle), ankle.y - cal.floorY > 0.35 * cal.scale {
        return false   // the feet moved up the picture: they walked away
    }
    if cal.frontal, let ls = f.pt(.leftShoulder), let rs = f.pt(.rightShoulder),
       Vec.distance(ls, rs) < minWidth * cal.width {
        return false   // the shoulders shrank: they walked away
    }
    return true
}

// MARK: - Squat

/// Progress = hip drop (0 standing … 1 thighs parallel).
struct SquatSpec: RepSpec {
    let maxRate = 8.0
    let confirmFrames = 3
    let minPhase: TimeInterval = 0.30
    private let down: Double
    private let up = 0.2

    init(difficulty: Difficulty) {
        down = [0.40, 0.55, 0.78][difficulty.level]
    }

    func start(_ f: PoseFrame) -> StartCheck {
        let found = StandingPose.find(in: f)
        guard let pose = found.pose else { return .adjust(found.cue) }
        return .ready(pose.calibration)
    }

    func read(_ f: PoseFrame, _ cal: Calibration) -> [Reading]? {
        guard let (depth, hip) = hipDrop(f, cal) else { return nil }
        let planted = stillInPlace(f, cal, hip: hip, minWidth: 0.82)
        // Knees caving in, measurable only face-on: knee gap ÷ ankle gap.
        var valgus: Double?
        if cal.frontal, let lk = f.pt(.leftKnee), let rk = f.pt(.rightKnee),
           let la = f.pt(.leftAnkle), let ra = f.pt(.rightAnkle) {
            let ankles = abs(la.x - ra.x)
            if ankles > 0.25 * cal.width { valgus = abs(lk.x - rk.x) / ankles }
        }
        return [Reading(progress: depth,
                        atPeak: planted && depth >= down,
                        atRest: depth <= up,
                        extra: valgus)]
    }
}

// MARK: - Lunge

/// Progress = hip drop, as for the squat — but the far end also needs one
/// knee clearly lower than the other (the back knee heading for the floor),
/// which is what separates a lunge from a squat.
struct LungeSpec: RepSpec {
    let maxRate = 8.0
    let confirmFrames = 3
    let minPhase: TimeInterval = 0.30
    private let down: Double
    private let up = 0.22
    private let kneeSplit = 0.22

    init(difficulty: Difficulty) {
        down = [0.30, 0.45, 0.62][difficulty.level]
    }

    func start(_ f: PoseFrame) -> StartCheck {
        let found = StandingPose.find(in: f)
        guard let pose = found.pose else { return .adjust(found.cue) }
        return .ready(pose.calibration)
    }

    func read(_ f: PoseFrame, _ cal: Calibration) -> [Reading]? {
        guard let (depth, hip) = hipDrop(f, cal) else { return nil }
        let planted = stillInPlace(f, cal, hip: hip, minWidth: 0.75)
        // With both knees visible they must be at different heights. If one
        // is hidden behind the other leg (side view) the dip alone decides.
        var split = true
        if let lk = f.pt(.leftKnee, minScore: 0.3), let rk = f.pt(.rightKnee, minScore: 0.3) {
            split = abs(lk.y - rk.y) >= kneeSplit * cal.scale
        }
        return [Reading(progress: depth,
                        atPeak: planted && split && depth >= down,
                        atRest: depth <= up)]
    }
}

// MARK: - Jumping jack

/// The far end needs BOTH the arms up and the feet apart; the start needs
/// both back. Progress = hand height above the shoulders in torso lengths
/// (≈ −1 hanging, ≈ +1 overhead); `extra` carries the foot spread in
/// shoulder widths at the top.
struct JumpingJackSpec: RepSpec {
    let maxRate = 24.0
    let confirmFrames = 2
    let minPhase: TimeInterval = 0.12
    /// Wrist height above the shoulders, in torso lengths, to count as up.
    private let armUp: Double
    /// Ankle gap, in shoulder widths, to count as open / closed.
    private let legOpen: Double
    private let armDown = -0.25

    /// "Feet back together" and "feet apart" are measured from how the user
    /// was standing at setup: people rest at anything from heels touching
    /// to hip width, and a low phone makes the feet look wider than the
    /// shoulders. Closed = their own stance plus a little; open = the
    /// tier's spread, and always clearly wider than closed.
    private func legBounds(_ cal: Calibration) -> (closed: Double, open: Double) {
        let closed = max(0.95, cal.restValue + 0.18)
        return (closed, max(legOpen, closed + 0.35))
    }

    init(difficulty: Difficulty) {
        armUp = [0.15, 0.40, 0.65][difficulty.level]
        legOpen = [1.15, 1.30, 1.55][difficulty.level]
    }

    func start(_ f: PoseFrame) -> StartCheck {
        let found = StandingPose.find(in: f)
        guard let pose = found.pose else { return .adjust(found.cue) }
        // Jacks are judged face-on (the foot spread is invisible side-on).
        guard pose.frontal else { return .adjust(.getInStart) }
        // Arms overhead must still be in the picture.
        guard pose.shoulder.y + 1.0 * pose.torso <= 1.0 else { return .adjust(.roomOverhead) }
        guard let arms = armHeight(f, shoulderY: pose.shoulder.y, torso: pose.torso),
              arms <= armDown,
              let la = f.pt(.leftAnkle), let ra = f.pt(.rightAnkle), pose.width > 0.01 else {
            return .adjust(.getInStart)
        }
        let spread = abs(la.x - ra.x) / pose.width
        // Starting with the feet already wide leaves nothing to jump to.
        guard spread <= 1.3 else { return .adjust(.getInStart) }
        var cal = pose.calibration
        cal.restValue = spread
        return .ready(cal)
    }

    /// Hand height above the shoulder line, in torso lengths: about −1 with
    /// the arms hanging, 0 straight out, +1 overhead. Falls back to the
    /// elbows when the hands leave the top of the frame.
    private func armHeight(_ f: PoseFrame, shoulderY: Double, torso: Double) -> Double? {
        guard torso > 0.01 else { return nil }
        if let w = f.mid(.leftWrist, .rightWrist, minScore: 0.2) {
            return (w.y - shoulderY) / torso
        }
        if let e = f.mid(.leftElbow, .rightElbow, minScore: 0.2) {
            // The elbow travels about half as far as the wrist.
            return (e.y - shoulderY) / torso * 1.9
        }
        return nil
    }

    func read(_ f: PoseFrame, _ cal: Calibration) -> [Reading]? {
        guard let sh = f.mid(.leftShoulder, .rightShoulder),
              let la = f.pt(.leftAnkle, minScore: 0.2), let ra = f.pt(.rightAnkle, minScore: 0.2),
              let arms = armHeight(f, shoulderY: sh.y, torso: cal.torso),
              cal.width > 0.01 else { return nil }
        let spread = abs(la.x - ra.x) / cal.width
        let legs = legBounds(cal)
        return [Reading(progress: arms,
                        atPeak: arms >= armUp && spread >= legs.open,
                        atRest: arms <= armDown && spread <= legs.closed,
                        extra: spread)]
    }
}

// MARK: - High knees

/// Two channels, one per leg. Progress = knee height relative to its hip
/// in thigh lengths, shifted so 0 = leg straight down and 1 = knee level
/// with the hip. Counts at the top of each knee drive; a leg has to come
/// back down before it can count again.
struct HighKneesSpec: RepSpec {
    // A fast knee drive peaks around 11 units/s; a mislabelled knee jumps
    // 0.8+ in a single frame (≈ 19/s at 24 fps).
    let maxRate = 13.0
    let confirmFrames = 2
    let minPhase: TimeInterval = 0.10
    let countsAtPeak = true
    private let up: Double
    private let down = 0.2

    init(difficulty: Difficulty) {
        // Knee rise is 1 − cos(thigh angle): 0.35 is a thigh about 50° from
        // straight down (a brisk march), 0.55 about 63°, 0.78 about 77°
        // (nearly level with the hip).
        up = [0.35, 0.55, 0.78][difficulty.level]
    }

    func start(_ f: PoseFrame) -> StartCheck {
        let found = StandingPose.find(in: f)
        guard let pose = found.pose else { return .adjust(found.cue) }
        return .ready(pose.calibration)
    }

    func read(_ f: PoseFrame, _ cal: Calibration) -> [Reading]? {
        guard let lh = f.pt(.leftHip, minScore: 0.2), let rh = f.pt(.rightHip, minScore: 0.2),
              let lk = f.pt(.leftKnee, minScore: 0.2), let rk = f.pt(.rightKnee, minScore: 0.2),
              cal.scale > 0.01 else { return nil }
        // Standing tall, not sitting: the hips must stay near setup height.
        let hipHeight = ((lh.y + rh.y) / 2 - cal.floorY) / cal.height
        let tall = hipHeight >= 0.8
        func leg(_ hip: Vec, _ knee: Vec) -> Reading {
            let lift = 1 + (knee.y - hip.y) / cal.scale
            return Reading(progress: lift, atPeak: tall && lift >= up, atRest: lift <= down)
        }
        return [leg(lh, lk), leg(rh, rk)]
    }
}

// MARK: - Burpee

/// Progress = how far the shoulders have come down toward the floor
/// (0 standing … ≈0.7–0.9 in a plank). The rep is floor → standing tall.
struct BurpeeSpec: RepSpec {
    let maxRate = 6.0
    let confirmFrames = 2
    let minPhase: TimeInterval = 0.35
    private let down: Double
    private let up: Double

    init(difficulty: Difficulty) {
        // Measured against real geometry: hands on the floor (a plank or a
        // crouch) drops the shoulders by 0.45–0.75 of standing height
        // depending on which way the body points; a deep squat without the
        // hands down stays under 0.4; chest to the floor is about 0.9.
        down = [0.42, 0.48, 0.70][difficulty.level]
        up = [0.16, 0.12, 0.09][difficulty.level]
    }

    func start(_ f: PoseFrame) -> StartCheck {
        let found = StandingPose.find(in: f)
        guard let pose = found.pose else { return .adjust(found.cue) }
        var cal = pose.calibration
        cal.height = pose.shoulder.y - pose.ankle.y
        cal.scale = cal.height
        return .ready(cal)
    }

    func read(_ f: PoseFrame, _ cal: Calibration) -> [Reading]? {
        guard cal.height > 0.01 else { return nil }
        // Shoulders, or the head when the shoulders are hidden on the floor.
        let y: Double
        if let sh = f.midOrEither(.leftShoulder, .rightShoulder, minScore: 0.2) {
            y = sh.y
        } else if let nose = f.pt(.nose, minScore: 0.3) {
            y = nose.y - 0.17 * cal.height
        } else {
            return nil
        }
        let drop = 1 - (y - cal.floorY) / cal.height
        // Walking away from the phone also lowers the shoulders in the
        // picture — but it shrinks them too, which going to the floor
        // never does.
        var here = true
        if cal.frontal, let ls = f.pt(.leftShoulder), let rs = f.pt(.rightShoulder),
           Vec.distance(ls, rs) < 0.7 * cal.width {
            here = false
        }
        return [Reading(progress: drop, atPeak: here && drop >= down, atRest: drop <= up)]
    }
}

// MARK: - Sit-up

/// Filmed from the side. Progress = torso angle above the floor ÷ 90
/// (0 lying flat … 1 sitting bolt upright).
struct SitupSpec: RepSpec {
    let maxRate = 8.0
    let confirmFrames = 3
    let minPhase: TimeInterval = 0.30
    private let up: Double
    private let down: Double
    private let minScore = 0.2

    init(difficulty: Difficulty) {
        up = [45.0, 58.0, 70.0][difficulty.level] / 90
        down = [36.0, 31.0, 25.0][difficulty.level] / 90
    }

    private struct Torso {
        var shoulder: Vec, hip: Vec
        var length: Double
        var angle: Double   // degrees above horizontal, ≥ 0
    }

    private func torso(_ f: PoseFrame) -> Torso? {
        guard let sh = f.midOrEither(.leftShoulder, .rightShoulder, minScore: minScore),
              let hip = f.midOrEither(.leftHip, .rightHip, minScore: minScore) else { return nil }
        let d = sh - hip
        guard d.length > 0.01 else { return nil }
        let angle = max(0, atan2(d.y, abs(d.x)) * 180 / .pi)
        return Torso(shoulder: sh, hip: hip, length: d.length, angle: angle)
    }

    func start(_ f: PoseFrame) -> StartCheck {
        guard let t = torso(f) else { return .adjust(.showWholeBody) }
        guard let knee = f.midOrEither(.leftKnee, .rightKnee, minScore: minScore) else {
            return .adjust(.showWholeBody)
        }
        // Facing the phone instead of lying side-on: the shoulders are wide
        // and the torso is foreshortened to nothing.
        if let ls = f.pt(.leftShoulder), let rs = f.pt(.rightShoulder),
           Vec.distance(ls, rs) > 0.7 * t.length {
            return .adjust(.sideOn)
        }
        guard t.length >= 0.12 else { return .adjust(.showWholeBody) }
        // Lying back, knees up — not standing and bowing (knees far below
        // the hips) and not already sitting.
        guard t.angle <= 26, knee.y >= t.hip.y - 0.15 * t.length else {
            return .adjust(.getInStart)
        }
        return .ready(Calibration(scale: t.length, floorY: t.hip.y, height: t.length,
                                  anchor: t.hip, width: t.length, torso: t.length, frontal: false))
    }

    func read(_ f: PoseFrame, _ cal: Calibration) -> [Reading]? {
        guard let t = torso(f) else { return nil }
        // The hips are the hinge: they stay on the floor where they started.
        let planted = Vec.distance(t.hip, cal.anchor) <= 0.6 * cal.scale
        let p = t.angle / 90
        return [Reading(progress: p, atPeak: planted && p >= up, atRest: planted && p <= down)]
    }
}

// MARK: - Plank

/// Filmed from the side. In pose = body roughly horizontal, propped on the
/// arms (not lying down), shoulders–hips–heels close to one line. The
/// deviation is the hip's signed offset from the shoulder–heel line in
/// body lengths: negative = sagging, positive = piked.
struct PlankSpec: HoldSpec {
    let sagBelow = -0.055
    let pikeAbove = 0.075
    /// Smallest shoulder–hip–ankle angle that still counts.
    private let minLine: Double
    private let minScore = 0.2

    init(difficulty: Difficulty) {
        minLine = [143.0, 150.0, 157.0][difficulty.level]
    }

    func read(_ f: PoseFrame) -> HoldReading? {
        guard let sh = f.midOrEither(.leftShoulder, .rightShoulder, minScore: minScore),
              let hip = f.midOrEither(.leftHip, .rightHip, minScore: minScore) else { return nil }
        guard let ankle = f.midOrEither(.leftAnkle, .rightAnkle, minScore: minScore) else {
            return HoldReading(inPose: false, deviation: nil, cue: .showFeet)
        }
        let body = ankle - sh
        let length = body.length
        guard length >= 0.25 else {
            // Head-on to the phone the body is foreshortened to a blob.
            if let ls = f.pt(.leftShoulder), let rs = f.pt(.rightShoulder),
               Vec.distance(ls, rs) > 0.5 * max(length, 0.05) {
                return HoldReading(inPose: false, deviation: nil, cue: .sideOn)
            }
            return HoldReading(inPose: false, deviation: nil, cue: .showWholeBody)
        }
        // Roughly level with the floor.
        let slope = atan2(abs(body.y), abs(body.x)) * 180 / .pi
        guard slope <= 35 else { return HoldReading(inPose: false, deviation: nil, cue: .getInStart) }

        // Propped up on the arms, not lying on the floor: the shoulders
        // sit clearly above the supporting elbow / hand and above the heels.
        let armLow = [Joint.leftElbow, .rightElbow, .leftWrist, .rightWrist]
            .compactMap { f.pt($0, minScore: minScore)?.y }.min()
        guard let armLow, sh.y - armLow >= 0.09 * length, sh.y - ankle.y >= 0.06 * length else {
            return HoldReading(inPose: false, deviation: nil, cue: .getInStart)
        }

        // Signed hip offset from the shoulder→heel line (positive = above).
        var cross = body.x * (hip.y - sh.y) - body.y * (hip.x - sh.x)
        if body.x < 0 { cross = -cross }
        let deviation = cross / (length * length)

        guard let line = Vec.angle(sh, hip, ankle), line >= minLine else {
            return HoldReading(inPose: false, deviation: deviation, cue: .straighten)
        }
        return HoldReading(inPose: true, deviation: deviation, cue: .go)
    }
}

// MARK: - Factory

enum ExerciseTrackerFactory {
    static func make(_ exercise: Exercise, difficulty: Difficulty) -> ExerciseTracking {
        switch exercise {
        case .pushup:      return PushupTracker(difficulty: difficulty)
        case .squat:       return RepTracker(spec: SquatSpec(difficulty: difficulty))
        case .lunge:       return RepTracker(spec: LungeSpec(difficulty: difficulty))
        case .jumpingJack: return RepTracker(spec: JumpingJackSpec(difficulty: difficulty))
        case .highKnees:   return RepTracker(spec: HighKneesSpec(difficulty: difficulty))
        case .burpee:      return RepTracker(spec: BurpeeSpec(difficulty: difficulty))
        case .situp:       return RepTracker(spec: SitupSpec(difficulty: difficulty))
        case .plank:       return HoldTracker(spec: PlankSpec(difficulty: difficulty))
        }
    }
}
