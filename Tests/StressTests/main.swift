import Foundation

// Stress tests: what a REAL person does in front of the phone that is not
// a clean rep. Field report: "squats count phantom reps and the coach says
// random things". The detection suite only ever showed each tracker a
// person standing dead still or doing textbook reps; this one shows it
// everything in between, and demands that none of it counts — while honest
// reps under the same conditions still do.
//
//   Tests/StressTests/run.sh [verbose]

// MARK: - Harness

var failures: [String] = []
var checks = 0
let verbose = CommandLine.arguments.contains("verbose")

func check(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
    checks += 1
    if !ok {
        failures.append("\(name)  \(detail())")
        print("  ✗ \(name)  \(detail())")
    } else if verbose {
        print("  ✓ \(name)  \(detail())")
    }
}

func section(_ title: String) { print("\n== \(title)") }

struct Outcome {
    var count: Int
    var held: Double
    var events: [TrackerEvent]
    var tracker: ExerciseTracking
    var report: FormReport?
}

func run(_ exercise: Exercise, _ difficulty: Difficulty = .standard, frames: [PoseFrame]) -> Outcome {
    let tracker = ExerciseTrackerFactory.make(exercise, difficulty: difficulty)
    var events: [TrackerEvent] = []
    for f in frames {
        events += tracker.ingest(f, phoneSteady: true, voidRep: false)
    }
    let report = FormCoach.analyze(exercise: exercise, reps: tracker.repForms, hold: tracker.holdForm)
    return Outcome(count: tracker.state.count, held: tracker.state.heldSeconds,
                   events: events, tracker: tracker, report: report)
}

var rng = SplitMix64(seed: 20261121)
let repExercises: [Exercise] = [.pushup, .squat, .lunge, .jumpingJack, .highKnees, .burpee, .situp]
let standing: [Exercise] = [.squat, .lunge, .jumpingJack, .highKnees, .burpee]

/// The synthetic depth that just satisfies each tier (from the detection
/// suite's sweep).
func tierDepth(_ e: Exercise, _ d: Difficulty) -> Double {
    switch e {
    case .pushup:      return [0.40, 0.50, 0.60][d.level]
    case .squat:       return [0.31, 0.44, 0.58][d.level]
    case .lunge:       return [0.36, 0.46, 0.58][d.level]
    case .jumpingJack: return [0.58, 0.65, 0.70][d.level]
    case .highKnees:   return [0.50, 0.58, 0.70][d.level]
    case .burpee:      return 1.0
    case .situp:       return [0.48, 0.58, 0.76][d.level]
    case .plank:       return 1.0
    case .flight, .dance, .hunt: return 1.0   // see Tests/PlayTests
    }
}

/// A randomized user: height, distance, where the phone sits.
func randomSetup(_ e: Exercise) -> (SynthPerson, SynthCamera) {
    var p = PoseSynth.person(for: e, height: rng.uniform(1.52, 1.95))
    p.gz *= rng.uniform(0.88, 1.25)
    p.gx = rng.uniform(-0.15, 0.15)
    var cam = PoseSynth.camera(for: e, person: p)
    if e.placement == .portrait, rng.uniform() < 0.4 {
        cam.height = rng.uniform(0.5, 1.0)
        cam.aim(atHeight: p.h * 0.52, distance: p.gz)
    }
    return (p, cam)
}

func honestRep(_ e: Exercise, depth: Double) -> SynthRep {
    switch e {
    case .jumpingJack:
        let half = rng.uniform(0.22, 0.45)
        return SynthRep(depth: depth, down: half, up: half, pauseFar: 0.04, pauseNear: rng.uniform(0.04, 0.15))
    case .highKnees:
        let half = rng.uniform(0.16, 0.32)
        return SynthRep(depth: depth, down: half, up: half, pauseFar: 0.03, pauseNear: 0.03)
    case .burpee:
        return SynthRep(depth: depth, down: rng.uniform(0.7, 1.2), up: rng.uniform(0.7, 1.2),
                        pauseFar: rng.uniform(0.2, 0.6), pauseNear: rng.uniform(0.3, 0.7))
    default:
        return SynthRep(depth: depth, down: rng.uniform(0.5, 1.3), up: rng.uniform(0.5, 1.1),
                        pauseFar: rng.uniform(0.05, 0.4), pauseNear: rng.uniform(0.15, 0.6))
    }
}

