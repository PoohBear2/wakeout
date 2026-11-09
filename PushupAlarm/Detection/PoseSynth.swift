#if DEBUG
import Foundation

/// A synthetic person doing exercises in front of a synthetic phone.
///
/// A small 3-D stick figure is posed, moved between key poses, and projected
/// through a pinhole camera into the same normalized keypoints the pose
/// model produces — with the model's failure modes layered on (jitter,
/// low-confidence dropouts, one-frame hallucinations, cut-off joints).
///
/// Two users:
///   • `Tests/DetectionTests` drive every tracker through thousands of
///     randomized sessions (honest reps, shallow reps, cheats, walk-aways)
///     and assert the counts.
///   • The DEBUG pose simulator (`-simulatePose`) feeds the challenge screen
///     in the iOS Simulator, which has no camera, so the whole alarm →
///     challenge → celebration → coach flow can be exercised end to end.
///
/// World axes: x to the camera's right, y up, z away from the camera.
/// Compiled into DEBUG builds only.
struct V3 {
    var x, y, z: Double
    static func + (a: V3, b: V3) -> V3 { V3(x: a.x + b.x, y: a.y + b.y, z: a.z + b.z) }
    static func - (a: V3, b: V3) -> V3 { V3(x: a.x - b.x, y: a.y - b.y, z: a.z - b.z) }
    static func * (a: V3, k: Double) -> V3 { V3(x: a.x * k, y: a.y * k, z: a.z * k) }
    var length: Double { (x * x + y * y + z * z).squareRoot() }
    func dot(_ b: V3) -> Double { x * b.x + y * b.y + z * b.z }
    var unit: V3 { let l = length; return l > 1e-9 ? self * (1 / l) : V3(x: 0, y: 1, z: 0) }
    static func lerp(_ a: V3, _ b: V3, _ p: Double) -> V3 { a + (b - a) * p }
}

/// 17 joints in `Joint` order, metres.
typealias SynthBody = [V3]

struct SplitMix64: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed &+ 0x9E3779B97F4A7C15 }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    mutating func uniform(_ lo: Double = 0, _ hi: Double = 1) -> Double {
        lo + (hi - lo) * Double(next() >> 11) / Double(1 << 53)
    }
    mutating func gauss() -> Double {
        let u = max(uniform(), 1e-12), v = uniform()
        return (-2 * log(u)).squareRoot() * cos(2 * .pi * v)
    }
}

// MARK: - The figure

/// Body proportions and pose builders. `h` is the person's height.
struct SynthPerson {
    var h = 1.72
    /// Where the feet are on the floor (x across, z away from the camera).
    var gx = 0.0
    var gz = 2.6

    var sw: Double { 0.115 * h }       // half shoulder width
    var hw: Double { 0.055 * h }       // half hip width
    var ankleY: Double { 0.045 * h }
    var kneeY: Double { 0.285 * h }
    var hipY: Double { 0.53 * h }
    var shoulderY: Double { 0.82 * h }
    var upperArm: Double { 0.17 * h }
    var forearm: Double { 0.145 * h }
    var thigh: Double { hipY - kneeY }
    var shin: Double { kneeY - ankleY }
    var torso: Double { shoulderY - hipY }

    private func blank() -> SynthBody { Array(repeating: V3(x: 0, y: 0, z: 0), count: Joint.allCases.count) }

    private func set(_ b: inout SynthBody, _ j: Joint, _ v: V3) { b[j.rawValue] = v }

    /// Head joints placed above a shoulder midpoint along `up`.
    private func head(_ b: inout SynthBody, shoulderMid: V3, up: V3, side: V3) {
        let nose = shoulderMid + up * (0.11 * h)
        set(&b, .nose, nose)
        set(&b, .leftEye, nose + up * (0.015 * h) + side * (0.02 * h))
        set(&b, .rightEye, nose + up * (0.015 * h) - side * (0.02 * h))
        set(&b, .leftEar, nose + up * (0.005 * h) + side * (0.04 * h))
        set(&b, .rightEar, nose + up * (0.005 * h) - side * (0.04 * h))
    }

