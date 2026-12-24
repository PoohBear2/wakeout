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

/// The feet, when they are really in the picture.
///
/// Field report: "my whole body was in frame except my feet, I did jumping
/// jacks, and nothing counted." The model ALWAYS returns two ankles. With
/// the feet below the bottom of the picture it pins them to the edge, just
/// under the knees, and on a fair share of frames it is confident enough
/// about them to pass any score gate (measured on real footage with the
/// feet cropped out: placed 1–5% above the edge, scored 0.15–0.3 on up to a
/// quarter of the frames). Read as sightings, those guesses said "shins a
/// third of their real length" (so the body never looked like a standing
/// person), "feet that are not opening" (so no jumping jack reached its far
/// end), "feet that moved up the picture" (so a squat read as walking
/// away) and "a foot that never leaves the floor" (high knees) — and
/// because they came and went, the floor line jumped about and setup never
/// settled.
///
/// A real ankle is a shin below its knee, clear of the bottom edge. One
/// that is not — less than `minShin` of the leg's own length under the
/// knee, or in the strip along the edge where the guesses are put (a guess
/// there has about the right HEIGHT when the cut is only just above the
/// ankle, but it still hangs straight under the knee whatever the foot is
/// doing) — is the edge of the picture, not a foot, and is simply not in
/// view. Nothing is ever refused because of it: every rule that uses the
/// feet has a way to do without, so a real foot standing on the very edge
/// loses nothing by being left out.
struct Feet {
    var left: Vec?
    var right: Vec?

    var both: (left: Vec, right: Vec)? {
        guard let left, let right else { return nil }
        return (left, right)
    }
    /// Midpoint of both, or whichever is in view.
    var mid: Vec? {
        if let left, let right { return Vec.mid(left, right) }
        return left ?? right
    }
    var bothMid: Vec? { both.map { Vec.mid($0.left, $0.right) } }

    /// A shin shorter than this share of the leg's reference length is a
    /// guess. Standing, a shin is about as long as the thigh (0.85–1.0 of
    /// it in the picture) and 0.8 of the torso; the guesses measured 0.35–
    /// 0.55. Bending the knee toward the phone (a squat) shortens the
    /// thigh, not the shin, so the reference is the longer of the two.
    static let minShin = 0.62
    /// The strip along the bottom of the picture where cut-off ankles are
    /// pinned (measured: 1–5% of the picture's height above the edge).
    static let edgeBand = 0.055