/// A comfortable honest depth for the tier.
func honestDepth(_ e: Exercise, _ d: Difficulty) -> Double {
    if e == .burpee { return d == .advanced ? 1.7 : 1.0 }
    return min(1.15, tierDepth(e, d) + 0.3)
}

// MARK: - Pose helpers

/// A pose part-way into the move, in the exercise's own depth units. For
/// burpees (whose far end is a plank) this is a crouch of the given depth
/// instead: the shoulders coming down WITHOUT going to the floor.
func partial(_ e: Exercise, _ p: SynthPerson, depth: Double) -> SynthBody {
    switch e {
    case .burpee:
        return p.standing(hipDrop: depth * p.thigh * 0.9, hipBack: 0.2 * depth, lean: depth * 1.0)
    default:
        return PoseSynth.peak(e, p, depth: depth)
    }
}

/// The body turned about the vertical axis through its feet (0 = facing
/// the phone, π/2 = side-on).
func turned(_ body: SynthBody, by angle: Double, about p: SynthPerson) -> SynthBody {
    let c = cos(angle), s = sin(angle)
    return body.map { v in
        let dx = v.x - p.gx, dz = v.z - p.gz
        return V3(x: p.gx + dx * c - dz * s, y: v.y, z: p.gz + dx * s + dz * c)
    }
}

/// A random standing fidget: weight shift, a little lean, arms moving,
/// feet shuffled, a tiny knee bend. Nothing a person would call a rep.
func fidget(_ p: SynthPerson) -> SynthBody {
    var q = p
    q.gx += rng.uniform(-0.08, 0.08)
    return q.standing(hipDrop: rng.uniform(0, 0.05), hipBack: rng.uniform(-0.04, 0.04),
                      lean: rng.uniform(-0.08, 0.25), stance: p.hw * rng.uniform(1.0, 2.2),
                      armAngle: rng.uniform(0.05, 1.7))
}

/// Coherent whole-body wobble: every joint shares one slow offset, the way
/// the model's crop drifting (and a person swaying) moves the whole
/// skeleton together.
func swayed(_ frames: [PoseFrame], amplitude: Double, seed: UInt64) -> [PoseFrame] {
    var g = SplitMix64(seed: seed)
    let f1 = g.uniform(0.2, 0.6), f2 = g.uniform(0.8, 1.6), ph = g.uniform(0, 6.28)
    let t0 = frames.first?.time ?? 0
    return frames.map { f in
        let t = f.time - t0
        let dy = amplitude * (0.7 * sin(2 * .pi * f1 * t + ph) + 0.3 * sin(2 * .pi * f2 * t))
        let dx = amplitude * 0.5 * sin(2 * .pi * f1 * 0.7 * t)
        var out = f
        for i in out.points.indices where out.points[i].score > 0 {
            out.points[i].x += dx
            out.points[i].y += dy
        }
        return out
    }
}

/// Drop a random fraction of the frames (a phone that can't keep up).
func dropped(_ frames: [PoseFrame], fraction: Double, seed: UInt64) -> [PoseFrame] {
    var g = SplitMix64(seed: seed)
    return frames.filter { _ in g.uniform() >= fraction }
}

/// Move one pair of joints by a normalized offset during [from, to) — the
/// model placing them wrong for a while.
func biased(_ frames: [PoseFrame], joints: [Joint], dy: Double, windows: [(Double, Double)]) -> [PoseFrame] {
    let t0 = frames.first?.time ?? 0
    return frames.map { f in
        let t = f.time - t0
        guard windows.contains(where: { t >= $0.0 && t < $0.1 }) else { return f }
        var out = f
        for j in joints { out.points[j.rawValue].y += dy }
        return out
    }
}