    /// Two-link limb: the middle joint between `a` and `c`, bulging toward `bend`.
    private func elbowed(_ a: V3, _ c: V3, _ l1: Double, _ l2: Double, bend: V3) -> V3 {
        let d = c - a
        let dist = min(d.length, l1 + l2 - 1e-6)
        let along = (l1 * l1 - l2 * l2 + dist * dist) / (2 * max(dist, 1e-6))
        let out = max(0, l1 * l1 - along * along).squareRoot()
        let axis = d.unit
        // Remove the component of `bend` along the limb axis.
        let perp = (bend - axis * bend.dot(axis)).unit
        return a + axis * along + perp * out
    }

    /// Standing, facing the camera. The person's LEFT is at +x (as the
    /// un-mirrored front camera sees it).
    /// - Parameters:
    ///   - hipDrop: metres the hips are lowered (squat / lunge).
    ///   - hipBack: metres the hips move away from the camera.
    ///   - lean: forward torso lean, radians.
    ///   - stance: half the distance between the feet.
    ///   - armAngle: arm abduction from hanging (0) to overhead (π).
    ///   - kneeIn: fraction the knees collapse toward the midline (0…1).
    func standing(hipDrop: Double = 0, hipBack: Double = 0, lean: Double = 0,
                  stance: Double? = nil, armAngle: Double = 0.12,
                  leftLift: Double = 0, rightLift: Double = 0,
                  kneeIn: Double = 0, lungeSplit: Double = 0, rise: Double = 0) -> SynthBody {
        var b = blank()
        let st = stance ?? hw * 1.6
        let hip = V3(x: gx, y: hipY - hipDrop + rise, z: gz + hipBack)
        let lHip = hip + V3(x: hw, y: 0, z: 0), rHip = hip - V3(x: hw, y: 0, z: 0)
        set(&b, .leftHip, lHip); set(&b, .rightHip, rHip)

        // Legs. A lunge puts the left foot toward the camera and the right
        // foot back; otherwise the feet are side by side.
        var lAnkle = V3(x: gx + st, y: ankleY + rise, z: gz - lungeSplit)
        var rAnkle = V3(x: gx - st, y: ankleY + rise, z: gz + lungeSplit)
        let toCamera = V3(x: 0, y: 0, z: -1)
        var lKnee: V3, rKnee: V3
        if leftLift > 0 {
            let a = leftLift * .pi / 2
            lKnee = lHip + V3(x: 0, y: -cos(a), z: -sin(a)) * thigh
            lAnkle = lKnee + V3(x: 0, y: -1, z: 0.15).unit * shin
        } else {
            lKnee = elbowed(lHip, lAnkle, thigh, shin, bend: toCamera)
        }
        if rightLift > 0 {
            let a = rightLift * .pi / 2
            rKnee = rHip + V3(x: 0, y: -cos(a), z: -sin(a)) * thigh
            rAnkle = rKnee + V3(x: 0, y: -1, z: 0.15).unit * shin
        } else if lungeSplit > 0 {
            // The back knee bends DOWN toward the floor.
            rKnee = elbowed(rHip, rAnkle, thigh, shin, bend: V3(x: 0, y: -1, z: -0.3))
        } else {
            rKnee = elbowed(rHip, rAnkle, thigh, shin, bend: toCamera)
        }
        // A good squat pushes the knees out over the toes; `kneeIn`
        // collapses them toward the midline instead.
        if hipDrop > 0, lungeSplit == 0, leftLift == 0, rightLift == 0 {
            let out = min(1, hipDrop / thigh)
            lKnee.x += (lAnkle.x * 1.05 - lKnee.x) * out
            rKnee.x += (rAnkle.x * 1.05 - rKnee.x) * out
            if gx != 0 {
                lKnee.x = lKnee.x - gx * 0.05 * out
                rKnee.x = rKnee.x - gx * 0.05 * out
            }
        }
        if kneeIn > 0 {
            lKnee.x = gx + (lKnee.x - gx) * (1 - kneeIn)
            rKnee.x = gx + (rKnee.x - gx) * (1 - kneeIn)
        }
        set(&b, .leftKnee, lKnee); set(&b, .rightKnee, rKnee)
        set(&b, .leftAnkle, lAnkle); set(&b, .rightAnkle, rAnkle)

        // Torso (leaning toward the camera) and arms.
        let up = V3(x: 0, y: cos(lean), z: -sin(lean))
        let shMid = hip + up * torso
        let lSh = shMid + V3(x: sw, y: 0, z: 0), rSh = shMid - V3(x: sw, y: 0, z: 0)
        set(&b, .leftShoulder, lSh); set(&b, .rightShoulder, rSh)
        let armDir = { (sign: Double) in V3(x: sign * sin(armAngle), y: -cos(armAngle), z: -0.05).unit }
        set(&b, .leftElbow, lSh + armDir(1) * upperArm)
        set(&b, .rightElbow, rSh + armDir(-1) * upperArm)
        set(&b, .leftWrist, lSh + armDir(1) * (upperArm + forearm))
        set(&b, .rightWrist, rSh + armDir(-1) * (upperArm + forearm))
        head(&b, shoulderMid: shMid, up: up, side: V3(x: 1, y: 0, z: 0))
        return b
    }