    static func find(in f: PoseFrame, minScore: Double = StandingPose.legScore) -> Feet {
        let torso: Double? = {
            guard let sh = f.midOrEither(.leftShoulder, .rightShoulder, minScore: 0.15, margin: 0.08),
                  let hip = f.midOrEither(.leftHip, .rightHip, minScore: 0.15, margin: 0.08) else { return nil }
            return Vec.distance(sh, hip)
        }()
        func foot(_ ankle: Joint, _ knee: Joint, _ hip: Joint) -> Vec? {
            guard let a = f.pt(ankle, minScore: minScore, margin: StandingPose.legMargin),
                  let k = f.pt(knee, minScore: StandingPose.legScore, margin: StandingPose.legMargin) else { return nil }
            var reference = 0.8 * (torso ?? 0)
            if let h = f.pt(hip, minScore: 0.15, margin: StandingPose.legMargin) {
                reference = max(reference, Vec.distance(h, k))
            }
            guard a.y >= edgeBand, reference > 0.01, Vec.distance(k, a) >= minShin * reference else { return nil }
            return a
        }
        return Feet(left: foot(.leftAnkle, .leftKnee, .leftHip),
                    right: foot(.rightAnkle, .rightKnee, .rightHip))
    }
}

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
    var shin: Double?      // knee–ankle, vertical; nil when the feet are a guess
    var frontal: Bool

    /// Either the pose, or the cue that explains what is missing.
    static func find(in f: PoseFrame) -> (pose: StandingPose?, cue: TrackerCue) {
        // Field report: "my feet are showing yet it's not registering".
        // From across a room, in morning light, the model is routinely
        // unsure of the legs — so the lower body is believed at a much
        // lower score than the torso, one ankle is enough, and a foot the
        // model places just past the bottom edge still counts.
        let sh = f.mid(.leftShoulder, .rightShoulder, minScore: Self.torsoScore)
        let hip = f.midOrEither(.leftHip, .rightHip, minScore: Self.torsoScore)
        let kneeSeen = f.midOrEither(.leftKnee, .rightKnee, minScore: Self.legScore, margin: Self.legMargin)
        // The feet only when they are really in the picture (see `Feet`).
        let ankleSeen = Feet.find(in: f).mid
        guard let sh, let hip else { return (nil, .showWholeBody) }
        // The legs have to be SEEN, not assumed — a torso alone is not a
        // person standing in view. A knee is enough, though: feet at the
        // very edge of the picture are the joint the model loses most, and
        // with a knee in view the floor is one shin below it.
        guard let knee = kneeSeen else { return (nil, .showFeet) }
        // …and a knee is a thigh below its hip. With the picture ending at
        // the waist the model pins the knees to the bottom edge, just under
        // the hips (as it does the feet — see `Feet`): a "thigh" a fraction
        // of the torso's length is the edge of the picture, and someone
        // seen only from the waist up may just as well be sitting in bed.
        guard hip.y - knee.y >= Self.minThigh * Vec.distance(sh, hip) else { return (nil, .showFeet) }
        let feetSeen = ankleSeen != nil
        let ankle = ankleSeen ?? Vec(x: knee.x, y: knee.y - 0.95 * (hip.y - knee.y))
        guard let ls = f.pt(.leftShoulder, minScore: Self.torsoScore),
              let rs = f.pt(.rightShoulder, minScore: Self.torsoScore) else {
            return (nil, .showWholeBody)
        }
        let torso = Vec.distance(sh, hip)
        let thigh = hip.y - knee.y
        let shin = knee.y - ankle.y
        // Any distance works: the camera crops in on the person, and every
        // threshold is relative to their own size. This only refuses a body
        // so small that the joints are a few pixels apart.
        guard sh.y - ankle.y >= 0.05 else { return (nil, .comeCloser) }
        // Upright: stacked top to bottom, legs straight, not leaning over.
        guard sh.y > hip.y, thigh > 0, shin > 0,
              !feetSeen || thigh >= 0.45 * shin,
              abs(sh.x - hip.x) <= 0.65 * torso else { return (nil, .getInStart) }
        let width = Vec.distance(ls, rs)
        // Shaped like a standing person. Someone on the floor facing the
        // phone (a pushup) is read by the model as a squashed "standing"
        // body — real footage shows shoulders wider than the torso is tall
        // and shins a quarter the length of the thighs. A real standing
        // body is nothing like that from any distance or phone height.
        // (Loosened from 0.5 / 1.15 / 2.0: a phone on the floor looking up
        // foreshortens the torso, one very close stretches the legs.)
        guard !feetSeen || shin >= 0.4 * thigh,
              width <= 1.35 * torso,
              sh.y - ankle.y >= 1.7 * width else { return (nil, .getInStart) }
        return (StandingPose(shoulder: sh, hip: hip, knee: knee, ankle: ankle,
                             width: width, torso: torso, thigh: thigh,
                             shin: feetSeen ? shin : nil,
                             frontal: width >= 0.4 * torso), .holdStart)
    }

    /// Score gates for setup. The stabilizer has already thrown out lone
    /// sightings, so these can sit near its own floor.
    static let torsoScore = 0.2
    static let legScore = 0.15
    /// How far outside the picture a leg joint may be placed and still count.
    static let legMargin = 0.08
    /// Shortest believable thigh, in torso lengths. Standing it is 0.75–
    /// 0.95 of the torso from any phone height; the edge guesses are a
    /// third of that.
    static let minThigh = 0.5

    var calibration: Calibration {
        Calibration(scale: thigh, floorY: ankle.y, height: hip.y - ankle.y,
                    anchor: hip, width: width, torso: torso, frontal: frontal,
                    feet: shin != nil,
                    straight: shin.map { $0 > 0.01 ? thigh / $0 : 0 } ?? 0,
                    upright: torso > 0.01 ? thigh / torso : 0,
                    top: shoulder.y)
    }
}

/// The user has walked since they were measured: the feet are not where
/// they were (a step to either side, or toward / away from a phone up on
/// a desk) or, when the feet can't be read or the phone is on the floor
/// (where a step back barely moves the feet in the picture), the
/// shoulders have changed size. A crouch on the spot does neither: the
/// feet stay put and a forward lean brings the shoulders a few per cent
/// closer at most. This is what makes re-measuring the user safe — see
/// `RepTracker`.
private func moved(_ f: PoseFrame, _ cal: Calibration) -> Bool {
    if cal.frontal, let ls = f.pt(.leftShoulder, minScore: 0.15), let rs = f.pt(.rightShoulder, minScore: 0.15),
       cal.width > 0.01, abs(Vec.distance(ls, rs) / cal.width - 1) > 0.10 {
        return true
    }
    if cal.feet, let ankle = Feet.find(in: f).bothMid {
        return abs(ankle.y - cal.floorY) > 0.2 * cal.scale || abs(ankle.x - cal.anchor.x) > 0.8 * cal.scale
    }
    return false
}