func fmt(_ e: Exercise, _ d: Difficulty) -> String {
    "\(e.rawValue)/\(d.rawValue)".padding(toLength: 22, withPad: " ", startingAt: 0)
}

// MARK: - 1. Hovering at the tier's threshold

// The user sinks to about the depth the tier asks for and stays there,
// swaying. They never came back up, so nothing may count — however close
// to the line they hover and however noisy the tracking. (High knees count
// on the way UP, so the one drive that gets them there is legitimate.)
section("Hovering just around the threshold (no return to rest) counts nothing")
// Typical tracking: never. "Rough" is a torture setting — jitter four
// times what the model shows on a well-lit body, with dropouts and
// hallucinated joints — and hovering exactly ON the tier's line under it
// may leak a rep now and then: at most one per hundred seconds of hovering.
for e in repExercises {
    for d in Difficulty.allCases {
        var typical = 0, rough = 0
        var detail = ""
        for factor in [0.8, 0.95, 1.0, 1.05, 1.25] {
            for noise in [SynthNoise.typical, .rough] {
                for trial in 0..<4 {
                    let (p, cam) = randomSetup(e)
                    let depth = tierDepth(e, d) * factor
                    var clip = SynthClip()
                    clip.hold(PoseSynth.rest(e, p), 1.6)
                    clip.move(to: partial(e, p, depth: depth), 0.9)
                    // Sway about the hover depth for 20 s.
                    var t = 0.0
                    while t < 20 {
                        let step = rng.uniform(0.2, 0.5)
                        let wobble = depth + rng.uniform(-0.06, 0.06) * max(0.5, depth)
                        clip.move(to: partial(e, p, depth: max(0.02, wobble)), step)
                        t += step
                    }
                    let frames = clip.frames(camera: cam, noise: noise, seed: UInt64(trial * 31 + 7))
                    let o = run(e, d, frames: frames)
                    let allowed = e == .highKnees ? 1 : 0
                    let extra = max(0, o.count - allowed)
                    if extra > 0 {
                        if noise.jitter > 0.01 { rough += extra } else { typical += extra }
                        detail += String(format: " [%.2f %@: %d]", factor, noise.jitter > 0.01 ? "rough" : "typical", o.count)
                    }
                }
            }
        }
        check("hover \(fmt(e, d)): nothing counted (typical tracking)", typical == 0, detail)
        // High knees: the lift is measured from two thigh lengths, both
        // jittering, so a knee held exactly on the line for minutes under
        // four times the usual jitter can tick now and then.
        let bound = e == .highKnees ? 25 : 4
        check("hover \(fmt(e, d)): ≤ \(bound) leaked over 400 s of torture tracking", rough <= bound, "leaked \(rough)" + detail)
    }
}

// MARK: - 2. Relaxed stance

// After locking in standing tall, the user relaxes: knees a little bent,
// weight on one leg, arms moving, for half a minute. Nothing may count.
section("Relaxed, knees-soft stance held for 30 s counts nothing")
for e in standing {
    for d in Difficulty.allCases {
        var counted = 0
        var detail = ""
        for trial in 0..<8 {
            let replay = rng.state
            let (p, cam) = randomSetup(e)
            var clip = SynthClip()
            clip.hold(p.standing(), 1.6)
            // Sink into a soft stance a third of the way to the tier's line.
            let soft = tierDepth(e, d) * 0.35
            var t = 0.0
            while t < 30 {
                let step = rng.uniform(0.3, 0.9)
                let wobble = soft * rng.uniform(0.6, 1.4)
                var body = partial(e, p, depth: max(0.02, wobble))
                if e == .highKnees {
                    // Soft knees on BOTH legs, shifting weight.
                    body = p.standing(hipDrop: 0.02 + wobble * 0.08, armAngle: rng.uniform(0.1, 0.9))
                }
                clip.move(to: body, step)
                t += step
            }
            let noise: SynthNoise = trial % 2 == 0 ? .typical : .rough
            var frames = clip.frames(camera: cam, noise: noise, seed: UInt64(trial + 400))
            if trial % 3 == 0 { frames = swayed(frames, amplitude: 0.01, seed: UInt64(trial)) }
            let o = run(e, d, frames: frames)
            if o.count > 0 {
                counted += o.count
                detail += " trial \(trial): \(o.count) (replay rng.state = \(replay))"
            }
        }
        check("relaxed \(fmt(e, d)): nothing counted", counted == 0, detail)
    }
}