    /// Pushup, head toward the camera. `depth` 0 = arms straight, 1 = chest
    /// at the floor. `air` lifts the hands off the floor (the cheat).
    func pushup(depth: Double, handsAir: Double = 0) -> SynthBody {
        var b = blank()
        let armLen = upperArm + forearm
        let topY = 0.03 + armLen * 0.97
        let shY = topY - depth * (topY - 0.14) + handsAir
        let shZ = gz
        let lSh = V3(x: gx + sw, y: shY, z: shZ), rSh = V3(x: gx - sw, y: shY, z: shZ)
        let lW = V3(x: gx + sw * 1.25, y: 0.03 + handsAir, z: shZ - 0.02)
        let rW = V3(x: gx - sw * 1.25, y: 0.03 + handsAir, z: shZ - 0.02)
        set(&b, .leftShoulder, lSh); set(&b, .rightShoulder, rSh)
        set(&b, .leftWrist, lW); set(&b, .rightWrist, rW)
        // Elbows flare out and back as the chest drops.
        set(&b, .leftElbow, elbowed(lSh, lW, upperArm, forearm, bend: V3(x: 1, y: 0, z: 0.6)))
        set(&b, .rightElbow, elbowed(rSh, rW, upperArm, forearm, bend: V3(x: -1, y: 0, z: 0.6)))
        // Body trails away from the camera, toes on the floor.
        let shMid = V3(x: gx, y: shY, z: shZ)
        let toes = V3(x: gx, y: 0.06, z: shZ + (shoulderY - ankleY))
        let hip = V3.lerp(shMid, toes, torso / (shoulderY - ankleY))
        let knee = V3.lerp(shMid, toes, (shoulderY - kneeY) / (shoulderY - ankleY))
        set(&b, .leftHip, hip + V3(x: hw, y: 0, z: 0)); set(&b, .rightHip, hip - V3(x: hw, y: 0, z: 0))
        set(&b, .leftKnee, knee + V3(x: hw, y: 0, z: 0)); set(&b, .rightKnee, knee - V3(x: hw, y: 0, z: 0))
        set(&b, .leftAnkle, toes + V3(x: hw, y: 0, z: 0)); set(&b, .rightAnkle, toes - V3(x: hw, y: 0, z: 0))
        head(&b, shoulderMid: shMid, up: V3(x: 0, y: 0.5, z: -0.86), side: V3(x: 1, y: 0, z: 0))
        return b
    }