/// The shoulders came down with the hips. In a real squat or lunge the
/// whole upper body descends at least as far as the hips do; when only the
/// hip keypoints move (the model sliding them down the body for a moment
/// as the hands cross them, or loose clothing) the shoulders stay put. A
/// third of the hip's travel is asked for. (It was half, which is not
/// generous up close: standing near a low phone, the lean forward into the
/// squat brings the shoulders toward the lens, which lifts them in the
/// picture — measured there, they come down by half of what the hips do,
/// and honest reps were landing on the line.) Skipped when the shoulders
/// can't be read.
private func shouldersFollow(_ f: PoseFrame, _ cal: Calibration, depth: Double) -> Bool {
    guard cal.top > 0, depth > 0,
          let sh = f.midOrEither(.leftShoulder, .rightShoulder, minScore: 0.15, margin: 0.08) else { return true }
    return cal.top - sh.y >= 0.35 * depth * cal.scale
}

/// How far the hips have dropped toward knee height: 0 standing, ≈1 with
/// the thighs parallel to the floor. Measured against the floor line found
/// at setup, so it needs only the hips — feet hidden behind the knees at
/// the bottom of a squat don't matter.
private func hipDrop(_ f: PoseFrame, _ cal: Calibration) -> (depth: Double, hip: Vec)? {
    guard let hip = f.midOrEither(.leftHip, .rightHip, minScore: 0.15), cal.scale > 0.01 else { return nil }
    return ((cal.height - (hip.y - cal.floorY)) / cal.scale, hip)
}

/// The user is still where they set up, at the same distance: they have
/// not walked toward or away from the phone (which changes every image
/// height and would otherwise read as a squat or a stand).
private func stillInPlace(_ f: PoseFrame, _ cal: Calibration, hip: Vec, minWidth: Double) -> Bool {
    guard abs(hip.x - cal.anchor.x) <= 1.8 * cal.scale else { return false }
    if cal.feet, let ankle = Feet.find(in: f, minScore: PoseFrame.defaultMinScore).bothMid,
       ankle.y - cal.floorY > 0.25 * cal.scale {
        return false   // the feet moved up the picture: they walked away
    }
    if cal.frontal, let ls = f.pt(.leftShoulder), let rs = f.pt(.rightShoulder) {
        let width = Vec.distance(ls, rs) / cal.width
        if width < minWidth { return false }   // the shoulders shrank: they walked away
        // Walking away shrinks the shoulders AND the torso together, from
        // the first step. A squat does neither (leaning toward the phone
        // widens the shoulders a little and foreshortens the torso a
        // little), and turning shrinks only the shoulders.
        if width < 0.93, cal.torso > 0.01, let sh = f.mid(.leftShoulder, .rightShoulder),
           Vec.distance(sh, hip) < 0.93 * cal.torso {
            return false
        }
    }
    return true
}

// MARK: - Squat

/// Progress = hip drop (0 standing … 1 thighs parallel).
///
/// The two ends are far apart on purpose. Field report: phantom squats and
/// nonsense coaching. The far end had been lowered tier by tier to count
/// shallow reps, while "back up" stayed at a quarter of a thigh — leaving
/// a Beginner band of 0.07 thigh (about 3 cm), inside the pose model's
/// own jitter: someone pausing part way down was counted over and over,
/// and every one of those "reps" was recorded as a two-tenths-of-a-second
/// drop, which the coach then dutifully reported. Standing back up is now
/// 0.15 thigh (6 cm) — any honest rep passes it — so the narrowest band
/// is 0.17 thigh, several times the jitter.
struct SquatSpec: RepSpec {
    let maxRate = 8.0
    let confirmFrames = 3
    let minPhase: TimeInterval = 0.25
    private let down: Double
    private let up = 0.15

    init(difficulty: Difficulty) {
        down = [0.32, 0.44, 0.64][difficulty.level]
    }

    func start(_ f: PoseFrame) -> StartCheck {
        let found = StandingPose.find(in: f)
        guard let pose = found.pose else { return .adjust(found.cue) }
        return .ready(pose.calibration)
    }

    func read(_ f: PoseFrame, _ cal: Calibration) -> [Reading]? {
        guard let (depth, hip) = hipDrop(f, cal) else { return nil }
        let planted = stillInPlace(f, cal, hip: hip, minWidth: 0.86)
        // Knees caving in, measurable only face-on: knee gap ÷ ankle gap.
        var valgus: Double?
        if cal.frontal, let lk = f.pt(.leftKnee), let rk = f.pt(.rightKnee),
           let (la, ra) = Feet.find(in: f, minScore: PoseFrame.defaultMinScore).both {
            let ankles = abs(la.x - ra.x)
            if ankles > 0.25 * cal.width { valgus = abs(lk.x - rk.x) / ankles }
        }
        return [Reading(progress: depth,
                        atPeak: planted && depth >= down && shouldersFollow(f, cal, depth: depth),
                        atRest: depth <= up,
                        extra: valgus, displaced: !planted || moved(f, cal))]
    }
}

// MARK: - Lunge