// MARK: - 3. Fidgeting

section("Fidgeting on the spot for 30 s (weight shifts, arms, lean, shuffles) counts nothing")
for e in standing {
    for d in Difficulty.allCases {
        var counted = 0, rough = 0, detail = ""
        for trial in 0..<10 {
            let (p, cam) = randomSetup(e)
            var clip = SynthClip()
            clip.hold(p.standing(), 1.6)
            var t = 0.0
            while t < 30 {
                let step = rng.uniform(0.35, 1.2)
                clip.move(to: fidget(p), step)
                t += step
            }
            var frames = clip.frames(camera: cam, noise: trial % 2 == 0 ? .typical : .rough,
                                     seed: UInt64(trial + 500))
            if trial % 2 == 1 { frames = swayed(frames, amplitude: 0.012, seed: UInt64(trial + 9)) }
            let o = run(e, d, frames: frames)
            if o.count > 0 {
                if trial % 2 == 0 { counted += o.count } else { rough += o.count }
                detail += " trial \(trial)\(trial % 2 == 0 ? "" : " (rough)"): \(o.count)"
            }
        }
        check("fidget \(fmt(e, d)): nothing counted (typical tracking)", counted == 0, detail)
        check("fidget \(fmt(e, d)): ≤ 1 leaked over 150 s of torture tracking", rough <= 1, detail)
    }
}

// MARK: - 4. Turning

section("Turning side-on and back (looking round the room) counts nothing")
for e in standing {
    for d in Difficulty.allCases {
        var counted = 0, detail = ""
        for trial in 0..<8 {
            let (p, cam) = randomSetup(e)
            var clip = SynthClip()
            clip.hold(p.standing(), 1.6)
            for _ in 0..<6 {
                let angle = rng.uniform(0.6, 1.6) * (rng.uniform() < 0.5 ? 1 : -1)
                clip.move(to: turned(p.standing(armAngle: rng.uniform(0.1, 0.6)), by: angle, about: p), rng.uniform(0.5, 1.0))
                clip.hold(turned(p.standing(), by: angle, about: p), rng.uniform(0.3, 1.5))
                clip.move(to: p.standing(), rng.uniform(0.5, 1.0))
                clip.hold(p.standing(), rng.uniform(0.3, 1.0))
            }
            let o = run(e, d, frames: clip.frames(camera: cam, noise: .typical, seed: UInt64(trial + 600)))
            if o.count > 0 { counted += o.count; detail += " trial \(trial): \(o.count)" }
        }
        check("turning \(fmt(e, d)): nothing counted", counted == 0, detail)
    }
}

// MARK: - 5. Slow reps and bottom bounces

section("One very slow rep is one rep (never two or three)")
for e in repExercises {
    for d in Difficulty.allCases {
        var bad = 0, detail = ""
        for trial in 0..<8 {
            let (p, cam) = randomSetup(e)
            let depth = honestDepth(e, d)
            let slow = SynthRep(depth: depth, down: rng.uniform(3, 6), up: rng.uniform(3, 6),
                                pauseFar: rng.uniform(0.5, 2), pauseNear: 0.5)
            let clip = PoseSynth.session(e, person: p, reps: [slow, slow])
            // (A six-second knee raise under torture noise is a knee held
            // on the line for seconds: see the hover test.)
            let noise: SynthNoise = trial % 2 == 0 || e == .highKnees ? .typical : .rough
            var frames = clip.frames(camera: cam, noise: noise, seed: UInt64(trial + 700))
            if trial % 4 == 3 { frames = swayed(frames, amplitude: 0.01, seed: UInt64(trial)) }
            let o = run(e, d, frames: frames)
            if o.count != 2 { bad += 1; detail += " trial \(trial): \(o.count)" }
        }
        check("slow \(fmt(e, d)): 2 slow reps = 2", bad == 0, detail)
    }
}