    /// Side-on to the camera, body along x. `dir` = +1 head to the right.
    /// - Parameters:
    ///   - propped: 1 = forearm plank height, 0 = lying flat on the floor.
    ///   - sag: hip offset from the shoulder–heel line in body lengths
    ///     (negative = sagging, positive = piked).
    func plank(dir: Double = 1, propped: Double = 1, sag: Double = 0, high: Bool = false) -> SynthBody {
        var b = blank()
        let bodyLen = shoulderY - ankleY
        let support = high ? (upperArm + forearm) * 0.97 : upperArm
        let shY = 0.09 + propped * (support - 0.04)
        let ankle = V3(x: gx - dir * bodyLen / 2, y: 0.07, z: gz)
        let sh = V3(x: gx + dir * (bodyLen / 2) * 0.98, y: shY, z: gz)
        let onLine = V3.lerp(sh, ankle, torso / bodyLen)
        let hip = onLine + V3(x: 0, y: sag * bodyLen, z: 0)
        let knee = V3.lerp(hip, ankle, 0.5)
        let depth = V3(x: 0, y: 0, z: 1)
        for (l, r, p, half) in [(Joint.leftShoulder, Joint.rightShoulder, sh, sw),
                                (.leftHip, .rightHip, hip, hw), (.leftKnee, .rightKnee, knee, hw),
                                (.leftAnkle, .rightAnkle, ankle, hw)] {
            set(&b, l, p - depth * half); set(&b, r, p + depth * half)
        }
        // Arms: straight down to the floor when propped; alongside the
        // body when lying flat.
        let elbow: V3, wrist: V3
        if propped > 0.5 {
            if high {
                wrist = V3(x: sh.x, y: 0.03, z: gz)
                elbow = V3.lerp(sh, wrist, upperArm / (upperArm + forearm))
            } else {
                elbow = V3(x: sh.x, y: 0.04, z: gz)
                wrist = elbow + V3(x: dir * forearm, y: 0, z: 0)
            }
        } else {
            elbow = sh + V3(x: -dir * upperArm * 0.9, y: -0.02, z: 0)
            wrist = elbow + V3(x: -dir * forearm * 0.9, y: -0.02, z: 0)
        }
        set(&b, .leftElbow, elbow - depth * sw); set(&b, .rightElbow, elbow + depth * sw)
        set(&b, .leftWrist, wrist - depth * sw); set(&b, .rightWrist, wrist + depth * sw)
        head(&b, shoulderMid: sh, up: V3(x: dir, y: 0.1, z: 0).unit, side: depth * -1)
        return b
    }

    /// Sit-up, side-on, knees bent. `angle` = torso above the floor, degrees.
    func situp(angle: Double, dir: Double = 1) -> SynthBody {
        var b = blank()
        let a = angle * .pi / 180
        let hip = V3(x: gx, y: 0.10, z: gz)
        let sh = hip + V3(x: dir * cos(a), y: sin(a), z: 0) * torso + V3(x: 0, y: 0.02, z: 0)
        let knee = hip + V3(x: -dir * cos(0.95), y: sin(0.95), z: 0) * thigh
        let ankle = V3(x: knee.x - dir * (shin * shin - (knee.y - 0.06) * (knee.y - 0.06)).squareRoot(),
                       y: 0.06, z: gz)
        let depth = V3(x: 0, y: 0, z: 1)
        for (l, r, p, half) in [(Joint.leftShoulder, Joint.rightShoulder, sh, sw),
                                (.leftHip, .rightHip, hip, hw), (.leftKnee, .rightKnee, knee, hw),
                                (.leftAnkle, .rightAnkle, ankle, hw)] {
            set(&b, l, p - depth * half); set(&b, r, p + depth * half)
        }
        let along = V3(x: dir * cos(a), y: sin(a), z: 0)
        let elbow = sh + V3(x: -dir * sin(a), y: cos(a), z: 0) * (upperArm * 0.7)
        let wrist = sh + along * (0.06 * h)
        set(&b, .leftElbow, elbow - depth * sw); set(&b, .rightElbow, elbow + depth * sw)
        set(&b, .leftWrist, wrist - depth * sw); set(&b, .rightWrist, wrist + depth * sw)
        head(&b, shoulderMid: sh, up: along, side: depth * -1)
        return b
    }