/// Progress = hip drop, as for the squat — but the far end also needs one
/// knee clearly lower than the other (the back knee heading for the floor),
/// which is what separates a lunge from a squat.
struct LungeSpec: RepSpec {
    let maxRate = 8.0
    let confirmFrames = 3
    let minPhase: TimeInterval = 0.25
    private let down: Double
    /// Back to standing: see `SquatSpec` for why this sits well below the
    /// far end of every tier.
    private let up = 0.12
    private let kneeSplit = 0.12

    init(difficulty: Difficulty) {
        down = [0.30, 0.36, 0.46][difficulty.level]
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
                        atPeak: planted && split && depth >= down && shouldersFollow(f, cal, depth: depth),
                        atRest: depth <= up, displaced: !planted || moved(f, cal))]
    }
}

// MARK: - Jumping jack

/// Arms up with the feet apart, then arms back down. Progress = hand
/// height above the shoulders in torso lengths (≈ −1 hanging, ≈ +1
/// overhead); `extra` carries the foot spread in shoulder widths at the top.
///
/// Field report: "I see the skeleton across my whole body, I do jumping
/// jacks, and it doesn't register." The first version asked for too much
/// that a real person doesn't do: stand still with the arms down to begin,
/// land with the feet as narrow as that first stance, jump them to a width
/// fixed at setup. Now:
///   • any standing frame starts it — walk in and go;
///   • "feet apart" is measured against the narrowest the feet have been in
///     the last few seconds, not a stance captured once;
///   • coming back only needs the arms down (the feet closing is implied:
///     they have to close before they can open again).
/// Arms alone still never count while the feet can be seen not moving.
final class JumpingJackSpec: RepSpec {
    let maxRate = 40.0
    let confirmFrames = 2
    /// Fast cardio: the arms are only briefly down. The far end already
    /// needs both arms up AND the feet open, which noise alone can't fake.
    let restFrames = 2
    let minPhase: TimeInterval = 0.10
    let alignHold: TimeInterval = 0.12
    /// Walk in and go: nothing below depends on having stood still.
    let steadyStart = false
    let remeasures = false
    /// Wrist height above the shoulders, in torso lengths, to count as up.
    private let armUp: Double
    /// How much wider than their narrowest the feet must get, in shoulder
    /// widths.
    private let legOpen: Double
    /// Arms back down: hands a third of a torso below the shoulder line.
    /// Hanging arms read about −1, so every honest rep passes with room to
    /// spare; hands fidgeting about chest height never get there.
    private let armDown = -0.3

    /// Recent foot spreads, for "narrowest lately".
    private var spreads: [(t: TimeInterval, v: Double)] = []
    private var kneeSpreads: [(t: TimeInterval, v: Double)] = []
    /// How far the knees open compared with the feet.
    private let kneeShare = 0.5
    private let memory: TimeInterval = 4

    init(difficulty: Difficulty) {
        // Hands to about the top of the head / clearly overhead / arms
        // straight up; each foot a few centimetres out / a small hop / a
        // proper jump. (A first version let hands AT shoulder height with
        // the feet a hand's width apart count on Beginner — which is what
        // someone shuffling about and gesturing does.)
        armUp = [0.20, 0.35, 0.55][difficulty.level]
        legOpen = [0.25, 0.35, 0.50][difficulty.level]
    }

    func start(_ f: PoseFrame) -> StartCheck {
        let found = StandingPose.find(in: f)
        guard let pose = found.pose else { return .adjust(found.cue) }
        // Jacks are judged face-on (the foot spread is invisible side-on).
        guard pose.frontal else { return .adjust(.getInStart) }
        // The hands have to be SEEN going up: the picture must reach as far
        // above the shoulders as this tier asks the hands to go. (The head
        // may be cut off; the room for the arms may not.)
        guard (1 - topBand - pose.shoulder.y) / pose.torso >= armUp + 0.05 else { return .adjust(.roomOverhead) }
        return .ready(pose.calibration)
    }