section("Bouncing at the bottom (part-way up and back down) is still one rep")
for e in [Exercise.squat, .lunge, .situp, .pushup, .burpee] {
    for d in Difficulty.allCases {
        var bad = 0, detail = ""
        for trial in 0..<8 {
            let (p, cam) = randomSetup(e)
            let depth = honestDepth(e, d)
            var clip = SynthClip()
            let rest = PoseSynth.rest(e, p)
            clip.hold(rest, 1.6)
            for _ in 0..<5 {
                let bottom = PoseSynth.peak(e, p, depth: depth)
                // Back up half way, then down again, then home. (Half way:
                // on Beginner the whole rep is only a hand's width deep,
                // and a bounce to within a few centimetres of standing IS
                // standing back up.)
                let bounce = e == .burpee ? partial(e, p, depth: 0.5) : partial(e, p, depth: depth * 0.5)
                clip.move(to: bottom, rng.uniform(0.6, 1.0))
                clip.hold(bottom, 0.1)
                clip.move(to: bounce, rng.uniform(0.3, 0.6))
                clip.hold(bounce, rng.uniform(0.1, 0.5))
                clip.move(to: bottom, rng.uniform(0.3, 0.6))
                clip.hold(bottom, 0.1)
                clip.move(to: rest, rng.uniform(0.6, 1.0))
                clip.hold(rest, rng.uniform(0.3, 0.7))
            }
            let o = run(e, d, frames: clip.frames(camera: cam, noise: .typical, seed: UInt64(trial + 800)))
            if o.count != 5 { bad += 1; detail += " trial \(trial): \(o.count)" }
        }
        check("bounce \(fmt(e, d)): 5 bouncing reps = 5", bad == 0, detail)
    }
}

// MARK: - 6. Frame rate and dropped frames

section("Honest reps at 12 / 15 fps and with 25% of frames dropped")
for e in repExercises {
    for d in Difficulty.allCases {
        var missed = 0, extra = 0, total = 0
        for (i, fps) in [12.0, 15.0, 24.0].enumerated() {
            for trial in 0..<5 {
                let (p, cam) = randomSetup(e)
                let n = 6
                let reps = (0..<n).map { _ in honestRep(e, depth: honestDepth(e, d)) }
                let clip = PoseSynth.session(e, person: p, reps: reps)
                var frames = clip.frames(camera: cam, noise: .typical, fps: fps, seed: UInt64(trial * 3 + i + 900))
                if fps == 24 { frames = dropped(frames, fraction: 0.25, seed: UInt64(trial + 1)) }
                let o = run(e, d, frames: frames)
                total += n; missed += max(0, n - o.count); extra += max(0, o.count - n)
            }
        }
        // Fast cardio at 12 fps leaves two or three frames per end of a rep;
        // a rare miss there is physics. Nothing may ever be added.
        let allowed = (e == .highKnees || e == .jumpingJack) ? 0.08 : 0.02
        check("fps \(fmt(e, d)): nothing extra", extra == 0, "added \(extra) of \(total)")
        check("fps \(fmt(e, d)): reps counted", Double(missed) <= allowed * Double(total), "missed \(missed) of \(total)")
    }
}

// MARK: - 7. Sway while exercising and while standing