    /// The floor position of a burpee, as seen from a phone the user was
    /// standing in front of. `toward` = 1 head toward the camera, 0 side-on.
    func burpeeFloor(toward: Double = 1, chestDown: Double = 0) -> SynthBody {
        var p = self
        if toward > 0.5 {
            // Hands go down a step in front of the feet and the feet kick
            // back, so the shoulders end up only a little nearer the phone.
            p.gz = gz - 0.35 * toward
            return p.pushup(depth: chestDown)
        }
        return plank(dir: 1, propped: 1, high: true)
    }
}

// MARK: - Camera & model noise

struct SynthCamera {
    /// Lens height above the floor and its distance are baked into the
    /// person's `gz`; the camera sits at the origin at this height.
    var height = 0.12
    /// Upward tilt, radians.
    var pitch = 0.30
    /// Vertical field of view, radians.
    var vfov = 1.25
    var width = 1080.0
    var pixelHeight = 1920.0

    static func portrait(height: Double = 0.12, pitch: Double = 0.30) -> SynthCamera {
        SynthCamera(height: height, pitch: pitch, vfov: 1.25, width: 1080, pixelHeight: 1920)
    }

    static func landscape(height: Double = 0.08, pitch: Double = 0.12) -> SynthCamera {
        SynthCamera(height: height, pitch: pitch, vfov: 0.86, width: 1920, pixelHeight: 1080)
    }

    /// Aim the camera so that a point at `y` metres up and `z` metres away
    /// lands in the middle of the picture.
    mutating func aim(atHeight y: Double, distance z: Double) {
        pitch = atan2(y - height, z)
    }

    func project(_ p: V3) -> (x: Double, y: Double, inFront: Bool) {
        let ry = p.y - height
        let zc = ry * sin(pitch) + p.z * cos(pitch)
        let yc = ry * cos(pitch) - p.z * sin(pitch)
        guard zc > 0.05 else { return (0, 0, false) }
        let t = 2 * tan(vfov / 2)
        let aspect = width / pixelHeight
        return (0.5 + (p.x / zc) / (t * aspect), 0.5 + (yc / zc) / t, true)
    }
}

/// The pose model's imperfections.
struct SynthNoise {
    /// Per-joint position jitter, normalized (σ).
    var jitter = 0.006
    /// Chance per joint per frame of a low-confidence dropout.
    var dropout = 0.02
    /// Chance per joint per frame of a one-frame hallucination (the joint
    /// teleports with a confident score).
    var outlier = 0.004
    /// Joints that are always hidden (occlusion scenarios).
    var hidden: Set<Joint> = []

    static let clean = SynthNoise(jitter: 0, dropout: 0, outlier: 0)
    static let typical = SynthNoise()
    static let rough = SynthNoise(jitter: 0.012, dropout: 0.06, outlier: 0.012)
}

// MARK: - Clips

/// A timeline of key poses; in between, joints ease smoothly from one pose
/// to the next.
struct SynthClip {
    private(set) var keys: [(t: Double, body: SynthBody)] = []
    var duration: Double { keys.last?.t ?? 0 }

    mutating func hold(_ body: SynthBody, _ seconds: Double) {
        if keys.isEmpty { keys.append((0, body)) }
        else if seconds > 0 { keys.append((duration, body)) }
        keys.append((duration + seconds, body))
    }