    /// Hand height above the shoulder line, in torso lengths: about −1 with
    /// the arms hanging, 0 straight out, +1 overhead. Falls back to the
    /// elbows when the hands leave the top of the frame or blur away.
    ///
    /// Standing close, the hands leave the top of the picture at the top
    /// of a jack — and the model then pins them to the top edge. A hand in
    /// the top few per cent of the picture, or one that was on its way up
    /// when it left a picture with no room left above it, is therefore
    /// read as "at least as high as the top of the picture": true whatever
    /// it is doing up there, and enough for the rep whenever the picture
    /// reaches as far above the shoulders as the tier asks the hands to
    /// go. (`start` asks for that much room.) Arms that vanish while
    /// hanging, or with plenty of picture above them, are simply not seen.
    private func armHeight(_ f: PoseFrame, shoulderY: Double, torso: Double) -> Double? {
        guard torso > 0.01 else { return nil }
        let edge = (1 - topBand - shoulderY) / torso
        /// Both joints. `fresh`: actually seen on this frame, not carried
        /// over from the last few.
        func pair(_ a: Joint, _ b: Joint, fresh: Bool) -> (mid: Vec, atEdge: Bool)? {
            if fresh, f.coasting.contains(a) || f.coasting.contains(b) { return nil }
            guard let p = f.pt(a, minScore: 0.15, margin: 0.08),
                  let q = f.pt(b, minScore: 0.15, margin: 0.08) else { return nil }
            return (Vec.mid(p, q), max(p.y, q.y) > 1 - topBand)
        }
        func height(fresh: Bool) -> Double? {
            if let w = pair(.leftWrist, .rightWrist, fresh: fresh) {
                return w.atEdge ? max(edge, (w.mid.y - shoulderY) / torso) : (w.mid.y - shoulderY) / torso
            }
            // The elbow travels about half as far as the wrist.
            if let e = pair(.leftElbow, .rightElbow, fresh: fresh) {
                return e.atEdge ? max(edge, (e.mid.y - shoulderY) / torso * 1.9) : (e.mid.y - shoulderY) / torso * 1.9
            }
            return nil
        }
        if let seen = height(fresh: true) {
            armTrail.removeAll { f.time - $0.t > armCoast || $0.t >= f.time }
            armTrail.append((f.time, seen))
            if armTrail.count > 3 { armTrail.removeFirst() }
            return seen
        }
        // Not seen on this frame. Out through the top?
        if let last = armTrail.last, let before = armTrail.dropLast().last,
           f.time >= last.t, f.time - last.t <= armCoast,
           last.v >= armLeaving, last.v > before.v, edge < overheadReach,
           f.pt(.leftShoulder, minScore: 0.2) != nil, f.pt(.rightShoulder, minScore: 0.2) != nil {
            return max(last.v, edge)
        }
        // Otherwise a flicker: the stabilizer's carried-over position will do.
        return height(fresh: false)
    }

    /// The top of the picture: a hand placed here is the edge, not a hand.
    private let topBand = 0.04
    /// Arms last seen at least this high and rising (hanging is about −1,
    /// "back down" is −0.3) can have left through the top.
    private let armLeaving = -0.65
    /// How far above the shoulders a raised hand gets, in torso lengths:
    /// with this much picture above the shoulders the hands stay in view.
    private let overheadReach = 1.2
    /// The last few arm heights that were actually seen.
    private var armTrail: [(t: TimeInterval, v: Double)] = []
    /// How long arms that left through the top are taken to still be up.
    private let armCoast: TimeInterval = 0.6

    /// Ankle gap in shoulder widths, when both feet are really in view.
    private func ankleSpread(_ f: PoseFrame, width: Double) -> Double? {
        guard let (la, ra) = Feet.find(in: f).both, width > 0.01 else { return nil }
        return abs(la.x - ra.x) / width
    }

    /// Knee gap in shoulder widths. With the feet out of the picture the
    /// knees are the legs' evidence: they open about half as far as the
    /// feet do.
    private func kneeSpread(_ f: PoseFrame, width: Double) -> Double? {
        guard let lk = f.pt(.leftKnee, minScore: StandingPose.legScore, margin: StandingPose.legMargin),
              let rk = f.pt(.rightKnee, minScore: StandingPose.legScore, margin: StandingPose.legMargin),
              width > 0.01 else { return nil }
        return abs(lk.x - rk.x) / width
    }

    /// Has this gap opened by `needed` over the narrowest it has been
    /// lately? (Second-lowest reading, so one bad frame can't set it.)
    private func opened(_ value: Double, _ history: inout [(t: TimeInterval, v: Double)],
                        at t: TimeInterval, needed: Double) -> Bool {
        history.removeAll { t - $0.t > memory || $0.t > t }
        history.append((t, value))
        let sorted = history.map(\.v).sorted()
        return value >= sorted[min(1, sorted.count - 1)] + needed
    }