section("Coherent sway (whole skeleton drifting) — honest reps count, standing counts nothing")
for e in repExercises {
    var missed = 0, extra = 0, total = 0, idle = 0
    var detail = ""
    for trial in 0..<10 {
        let replay = rng.state
        let (p, cam) = randomSetup(e)
        let n = 6
        let reps = (0..<n).map { _ in honestRep(e, depth: honestDepth(e, .standard)) }
        let clip = PoseSynth.session(e, person: p, reps: reps)
        // About 3–4 cm of coherent sway on a body 2.7 m away.
        let frames = swayed(clip.frames(camera: cam, noise: .typical, seed: UInt64(trial + 1000)),
                            amplitude: 0.009, seed: UInt64(trial + 5))
        let o = run(e, .standard, frames: frames)
        total += n; missed += max(0, n - o.count); extra += max(0, o.count - n)
        if o.count != n { detail += " trial \(trial): \(o.count)/\(n) (replay rng.state = \(replay))" }
        var still = SynthClip()
        still.hold(PoseSynth.rest(e, p), 30)
        // A big sway (about 6 cm) is the stressor here; the tracking is typical.
        let so = run(e, .beginner, frames: swayed(still.frames(camera: cam, noise: .typical, seed: UInt64(trial + 1100)),
                                                 amplitude: 0.015, seed: UInt64(trial + 6)))
        idle += so.count
        if so.count > 0 { detail += " idle trial \(trial): \(so.count) (replay rng.state = \(replay))" }
    }
    check("sway \(e.rawValue): nothing extra", extra == 0, "added \(extra) of \(total)")
    check("sway \(e.rawValue): reps counted", Double(missed) <= 0.03 * Double(total), "missed \(missed) of \(total)" + detail)
    check("sway \(e.rawValue): standing still 30 s (Beginner) counts nothing", idle == 0, "counted \(idle)" + detail)
}

// MARK: - 8. The model misplacing joints

section("Hips placed too low for a second at a time (clothing / hands in front) counts nothing")
for e in [Exercise.squat, .lunge] {
    for d in Difficulty.allCases {
        var counted = 0, detail = ""
        for trial in 0..<8 {
            let (p, cam) = randomSetup(e)
            var clip = SynthClip()
            clip.hold(p.standing(), 32)
            let base = clip.frames(camera: cam, noise: .typical, seed: UInt64(trial + 1200))
            // How big is the thigh in this picture? Shift the hips by a
            // third of it, then by half of it.
            let f0 = base[10]
            let thigh = (f0.mid(.leftHip, .rightHip)?.y ?? 0.5) - (f0.mid(.leftKnee, .rightKnee)?.y ?? 0.4)
            for shift in [0.35, 0.5] {
                var windows: [(Double, Double)] = []
                for i in 0..<8 {
                    let start = 3.0 + Double(i) * 3.5
                    windows.append((start, start + rng.uniform(0.6, 1.4)))
                }
                let frames = biased(base, joints: [.leftHip, .rightHip], dy: -shift * thigh, windows: windows)
                let o = run(e, d, frames: frames)
                if o.count > 0 { counted += o.count; detail += String(format: " trial %d shift %.2f: %d", trial, shift, o.count) }
            }
        }
        check("hip bias \(fmt(e, d)): nothing counted", counted == 0, detail)
    }
}

section("Knees placed too high on the thigh (model bias) — honest reps count, fidgeting doesn't")
for e in [Exercise.squat, .lunge, .highKnees] {
    for d in Difficulty.allCases {
        var missed = 0, extra = 0, total = 0, idle = 0
        for trial in 0..<6 {
            let (p, cam) = randomSetup(e)
            let n = 6
            let reps = (0..<n).map { _ in honestRep(e, depth: honestDepth(e, d)) }
            let clip = PoseSynth.session(e, person: p, reps: reps)
            var frames = clip.frames(camera: cam, noise: .typical, seed: UInt64(trial + 1300))
            // Knees a third of the way up toward the hips, always.
            frames = frames.map { f in
                var out = f
                for (k, h) in [(Joint.leftKnee, Joint.leftHip), (.rightKnee, .rightHip)] {
                    let dy = (f.points[h.rawValue].y - f.points[k.rawValue].y) * 0.3
                    out.points[k.rawValue].y += dy
                }
                return out
            }
            let o = run(e, d, frames: frames)
            total += n; missed += max(0, n - o.count); extra += max(0, o.count - n)

            var fid = SynthClip()
            fid.hold(p.standing(), 1.6)
            var t = 0.0
            while t < 25 { let s = rng.uniform(0.4, 1.0); fid.move(to: fidget(p), s); t += s }
            var ff = fid.frames(camera: cam, noise: .typical, seed: UInt64(trial + 1400))
            ff = ff.map { f in
                var out = f
                for (k, h) in [(Joint.leftKnee, Joint.leftHip), (.rightKnee, .rightHip)] {
                    out.points[k.rawValue].y += (f.points[h.rawValue].y - f.points[k.rawValue].y) * 0.3
                }
                return out
            }
            idle += run(e, d, frames: ff).count
        }
        check("knee bias \(fmt(e, d)): nothing extra", extra == 0, "added \(extra) of \(total)")
        check("knee bias \(fmt(e, d)): reps counted", Double(missed) <= 0.05 * Double(total), "missed \(missed) of \(total)")
        check("knee bias \(fmt(e, d)): fidgeting counts nothing", idle == 0, "counted \(idle)")
    }
}