    mutating func move(to body: SynthBody, _ seconds: Double) {
        if keys.isEmpty { keys.append((0, body)); return }
        keys.append((duration + max(seconds, 0.01), body))
    }

    func body(at t: Double) -> SynthBody {
        guard let first = keys.first else { return [] }
        if t <= first.t { return first.body }
        for i in 1..<keys.count where t <= keys[i].t {
            let a = keys[i - 1], b = keys[i]
            let span = max(b.t - a.t, 1e-6)
            let p = (t - a.t) / span
            let eased = 0.5 - 0.5 * cos(.pi * p)
            return zip(a.body, b.body).map { V3.lerp($0, $1, eased) }
        }
        return keys[keys.count - 1].body
    }

    /// Render the clip into pose frames.
    func frames(camera: SynthCamera, noise: SynthNoise = .typical, fps: Double = 24,
                seed: UInt64 = 1, startTime: Double = 100) -> [PoseFrame] {
        var rng = SplitMix64(seed: seed)
        var out: [PoseFrame] = []
        let n = Int((duration * fps).rounded(.down))
        for i in 0...max(n, 0) {
            let t = Double(i) / fps
            out.append(SynthClip.frame(body(at: t), camera: camera, noise: noise,
                                       time: startTime + t, rng: &rng))
        }
        return out
    }

    static func frame(_ body: SynthBody, camera: SynthCamera, noise: SynthNoise,
                      time: Double, rng: inout SplitMix64) -> PoseFrame {
        var points: [Keypoint] = []
        // The model works on a crop around the person, so its error scales
        // with how big the person is in the picture, not with the frame.
        let projected = Joint.allCases.map { camera.project(body[$0.rawValue]) }
        let ys = projected.filter(\.inFront).map(\.y), xs = projected.filter(\.inFront).map(\.x)
        let aspect = camera.width / camera.pixelHeight
        let extent = max((ys.max() ?? 1) - (ys.min() ?? 0), ((xs.max() ?? 1) - (xs.min() ?? 0)) * aspect)
        let scale = min(1.6, max(0.35, extent / 0.45))
        for joint in Joint.allCases {
            let pr = projected[joint.rawValue]
            var x = pr.x + rng.gauss() * noise.jitter * scale / aspect
            var y = pr.y + rng.gauss() * noise.jitter * scale
            var score = 0.55 + rng.uniform(0, 0.35)
            let inside = pr.inFront && (0.0...1.0).contains(pr.x) && (0.0...1.0).contains(pr.y)
            if !inside {
                // The model extrapolates cut-off joints, unsure of itself.
                score = pr.inFront ? rng.uniform(0.05, 0.22) : 0.02
            }
            if noise.hidden.contains(joint) { score = rng.uniform(0.02, 0.15) }
            if rng.uniform() < noise.dropout { score = rng.uniform(0.03, 0.2) }
            if rng.uniform() < noise.outlier {
                x = rng.uniform(0.05, 0.95); y = rng.uniform(0.05, 0.95)
                score = rng.uniform(0.3, 0.6)
            }
            points.append(Keypoint(x: x, y: y, score: score))
        }
        return PoseFrame(points: points, time: time, width: camera.width, height: camera.pixelHeight)
    }
}

// MARK: - Ready-made sessions

/// How one synthetic rep is performed.
struct SynthRep {
    /// 1 = a full, honest rep. What that means is per exercise: squat /
    /// lunge hip drop toward parallel, jack reach and spread, knee lift to
    /// hip height, sit-up to ~80°, pushup chest toward the floor.
    var depth = 1.0
    var down = 0.7
    var up = 0.7
    var pauseFar = 0.15
    var pauseNear = 0.25
}

enum PoseSynth {
    /// The camera a user would set up for this exercise.
    static func camera(for exercise: Exercise, person: SynthPerson) -> SynthCamera {
        switch exercise.placement {
        case .portrait:
            var c = SynthCamera.portrait()
            c.aim(atHeight: person.h * 0.52, distance: person.gz)
            return c
        case .landscape:
            var c = SynthCamera.landscape()
            c.aim(atHeight: exercise == .pushup ? 0.30 : 0.34, distance: person.gz)
            return c
        }
    }