    func read(_ f: PoseFrame, _ cal: Calibration) -> [Reading]? {
        guard let sh = f.midOrEither(.leftShoulder, .rightShoulder, minScore: 0.2),
              let arms = armHeight(f, shoulderY: sh.y, torso: cal.torso),
              cal.width > 0.01 else { return nil }
        // Feet in mid-jump are a blur the model often can't place: a frame
        // where they can't be read is judged on the arms alone rather than
        // thrown away. Whenever they CAN be read they have to have opened.
        //
        // The legs are read from the feet when the feet are in the picture
        // and from the knees when they are not (feet below the bottom of
        // the frame are the single most common way to be "almost" in
        // view). Both histories are kept up to date on every frame, so
        // switching from one to the other never starts from nothing.
        let spread = ankleSpread(f, width: cal.width)
        let knees = kneeSpread(f, width: cal.width)
        let feetOpen = spread.map { opened($0, &spreads, at: f.time, needed: legOpen) }
        let kneesOpen = knees.map { opened($0, &kneeSpreads, at: f.time, needed: kneeShare * legOpen) }
        let open = feetOpen ?? kneesOpen ?? true
        // BOTH arms: one hand waving overhead is not a jack.
        var both = true
        for joints in [(Joint.leftWrist, Joint.leftElbow), (.rightWrist, .rightElbow)] {
            guard let p = f.pt(joints.0, minScore: 0.15, margin: 0.08)
                    ?? f.pt(joints.1, minScore: 0.15, margin: 0.08) else { continue }
            if p.y < sh.y - 0.15 * cal.torso { both = false }
        }
        return [Reading(progress: arms,
                        atPeak: arms >= armUp && open && both,
                        atRest: arms <= armDown,
                        extra: spread)]
    }
}

// MARK: - High knees

/// Two channels, one per leg. Progress = knee height relative to its hip
/// in thigh lengths, shifted so 0 = leg straight down and 1 = knee level
/// with the hip. Counts at the top of each knee drive; a leg has to come
/// back down before it can count again.
final class HighKneesSpec: RepSpec {
    // A fast knee drive peaks around 11 units/s; a mislabelled knee jumps
    // 0.8+ in a single frame (≈ 19/s at 24 fps).
    let maxRate = 13.0
    let confirmFrames = 2
    let minPhase: TimeInterval = 0.10
    let countsAtPeak = true
    let remeasures = false
    private let up: Double
    /// Leg back down: a thigh within about 28° of straight down. Each knee
    /// rise is measured against the other, standing, leg, so the reading
    /// is noisy (two thigh lengths, both jittering) — the gap to the far
    /// end has to be wide, or a knee held half up flickers across both.
    private let down = 0.12
    /// The standing leg's thigh length over the last second.
    private var supports: [(t: TimeInterval, v: Double)] = []

    init(difficulty: Difficulty) {
        // Knee rise is 1 − cos(thigh angle): 0.36 is a thigh about 50° from
        // straight down (a brisk march), 0.45 about 57°, 0.62 about 68°
        // (most of the way to level with the hip).
        up = [0.36, 0.45, 0.62][difficulty.level]
    }

    func start(_ f: PoseFrame) -> StartCheck {
        let found = StandingPose.find(in: f)
        guard let pose = found.pose else { return .adjust(found.cue) }
        return .ready(pose.calibration)
    }