// MARK: - 9. iPad: the picture turns mid-session

section("Frame orientation flips mid-set (iPad re-levelling): no phantom reps, earned reps kept")
for e in Exercise.bodyMoves where e != .pushup {
    let p = PoseSynth.person(for: e)
    let cam = PoseSynth.camera(for: e, person: p)
    if e.kind == .hold {
        let clip = PoseSynth.plankSession(person: p, holds: [12], rest: 1)
        var frames = clip.frames(camera: cam, noise: .typical, seed: 3)
        // Turn the picture 90° for the middle 2 seconds.
        let t0 = frames[0].time
        frames = frames.map { f in
            guard f.time - t0 > 6, f.time - t0 < 8 else { return f }
            var out = PoseFrame(points: f.points.map { Keypoint(x: $0.y, y: 1 - $0.x, score: $0.score) },
                                time: f.time, width: f.height, height: f.width)
            out.points = out.points
            return out
        }
        let o = run(e, frames: frames)
        check("flip plank: no time credited while turned, rest kept", o.held >= 9 && o.held <= 11.5,
              String(format: "held %.1f", o.held))
    } else {
        let rep = honestRep(e, depth: honestDepth(e, .standard))
        let first = PoseSynth.session(e, person: p, reps: Array(repeating: rep, count: 3)).frames(camera: cam, seed: 11)
        var turn = SynthClip()
        turn.hold(PoseSynth.rest(e, p), 2.5)
        let t1 = (first.last?.time ?? 0) + 1.0 / 24
        let turnedFrames = turn.frames(camera: cam, seed: 12, startTime: t1).map { f in
            PoseFrame(points: f.points.map { Keypoint(x: $0.y, y: 1 - $0.x, score: $0.score) },
                      time: f.time, width: f.height, height: f.width)
        }
        let t2 = (turnedFrames.last?.time ?? 0) + 1.0 / 24
        let second = PoseSynth.session(e, person: p, reps: Array(repeating: rep, count: 3), settle: 1.6)
            .frames(camera: cam, seed: 13, startTime: t2)
        let o = run(e, .standard, frames: first + turnedFrames + second)
        check("flip \(e.rawValue): 3 + 3 reps = 6", o.count == 6, "got \(o.count)")
    }
}

// MARK: - 10. The coach never invents a correction on an honest set

section("Coach: an honest set at the tier's own depth never gets a tempo / consistency correction")
for e in repExercises {
    for d in Difficulty.allCases {
        var wrong: [String] = []
        for trial in 0..<15 {
            let (p, cam) = randomSetup(e)
            let depth = honestDepth(e, d)
            let n = Int(rng.uniform(6, 12))
            let reps = (0..<n).map { _ in honestRep(e, depth: depth + rng.uniform(-0.04, 0.04)) }
            let clip = PoseSynth.session(e, person: p, reps: reps)
            let o = run(e, d, frames: clip.frames(camera: cam, noise: .typical, seed: UInt64(trial + 1500)))
            guard let r = o.report else { wrong.append("no report"); continue }
            // Depth tips are fair comment on a tier that asks for less than
            // full range; anything about tempo, fading or wobbling depth is
            // not — the reps were identical and unhurried.
            let unfair: Set<FormTip> = [.tooFast, .fading, .unevenDepth, .lowerSlowly, .kneesIn, .lockout, .standTall]
            if unfair.contains(r.tip) { wrong.append("\(r.tip) (count \(o.count)/\(n))") }
        }
        check("coach \(fmt(e, d)): no false corrections", wrong.isEmpty, wrong.joined(separator: ", "))
    }
}