    /// Where a user would be for this exercise.
    static func person(for exercise: Exercise, height: Double = 1.72) -> SynthPerson {
        var p = SynthPerson(h: height)
        switch exercise {
        case .pushup:          p.gz = 0.95
        case .plank, .situp:   p.gz = 2.3
        default:               p.gz = 2.7
        }
        return p
    }

    /// The pose at the start (rest) of the exercise.
    static func rest(_ exercise: Exercise, _ p: SynthPerson) -> SynthBody {
        switch exercise {
        case .pushup: return p.pushup(depth: 0)
        case .situp:  return p.situp(angle: 8)
        case .plank:  return p.plank(propped: 0)
        default:      return p.standing()
        }
    }

    /// The pose at the far end of a rep performed to `depth`.
    static func peak(_ exercise: Exercise, _ p: SynthPerson, depth: Double, index: Int = 0,
                     kneeIn: Double = 0) -> SynthBody {
        switch exercise {
        case .pushup:
            return p.pushup(depth: depth)
        case .squat:
            return p.standing(hipDrop: depth * p.thigh, hipBack: depth * 0.22, lean: depth * 0.6,
                              stance: p.hw * 2.4, armAngle: 0.3, kneeIn: kneeIn)
        case .lunge:
            return p.standing(hipDrop: depth * p.thigh * 0.9, lean: depth * 0.1,
                              lungeSplit: 0.15 + 0.22 * min(1, depth * 1.5))
        case .jumpingJack:
            return p.standing(stance: p.hw * 1.6 + depth * 0.36, armAngle: 0.12 + depth * 2.9, rise: 0.02)
        case .highKnees:
            return index % 2 == 0 ? p.standing(leftLift: depth) : p.standing(rightLift: depth)
        case .burpee:
            // depth ≤ 1: a plank with straight arms. Above 1: chest lowered.
            return p.burpeeFloor(toward: 1, chestDown: min(1, max(0, depth - 1)))
        case .situp:
            return p.situp(angle: 8 + depth * 74)
        case .plank:
            return p.plank(propped: 1)
        }
    }

    /// A session: settle in the start pose, then the given reps.
    static func session(_ exercise: Exercise, person: SynthPerson? = nil, reps: [SynthRep],
                        settle: Double = 1.6, kneeIn: Double = 0) -> SynthClip {
        let p = person ?? self.person(for: exercise)
        var clip = SynthClip()
        let start = rest(exercise, p)
        clip.hold(start, settle)
        for (i, rep) in reps.enumerated() {
            clip.move(to: peak(exercise, p, depth: rep.depth, index: i, kneeIn: kneeIn), rep.down)
            if rep.pauseFar > 0 { clip.hold(peak(exercise, p, depth: rep.depth, index: i, kneeIn: kneeIn), rep.pauseFar) }
            clip.move(to: start, rep.up)
            if rep.pauseNear > 0 { clip.hold(start, rep.pauseNear) }
        }
        clip.hold(start, 0.6)
        return clip
    }

    /// A plank done in stretches with rests on the floor in between.
    static func plankSession(person: SynthPerson? = nil, holds: [Double], rest: Double = 2.0,
                             sag: Double = 0, high: Bool = false) -> SynthClip {
        let p = person ?? self.person(for: .plank)
        var clip = SynthClip()
        let floor = p.plank(propped: 0)
        let up = p.plank(propped: 1, sag: sag, high: high)
        clip.hold(floor, 1.0)
        for h in holds {
            clip.move(to: up, 0.6)
            clip.hold(up, h)
            clip.move(to: floor, 0.5)
            clip.hold(floor, rest)
        }
        return clip
    }
}
#endif