    func read(_ f: PoseFrame, _ cal: Calibration) -> [Reading]? {
        guard let lh = f.pt(.leftHip, minScore: 0.15), let rh = f.pt(.rightHip, minScore: 0.15),
              let lk = f.pt(.leftKnee, minScore: 0.15), let rk = f.pt(.rightKnee, minScore: 0.15),
              cal.scale > 0.01 else { return nil }
        // Each knee is measured against the OTHER leg as it is right now:
        // the leg being stood on is a full thigh length, hip to knee, in
        // this very frame. (It used to be the thigh length measured once
        // at setup — taken while the user was still stepping back from
        // the phone, it was the wrong size for the rest of the session and
        // no knee could ever reach it.) The middle value of the last
        // second is used, so one misplaced knee can't stretch it.
        supports.removeAll { f.time - $0.t > 1 || $0.t > f.time }
        let standingLeg = max(lh.y - lk.y, rh.y - rk.y)
        supports.append((f.time, standingLeg))
        let support = supports.map(\.v).sorted()[supports.count / 2]
        guard support > 0.01 else { return nil }
        // Standing tall, not sitting: sat down, BOTH thighs are level and
        // there is no straight leg to measure against. Judged on this
        // frame alone — the moment of sitting down must not borrow the
        // standing leg of a second ago.
        var tall: Bool
        if let sh = f.midOrEither(.leftShoulder, .rightShoulder, minScore: 0.2) {
            tall = standingLeg >= 0.5 * Vec.distance(sh, Vec.mid(lh, rh))
        } else {
            tall = ((lh.y + rh.y) / 2 - cal.floorY) / cal.height >= 0.8
        }
        // …and one leg really is still straight under the user. Sinking
        // into a squat or onto a chair shortens BOTH thighs together; a
        // knee drive shortens one.
        if standingLeg < 0.8 * support { tall = false }
        // Leg down = knee down AND, when both feet can be read, this foot
        // back near the other (standing) foot. The knee reading is the
        // noisiest in the app — two thigh lengths, both jittering — and
        // on its own a knee held half up could flicker across "down" and
        // "up" in a few frames; a foot a third of a thigh off the floor
        // settles it. Measured against the other foot, not a floor line,
        // so drifting about while running on the spot changes nothing.
        // Only feet that are really in the picture (see `Feet`): an ankle
        // pinned to the bottom edge never leaves the floor.
        let feet = Feet.find(in: f)
        let la = feet.left, ra = feet.right
        func footDown(_ ankle: Vec?) -> Bool {
            guard let ankle, let la, let ra else { return true }
            return ankle.y - min(la.y, ra.y) <= 0.3 * support
        }
        // …and a knee driven up takes the foot with it: at the lowest
        // tier's line the foot is a third of a thigh off the floor. A knee
        // the model hallucinates somewhere up the body for a frame or two
        // (which the stabilizer's median can let through for exactly the
        // two frames the far end needs) leaves the foot where it was.
        func footUp(_ ankle: Vec?) -> Bool {
            guard let ankle, let la, let ra else { return true }
            return ankle.y - min(la.y, ra.y) >= 0.12 * support
        }
        // …and a knee is attached to its hip. Driven up, it ends in front
        // of the hip: about level with it at most, and no further to the
        // side than the thigh is long. With the feet out of the picture
        // (nothing above to vouch for the knee) this is what stops a knee
        // the model places somewhere else in the room from being a rep.
        func attached(_ hip: Vec, _ knee: Vec, _ lift: Double) -> Bool {
            lift <= 2.0 && abs(knee.x - hip.x) <= 0.8 * support
        }
        // With the foot out of the picture nothing vouches for the knee
        // but the knee, and "thigh looks shorter" is two jittering joints.
        // So the knee itself has to have come up, measured against the
        // other knee: a drive that shortens the thigh by `up` lifts the
        // knee by the same amount (three quarters of it is asked for).
        func risen(_ knee: Vec, _ other: Vec, _ ankle: Vec?) -> Bool {
            ankle != nil || knee.y - other.y >= 0.75 * up * support
        }
        func leg(_ hip: Vec, _ knee: Vec, _ other: Vec, _ ankle: Vec?) -> Reading {
            let lift = 1 - (hip.y - knee.y) / support
            return Reading(progress: lift,
                           atPeak: tall && lift >= up && footUp(ankle) && attached(hip, knee, lift)
                               && risen(knee, other, ankle),
                           atRest: lift <= down && footDown(ankle))
        }
        return [leg(lh, lk, rk, la), leg(rh, rk, lk, ra)]
    }
}

// MARK: - Burpee

/// Progress = how far the shoulders have come down toward the floor
/// (0 standing … ≈0.7–0.9 in a plank). The rep is floor → standing tall.
struct BurpeeSpec: RepSpec {
    let maxRate = 6.0
    let confirmFrames = 2
    let minPhase: TimeInterval = 0.30
    private let down: Double
    private let up: Double

    init(difficulty: Difficulty) {
        // Measured against real geometry: hands on the floor (a plank or a
        // crouch) drops the shoulders by 0.45–0.75 of standing height
        // depending on which way the body points; a deep squat without the
        // hands down stays under 0.4; chest to the floor is about 0.9.
        down = [0.40, 0.44, 0.62][difficulty.level]
        // Standing again: shoulders back within a tenth of standing height.
        // A half crouch drops them about 0.2, so with "up" at 0.22 bobbing
        // between a crouch and the floor counted as rep after rep.
        up = [0.10, 0.08, 0.06][difficulty.level]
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
        if let sh = f.midOrEither(.leftShoulder, .rightShoulder, minScore: 0.15) {
            y = sh.y
        } else if let nose = f.pt(.nose, minScore: 0.2) {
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
           Vec.distance(ls, rs) < 0.6 * cal.width {
            here = false
        }
        // Standing tall means the HIPS are up too. Shoulders alone can be
        // fooled: a half crouch leaning toward a phone propped on a desk
        // brings the shoulders toward the lens, which lifts them in the
        // picture almost back to standing height. Hips within an eighth
        // of their standing height (about a hand's width) when they can
        // be read; shoulders alone otherwise.
        var hipsUp = true
        if let hip = f.midOrEither(.leftHip, .rightHip, minScore: 0.15),
           cal.anchor.y - cal.floorY > 0.01 {
            hipsUp = (cal.anchor.y - hip.y) / (cal.anchor.y - cal.floorY) <= 0.12
        }
        return [Reading(progress: drop, atPeak: here && drop >= down, atRest: drop <= up && hipsUp,
                        displaced: !here || moved(f, cal))]
    }
}

// MARK: - Sit-up

/// Filmed from the side. Progress = torso angle above the floor ÷ 90
/// (0 lying flat … 1 sitting bolt upright).
struct SitupSpec: RepSpec {
    let maxRate = 8.0
    let confirmFrames = 2
    let minPhase: TimeInterval = 0.25
    private let up: Double
    private let down: Double
    private let minScore = 0.15