// MARK: - 11. Part of the body outside the picture

// Field report: jumping jacks with everything in view but the feet counted
// nothing. Out-of-frame joints come back pinned to the edge of the picture
// (see `Feet` and `SynthNoise.pinsCutoff`); the hard cases of sections 1, 3
// and 6 are repeated with the phone propped so the feet (and, standing
// close, the raised hands) really are outside it.
section("Feet out of the picture: hovering, fidgeting and slow / dropped frames")
for e in repExercises where e != .pushup {
    for cut in ["noFeet", "close"] {
        let (p, cam) = PoseSynth.framed(e, cut)
        for d in Difficulty.allCases {
            // Hovering at the line, never coming back: nothing.
            var hovered = 0
            for factor in [0.8, 1.0, 1.25] {
                for trial in 0..<3 {
                    let depth = tierDepth(e, d) * factor
                    var clip = SynthClip()
                    clip.hold(PoseSynth.rest(e, p), 1.6)
                    clip.move(to: partial(e, p, depth: depth), 0.9)
                    var t = 0.0
                    while t < 20 {
                        let step = rng.uniform(0.2, 0.5)
                        let wobble = depth + rng.uniform(-0.06, 0.06) * max(0.5, depth)
                        clip.move(to: partial(e, p, depth: max(0.02, wobble)), step)
                        t += step
                    }
                    let o = run(e, d, frames: clip.frames(camera: cam, noise: .typical, seed: UInt64(trial * 17 + 2100)))
                    hovered += max(0, o.count - (e == .highKnees ? 1 : 0))
                }
            }
            check("\(cut) hover \(fmt(e, d)): nothing counted", hovered == 0, "counted \(hovered)")

            // Honest reps on a slow phone.
            var missed = 0, extra = 0, total = 0
            for (i, fps) in [15.0, 24.0].enumerated() {
                for trial in 0..<5 {
                    let n = 6
                    let reps = (0..<n).map { _ in honestRep(e, depth: honestDepth(e, d)) }
                    let clip = PoseSynth.session(e, person: p, reps: reps)
                    var frames = clip.frames(camera: cam, noise: .typical, fps: fps, seed: UInt64(trial * 3 + i + 2200))
                    if fps == 24 { frames = dropped(frames, fraction: 0.25, seed: UInt64(trial + 5)) }
                    let o = run(e, d, frames: frames)
                    total += n; missed += max(0, n - o.count); extra += max(0, o.count - n)
                }
            }
            let allowed = (e == .highKnees || e == .jumpingJack) ? 0.08 : 0.02
            check("\(cut) fps \(fmt(e, d)): nothing extra", extra == 0, "added \(extra) of \(total)")
            check("\(cut) fps \(fmt(e, d)): reps counted", Double(missed) <= allowed * Double(total), "missed \(missed) of \(total)")
        }
        // Thirty seconds of fidgeting on the spot.
        var fidgeted = 0
        for trial in 0..<4 {
            let clip = PoseSynth.fidgetSession(e, person: p, seconds: 30, seed: UInt64(2300 + trial))
            fidgeted += run(e, .standard, frames: clip.frames(camera: cam, noise: .typical, seed: UInt64(2310 + trial))).count
        }
        check("\(cut) fidget \(e.rawValue): nothing counted", fidgeted == 0, "counted \(fidgeted)")
    }
}

// MARK: - Summary

print("\n\(checks) checks, \(failures.count) failed")
if !failures.isEmpty {
    print("\nFAILED:")
    failures.forEach { print("  - \($0)") }
    exit(1)
}
print("ALL PASSED")