    init(difficulty: Difficulty) {
        up = [38.0, 46.0, 56.0][difficulty.level] / 90
        // Back down: shoulders near the floor again (lying flat reads
        // 5–15°). The Beginner pair used to be 38° / 34° — a 4° band that
        // the model's jitter crosses on its own.
        down = [26.0, 27.0, 28.0][difficulty.level] / 90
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
           Vec.distance(ls, rs) > 0.85 * t.length {
            return .adjust(.sideOn)
        }
        // Any distance: only a torso a few pixels long is refused.
        guard t.length >= 0.04 else { return .adjust(.comeCloser) }
        // Lying back, knees up — not standing and bowing (knees far below
        // the hips) and not already sitting.
        guard t.angle <= 32, knee.y >= t.hip.y - 0.25 * t.length else {
            return .adjust(.getInStart)
        }
        return .ready(Calibration(scale: t.length, floorY: t.hip.y, height: t.length,
                                  anchor: t.hip, width: t.length, torso: t.length, frontal: false))
    }

    func read(_ f: PoseFrame, _ cal: Calibration) -> [Reading]? {
        guard let t = torso(f) else { return nil }
        // Side-on, the two shoulders sit on top of each other. Far apart,
        // one of them is not a shoulder (or the user has turned to face
        // the phone): their midpoint says nothing about the torso.
        if let ls = f.pt(.leftShoulder, minScore: minScore), let rs = f.pt(.rightShoulder, minScore: minScore),
           Vec.distance(ls, rs) > 0.85 * cal.scale {
            return nil
        }
        // The hips are the hinge: they stay on the floor where they started.
        let planted = Vec.distance(t.hip, cal.anchor) <= 0.9 * cal.scale
        let p = t.angle / 90
        return [Reading(progress: p, atPeak: planted && p >= up, atRest: planted && p <= down,
                        displaced: !planted)]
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
    private let minScore = 0.15

    init(difficulty: Difficulty) {
        minLine = [136.0, 143.0, 151.0][difficulty.level]
    }

    func read(_ f: PoseFrame) -> HoldReading? {
        guard let sh = f.midOrEither(.leftShoulder, .rightShoulder, minScore: minScore),
              let hip = f.midOrEither(.leftHip, .rightHip, minScore: minScore) else { return nil }
        // The heels, or — when the feet are too far / too dim for the model
        // or just past the edge of the picture — the knees: shoulders, hips
        // and knees in one line is the same plank.
        let ankle: Vec
        if let a = f.midOrEither(.leftAnkle, .rightAnkle, minScore: minScore, margin: 0.08) {
            ankle = a
        } else if let k = f.midOrEither(.leftKnee, .rightKnee, minScore: minScore, margin: 0.08) {
            ankle = k
        } else {
            return HoldReading(inPose: false, deviation: nil, cue: .showFeet)
        }
        let body = ankle - sh
        let length = body.length
        // Any distance: everything below is relative to the body's own
        // length, so only a body a few pixels long is refused.
        guard length >= 0.07 else {
            // Head-on to the phone the body is foreshortened to a blob.
            if let ls = f.pt(.leftShoulder), let rs = f.pt(.rightShoulder),
               Vec.distance(ls, rs) > 0.5 * max(length, 0.05) {
                return HoldReading(inPose: false, deviation: nil, cue: .sideOn)
            }
            return HoldReading(inPose: false, deviation: nil, cue: .showWholeBody)
        }
        // Roughly level with the floor.
        let slope = atan2(abs(body.y), abs(body.x)) * 180 / .pi
        guard slope <= 40 else { return HoldReading(inPose: false, deviation: nil, cue: .getInStart) }

        // Propped up on the arms, not lying on the floor: the shoulders
        // sit clearly above the supporting elbow / hand and above the heels.
        let armLow = [Joint.leftElbow, .rightElbow, .leftWrist, .rightWrist]
            .compactMap { f.pt($0, minScore: minScore)?.y }.min()
        //
        // "Clearly" is measured against the torso as well as the whole
        // body: with the feet out of the picture the body's length comes
        // out short (it ends at the knees, or at the edge), and a bar that
        // shrank with it let someone lying flat flicker into "propped".
        // A torso is 0.37 of shoulder-to-heel, so the two bars agree
        // whenever the whole body is in view.
        let propped = max(0.07 * length, 0.185 * Vec.distance(sh, hip))
        guard let armLow, sh.y - armLow >= propped, sh.y - ankle.y >= 0.03 * length else {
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
        case .flight:      return FlightTracker(difficulty: difficulty)
        case .dance:       return DanceTracker(difficulty: difficulty)
        // The hunt is judged from a photo (`ItemRecognizer`), never from a
        // pose; its screen doesn't use a tracker at all.
        case .hunt:        return DanceTracker(difficulty: difficulty)
        }
    }
}
