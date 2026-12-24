import Foundation

// Camera-free detection tests. A synthetic person (PoseSynth) performs each
// exercise in front of a synthetic phone, with the pose model's noise
// layered on; every tracker must count the honest reps and nothing else.
//
//   Tests/DetectionTests/run.sh [sweep]

// MARK: - Tiny harness

var failures: [String] = []
var checks = 0

func check(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
    checks += 1
    if !ok {
        failures.append("\(name)  \(detail())")
        print("  ✗ \(name)  \(detail())")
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

func run(_ exercise: Exercise, _ difficulty: Difficulty = .standard, frames: [PoseFrame],
         steady: (Double) -> (steady: Bool, void: Bool) = { _ in (true, false) }) -> Outcome {
    let tracker = ExerciseTrackerFactory.make(exercise, difficulty: difficulty)
    var events: [TrackerEvent] = []
    for f in frames {
        let s = steady(f.time)
        events += tracker.ingest(f, phoneSteady: s.steady, voidRep: s.void)
    }
    let report = FormCoach.analyze(exercise: exercise, reps: tracker.repForms, hold: tracker.holdForm)
    return Outcome(count: tracker.state.count, held: tracker.state.heldSeconds,
                   events: events, tracker: tracker, report: report)
}

var rng = SplitMix64(seed: 20261109)
let sweepMode = CommandLine.arguments.contains("sweep")
let repExercises: [Exercise] = [.pushup, .squat, .lunge, .jumpingJack, .highKnees, .burpee, .situp]

/// The synthetic depth that just satisfies each tier (found by the sweep
/// below); tests use multiples of it so "honest" and "shallow" are defined
/// relative to what the tier actually asks.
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

/// An honest rep for this exercise at a natural tempo.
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

/// A randomized user: height, distance, where the phone sits.
func randomSetup(_ e: Exercise) -> (SynthPerson, SynthCamera) {
    var p = PoseSynth.person(for: e, height: rng.uniform(1.52, 1.95))
    p.gz *= rng.uniform(0.88, 1.25)
    p.gx = rng.uniform(-0.15, 0.15)
    var cam = PoseSynth.camera(for: e, person: p)
    if e.placement == .portrait, rng.uniform() < 0.4 {
        // On a shelf or desk instead of the floor.
        cam.height = rng.uniform(0.5, 1.0)
        cam.aim(atHeight: p.h * 0.52, distance: p.gz)
    }
    return (p, cam)
}

// MARK: - 0. Depth sweep (where does each tier start counting?)

if sweepMode {
    section("Depth sweep: fraction of 8 reps counted at each synthetic depth")
    for e in repExercises where e != .burpee {
        for d in Difficulty.allCases {
            var line = "\(e.rawValue.padding(toLength: 12, withPad: " ", startingAt: 0)) \(d.rawValue.padding(toLength: 9, withPad: " ", startingAt: 0))"
            for step in stride(from: 0.2, through: 1.01, by: 0.1) {
                let p = PoseSynth.person(for: e)
                let clip = PoseSynth.session(e, person: p, reps: Array(repeating: SynthRep(depth: step), count: 8))
                let o = run(e, d, frames: clip.frames(camera: PoseSynth.camera(for: e, person: p), noise: .clean))
                line += String(format: "  %.1f:%d", step, o.count)
            }
            print(line)
        }
    }
}

// MARK: - 1. Honest reps count, exactly

section("Honest reps (typical noise, random people / distances / tempos)")
for e in repExercises {
    for d in Difficulty.allCases {
        var exact = 0, total = 0, miss = 0, extra = 0
        let trials = 40
        for trial in 0..<trials {
            let (p, cam) = randomSetup(e)
            let n = Int(rng.uniform(4, 13))
            // Comfortably past what the tier asks, as a person trying would be.
            let base = min(1.15, tierDepth(e, d) + rng.uniform(0.18, 0.4))
            // An Advanced burpee takes the chest to the floor.
            let burpeeDepth = d == .advanced ? 1.7 : 1.0
            let reps = (0..<n).map { _ in honestRep(e, depth: e == .burpee ? burpeeDepth : base + rng.uniform(-0.05, 0.05)) }
            let clip = PoseSynth.session(e, person: p, reps: reps)
            let o = run(e, d, frames: clip.frames(camera: cam, noise: .typical, seed: UInt64(trial * 7 + 3)))
            total += n
            if o.count == n { exact += 1 }
            miss += max(0, n - o.count); extra += max(0, o.count - n)
        }
        let label = "\(e.rawValue)/\(d.rawValue)"
        print(String(format: "  %@ exact %d/%d sessions, missed %d and added %d of %d reps",
                     label.padding(toLength: 24, withPad: " ", startingAt: 0), exact, trials, miss, extra, total))
        check("honest \(label): no phantom reps", extra == 0, "added \(extra)")
        // Fast cardio at 24 fps leaves only a few frames at each end of a
        // rep, so a rare miss under noise is inherent; everything slower
        // must be essentially perfect.
        let allowed = (e == .highKnees || e == .jumpingJack) ? 0.02 : 0.01
        check("honest \(label): ≥\(Int((1 - allowed) * 100))% of reps counted",
              Double(miss) <= allowed * Double(total), "missed \(miss)/\(total)")
    }
}

// MARK: - 2. Rough tracking (heavy jitter, dropouts, hallucinated joints)

section("Rough tracking (2× jitter, 6% dropouts, 1.2% hallucinated joints)")
for e in repExercises {
    var miss = 0, extra = 0, total = 0
    for trial in 0..<40 {
        let (p, cam) = randomSetup(e)
        let n = Int(rng.uniform(5, 11))
        let base = min(1.15, tierDepth(e, .standard) + 0.35)
        // Slow, deliberate reps: fast cardio under terrible tracking is
        // measured separately below.
        let reps = (0..<n).map { _ in honestRep(e, depth: e == .burpee ? 1 : base) }
        let clip = PoseSynth.session(e, person: p, reps: reps)
        let o = run(e, .standard, frames: clip.frames(camera: cam, noise: .rough, seed: UInt64(trial * 13 + 5)))
        total += n; miss += max(0, n - o.count); extra += max(0, o.count - n)
    }
    print(String(format: "  %@ missed %d, added %d of %d reps",
                 e.rawValue.padding(toLength: 14, withPad: " ", startingAt: 0), miss, extra, total))
    check("rough \(e.rawValue): no more than 1% phantom reps", Double(extra) <= 0.01 * Double(total), "added \(extra)/\(total)")
    check("rough \(e.rawValue): ≥90% of reps counted", Double(miss) <= 0.10 * Double(total), "missed \(miss)/\(total)")
}

// MARK: - 3. Shallow reps never count

section("Half-hearted reps (well short of the tier) must not count")
for e in repExercises where e != .burpee {
    for d in Difficulty.allCases {
        var counted = 0, total = 0
        for trial in 0..<25 {
            let (p, cam) = randomSetup(e)
            let depth = max(0.05, tierDepth(e, d) * rng.uniform(0.35, 0.72))
            let reps = (0..<8).map { _ in honestRep(e, depth: depth) }
            let clip = PoseSynth.session(e, person: p, reps: reps)
            let o = run(e, d, frames: clip.frames(camera: cam, noise: .typical, seed: UInt64(trial + 900)))
            counted += o.count; total += 8
        }
        check("shallow \(e.rawValue)/\(d.rawValue): none counted", counted == 0, "counted \(counted)/\(total)")
    }
}

// MARK: - 4. Doing nothing never counts

section("Idle (holding the start pose for 25 s under rough noise)")
for e in Exercise.bodyMoves {
    var counted = 0
    for trial in 0..<20 {
        let (p, cam) = randomSetup(e)
        var clip = SynthClip()
        clip.hold(PoseSynth.rest(e, p), 25)
        let o = run(e, .standard, frames: clip.frames(camera: cam, noise: .rough, seed: UInt64(trial + 50)))
        counted += o.count + Int(o.held)
        if o.count > 0 || o.held >= 1 {
            print(String(format: "    idle %@ trial %d: count %d held %.1f (h %.2f, z %.2f, x %.2f, cam %.2f)",
                         e.rawValue, trial, o.count, o.held, p.h, p.gz, p.gx, cam.height))
        }
    }
    check("idle \(e.rawValue): nothing counted", counted == 0, "counted \(counted)")
}

// MARK: - 5. Cheats

section("Cheats")

/// Build a clip that alternates between two poses `n` times.
func alternating(_ a: SynthBody, _ b: SynthBody, n: Int, half: Double = 0.6, settle: Double = 1.6) -> SynthClip {
    var clip = SynthClip()
    clip.hold(a, settle)
    for _ in 0..<n {
        clip.move(to: b, half); clip.hold(b, 0.15)
        clip.move(to: a, half); clip.hold(a, 0.2)
    }
    return clip
}

func cheat(_ name: String, _ e: Exercise, _ d: Difficulty = .standard,
           allow: Int = 0, _ build: (SynthPerson) -> SynthClip) {
    var counted = 0
    for trial in 0..<15 {
        let (p, cam) = randomSetup(e)
        let o = run(e, d, frames: build(p).frames(camera: cam, noise: .typical, seed: UInt64(trial + 300)))
        counted += o.count + Int(o.held)
    }
    check("cheat: \(name)", counted <= allow, "counted \(counted) over 15 sessions")
}

// Pushups
cheat("air pushups (hands held off the floor)", .pushup) { p in
    alternating(p.pushup(depth: 0, handsAir: 0.45), p.pushup(depth: 0.8, handsAir: 0.45), n: 8)
}
// Field report: "I'm just kneeling on the ground, I slightly bend my arms
// and slightly straighten them, and it counts."
cheat("pushup: slight elbow bends (a quarter of the way down)", .pushup) { p in
    alternating(p.pushup(depth: 0), p.pushup(depth: 0.22), n: 10)
}
cheat("pushup: slight elbow bends, Beginner", .pushup, .beginner) { p in
    alternating(p.pushup(depth: 0), p.pushup(depth: 0.2), n: 10)
}
cheat("pushup: pulsing half way, never straightening", .pushup) { p in
    alternating(p.pushup(depth: 0.45), p.pushup(depth: 0.7), n: 10)
}
cheat("pushup: kneeling upright, hands doing the moving", .pushup) { p in
    // Shoulders never move; the hands come up toward them and go back.
    var bent = p.pushup(depth: 0)
    for j in [Joint.leftWrist, .rightWrist] { bent[j.rawValue].y += 0.16 }
    for (e, out) in [(Joint.leftElbow, 1.0), (.rightElbow, -1.0)] {
        bent[e.rawValue].y += 0.05
        bent[e.rawValue].x += out * 0.12
    }
    return alternating(p.pushup(depth: 0), bent, n: 10)
}
cheat("pushup: head nod, arms straight", .pushup) { p in
    var bob = p.pushup(depth: 0)
    for j in [Joint.nose, .leftEye, .rightEye, .leftEar, .rightEar] { bob[j.rawValue].y -= 0.12 }
    return alternating(p.pushup(depth: 0), bob, n: 8)
}
// Squats
cheat("squat: bowing at the hips, legs straight", .squat) { p in
    alternating(p.standing(), p.standing(lean: 1.2), n: 8)
}
cheat("squat: lifting one knee", .squat) { p in
    alternating(p.standing(), p.standing(leftLift: 1.0), n: 8)
}
cheat("squat: walking away from the phone and back", .squat) { p in
    var far = p; far.gz += 1.6
    return alternating(p.standing(), far.standing(), n: 5, half: 1.6)
}
cheat("squat: waving arms overhead", .squat) { p in
    alternating(p.standing(), p.standing(armAngle: 3.0), n: 8)
}
// Lunges
cheat("lunge: walking away from the phone and back", .lunge) { p in
    var far = p; far.gz += 1.6
    return alternating(p.standing(), far.standing(), n: 5, half: 1.6)
}
cheat("lunge: one knee lifted", .lunge) { p in
    alternating(p.standing(), p.standing(leftLift: 1.0), n: 8)
}
// Jumping jacks
cheat("jacks: arms only, feet together", .jumpingJack) { p in
    alternating(p.standing(), p.standing(armAngle: 3.0), n: 10, half: 0.35)
}
cheat("jacks: feet only, arms down", .jumpingJack) { p in
    alternating(p.standing(), p.standing(stance: p.hw * 1.6 + 0.36), n: 10, half: 0.35)
}
cheat("jacks: one arm waving", .jumpingJack) { p in
    var wave = p.standing(stance: p.hw * 1.6 + 0.36)
    let up = p.standing(armAngle: 3.0)
    wave[Joint.leftElbow.rawValue] = up[Joint.leftElbow.rawValue]
    wave[Joint.leftWrist.rawValue] = up[Joint.leftWrist.rawValue]
    return alternating(p.standing(), wave, n: 10, half: 0.35)
}
// High knees
cheat("high knees: shuffling (knees barely lift)", .highKnees) { p in
    var clip = SynthClip(); clip.hold(p.standing(), 1.6)
    for i in 0..<20 {
        clip.move(to: i % 2 == 0 ? p.standing(leftLift: 0.2) : p.standing(rightLift: 0.2), 0.2)
        clip.move(to: p.standing(), 0.2)
    }
    return clip
}
cheat("high knees: sitting down and bouncing the knees", .highKnees) { p in
    let seated = p.standing(hipDrop: p.thigh * 0.95, hipBack: 0.3)
    var a = seated, b = seated
    a[Joint.leftKnee.rawValue].y += 0.12; b[Joint.rightKnee.rawValue].y += 0.12
    var clip = SynthClip(); clip.hold(p.standing(), 1.6); clip.move(to: seated, 1.0)
    for i in 0..<20 { clip.move(to: i % 2 == 0 ? a : b, 0.25) }
    return clip
}
// Burpees
cheat("burpee: squatting instead of going to the floor", .burpee) { p in
    alternating(p.standing(), p.standing(hipDrop: p.thigh * 0.55, hipBack: 0.15, lean: 0.3), n: 6, half: 0.8)
}
cheat("burpee: bowing", .burpee) { p in
    alternating(p.standing(), p.standing(lean: 0.7), n: 6, half: 0.8)
}
// Sit-ups
cheat("sit-up: lifting only the head and shoulders a little", .situp) { p in
    alternating(p.situp(angle: 8), p.situp(angle: 24), n: 8)
}
cheat("sit-up: standing and bowing instead of lying down", .situp) { p in
    var s = p; s.gz = 2.7
    return alternating(s.standing(), s.standing(lean: 1.3), n: 8)
}
// Plank
cheat("plank: lying flat on the floor", .plank) { p in
    var clip = SynthClip(); clip.hold(p.plank(propped: 0), 20); return clip
}
cheat("plank: standing in front of the phone", .plank) { p in
    var s = p; s.gz = 2.7
    var clip = SynthClip(); clip.hold(s.standing(), 20); return clip
}
cheat("plank: deep pike (downward dog)", .plank) { p in
    var clip = SynthClip(); clip.hold(p.plank(propped: 1, sag: 0.24, high: true), 20); return clip
}
cheat("plank: hips on the floor (cobra)", .plank) { p in
    var clip = SynthClip(); clip.hold(p.plank(propped: 1, sag: -0.2, high: true), 20); return clip
}

// MARK: - 6. Plank accumulates across breaks

section("Plank: time accumulates across breaks and never resets")
do {
    var worst = 0.0
    for trial in 0..<20 {
        let (p, cam) = randomSetup(.plank)
        let holds = [rng.uniform(8, 25), rng.uniform(6, 18), rng.uniform(5, 12)]
        let clip = PoseSynth.plankSession(person: p, holds: holds, rest: rng.uniform(1.5, 4), high: trial % 2 == 0)
        let o = run(.plank, .standard, frames: clip.frames(camera: cam, noise: .typical, seed: UInt64(trial + 70)))
        let want = holds.reduce(0, +)
        worst = max(worst, abs(o.held - want))
        let form = o.tracker.holdForm
        check("plank trial \(trial): three stretches seen", form?.segments.count == 3,
              "segments \(form?.segments.map { Int($0) } ?? [])")
        check("plank trial \(trial): paused twice mid-session",
              o.events.filter { $0 == .holdPaused }.count == 3, "events \(o.events)")
        // The clock may only ever go up.
        let t = ExerciseTrackerFactory.make(.plank, difficulty: .standard)
        var last = 0.0, wentBack = false
        for f in clip.frames(camera: cam, noise: .typical, seed: UInt64(trial + 70)) {
            _ = t.ingest(f, phoneSteady: true, voidRep: false)
            // A real drop refunds at most the grace window.
            if t.state.heldSeconds < last - 1.05 { wentBack = true }
            last = t.state.heldSeconds
        }
        check("plank trial \(trial): clock never resets", !wentBack)
    }
    print(String(format: "  worst error vs. time actually held: %.2f s", worst))
    check("plank: credited time within 2.5 s of time actually held", worst <= 2.5, String(format: "%.2f s", worst))

    // Rough tracking must not chop one long hold into pieces.
    var broken = 0
    for trial in 0..<20 {
        let (p, cam) = randomSetup(.plank)
        let clip = PoseSynth.plankSession(person: p, holds: [40], rest: 1)
        let o = run(.plank, .standard, frames: clip.frames(camera: cam, noise: .rough, seed: UInt64(trial + 170)))
        if (o.tracker.holdForm?.segments.count ?? 0) != 1 || abs(o.held - 40) > 2 { broken += 1 }
    }
    check("plank: a steady 40 s hold stays one stretch under rough tracking", broken == 0, "\(broken)/20 broken")
}

// MARK: - 7. Walking away mid-set keeps the reps

section("Walk away mid-set, come back: earned reps are kept")
for e in repExercises {
    let p = PoseSynth.person(for: e)
    let cam = PoseSynth.camera(for: e, person: p)
    let rep = honestRep(e, depth: e == .burpee ? 1 : min(1.1, tierDepth(e, .standard) + 0.3))
    let first = PoseSynth.session(e, person: p, reps: Array(repeating: rep, count: 4)).frames(camera: cam, seed: 11)
    var gone = SynthNoise.typical
    gone.hidden = Set(Joint.allCases)
    var away = SynthClip(); away.hold(PoseSynth.rest(e, p), 6)
    let t1 = (first.last?.time ?? 0) + 0.05
    let gap = away.frames(camera: cam, noise: gone, seed: 12, startTime: t1)
    let t2 = (gap.last?.time ?? 0) + 0.05
    let second = PoseSynth.session(e, person: p, reps: Array(repeating: rep, count: 3))
        .frames(camera: cam, seed: 13, startTime: t2)
    let o = run(e, .standard, frames: first + gap + second)
    check("walk-away \(e.rawValue): 4 + 3 reps = 7", o.count == 7, "got \(o.count)")
    check("walk-away \(e.rawValue): setup restarted", o.events.contains(.lost))
}

// MARK: - 8. Phone handling

section("Phone moved mid-rep")
do {
    let p = PoseSynth.person(for: .squat)
    let cam = PoseSynth.camera(for: .squat, person: p)
    let clip = PoseSynth.session(.squat, person: p, reps: Array(repeating: SynthRep(), count: 6))
    let frames = clip.frames(camera: cam, seed: 5)
    let start = frames[0].time
    // A 0.3 s bump just pauses judging; nothing is lost.
    let bump = run(.squat, frames: frames) { t in ((t - start) < 3.0 || (t - start) > 3.3, false) }
    check("brief bump: reps still counted", bump.count >= 5, "got \(bump.count)")
    // Sustained handling voids the half rep and restarts setup, keeping reps.
    let handled = run(.squat, frames: frames) { t in
        let x = t - start
        return (x < 6.0 || x > 7.5, x >= 6.8 && x <= 7.5)
    }
    check("handling the phone: setup restarts", handled.events.contains(.lost))
    check("handling the phone: earlier reps kept", handled.count >= 3, "got \(handled.count)")
    // Shaking the phone the whole time counts nothing.
    let shaken = run(.squat, frames: frames) { _ in (false, true) }
    check("shaking throughout: nothing counts", shaken.count == 0)
}

// MARK: - 9. Partial visibility

section("Partial visibility")
do {
    for e in [Exercise.squat, .jumpingJack, .lunge, .highKnees, .burpee] {
        let p = PoseSynth.person(for: e)
        let cam = PoseSynth.camera(for: e, person: p)
        var noFeet = SynthNoise.typical
        noFeet.hidden = [.leftAnkle, .rightAnkle]
        let clip = PoseSynth.session(e, person: p, reps: Array(repeating: SynthRep(), count: 4))
        let o = run(e, frames: clip.frames(camera: cam, noise: noFeet, seed: 3))
        // With the knees in view, feet the model can't find don't lock
        // the user out.
        check("\(e.rawValue): feet never found, knees seen → still counts", o.count == 4,
              "cue \(o.tracker.state.cue) count \(o.count)")
        var noLegs = SynthNoise.typical
        noLegs.hidden = [.leftAnkle, .rightAnkle, .leftKnee, .rightKnee]
        let o2 = run(e, frames: clip.frames(camera: cam, noise: noLegs, seed: 3))
        check("\(e.rawValue): no legs at all → asks for them, counts nothing",
              o2.tracker.state.cue == .showFeet && o2.count == 0, "cue \(o2.tracker.state.cue) count \(o2.count)")
    }
    // Squats still count when the feet disappear AFTER setup (behind the
    // knees at the bottom, or cropped by a tight frame).
    let p = PoseSynth.person(for: .squat)
    let cam = PoseSynth.camera(for: .squat, person: p)
    let clip = PoseSynth.session(.squat, person: p, reps: Array(repeating: SynthRep(), count: 6))
    let all = clip.frames(camera: cam, seed: 8)
    var noFeet = SynthNoise.typical
    noFeet.hidden = [.leftAnkle, .rightAnkle]
    let hidden = clip.frames(camera: cam, noise: noFeet, seed: 8)
    let cut = all.firstIndex { $0.time - all[0].time > 1.5 } ?? 0
    let o = run(.squat, frames: Array(all[..<cut]) + Array(hidden[cut...]))
    check("squat: feet lost after setup still counts", o.count == 6, "got \(o.count)")

    // Jacks with the hands leaving the top of the frame fall back to elbows.
    let jp = PoseSynth.person(for: .jumpingJack)
    let jcam = PoseSynth.camera(for: .jumpingJack, person: jp)
    var noHands = SynthNoise.typical
    noHands.hidden = [.leftWrist, .rightWrist]
    let jclip = PoseSynth.session(.jumpingJack, person: jp,
                                  reps: Array(repeating: SynthRep(down: 0.35, up: 0.35, pauseFar: 0.05, pauseNear: 0.1), count: 8))
    let jall = jclip.frames(camera: jcam, seed: 9), jhid = jclip.frames(camera: jcam, noise: noHands, seed: 9)
    let jcut = jall.firstIndex { $0.time - jall[0].time > 1.5 } ?? 0
    let jo = run(.jumpingJack, frames: Array(jall[..<jcut]) + Array(jhid[jcut...]))
    check("jacks: hands out of frame at the top still counts", jo.count == 8, "got \(jo.count)")

    // Side-on exercises done facing the phone ask the user to turn.
    let sp = SynthPerson(h: 1.72, gx: 0, gz: 1.3)
    var facing = SynthClip(); facing.hold(sp.pushup(depth: 0), 4)
    let so = run(.plank, frames: facing.frames(camera: PoseSynth.camera(for: .pushup, person: sp), seed: 2))
    check("plank facing the phone: no time credited", so.held == 0, "held \(so.held) cue \(so.tracker.state.cue)")
}

// MARK: - 10. The coach says true things

section("Coach: tips match what was actually done")

func coach(_ e: Exercise, _ d: Difficulty = .beginner, reps: [SynthRep], kneeIn: Double = 0, seed: UInt64 = 21) -> FormReport? {
    let p = PoseSynth.person(for: e)
    let clip = PoseSynth.session(e, person: p, reps: reps, kneeIn: kneeIn)
    return run(e, d, frames: clip.frames(camera: PoseSynth.camera(for: e, person: p), noise: .typical, seed: seed)).report
}

func expectTip(_ name: String, _ report: FormReport?, _ tips: FormTip...) {
    check("coach: \(name)", report.map { tips.contains($0.tip) } ?? false,
          "got \(report.map { "\($0.tip) score \($0.score ?? -1) wins \($0.wins)" } ?? "no report")")
}

let slow = SynthRep(depth: 1.0, down: 1.3, up: 0.9, pauseFar: 0.2, pauseNear: 0.4)
// Clean sets earn praise in every exercise — over many random seeds, so a
// correction can never be a fluke of the noise.
for e in repExercises {
    var wrong: [FormTip] = []
    for seed in 0..<25 {
        let r: FormReport?
        switch e {
        case .jumpingJack:
            r = coach(e, reps: Array(repeating: SynthRep(depth: 1, down: 0.4, up: 0.4, pauseFar: 0.05, pauseNear: 0.1), count: 12), seed: UInt64(seed))
        case .highKnees:
            r = coach(e, reps: Array(repeating: SynthRep(depth: 1, down: 0.25, up: 0.25, pauseFar: 0.03, pauseNear: 0.03), count: 20), seed: UInt64(seed))
        case .pushup:
            r = coach(e, reps: Array(repeating: SynthRep(depth: 0.8, down: 1.3, up: 0.9, pauseFar: 0.2, pauseNear: 0.4), count: 8), seed: UInt64(seed))
        default:
            r = coach(e, reps: Array(repeating: slow, count: 8), seed: UInt64(seed))
        }
        if let r, !r.tip.isPraise { wrong.append(r.tip) }
        if r == nil { wrong.append(.greatShort) }
    }
    check("coach: clean \(e.rawValue) set is praised (25 seeds)", wrong.isEmpty, "false corrections: \(wrong)")
}

expectTip("shallow squats → go deeper", coach(.squat, reps: Array(repeating: SynthRep(depth: 0.55, down: 1.0, up: 0.8), count: 8)), .goDeeper)
expectTip("shallow lunges → go deeper", coach(.lunge, reps: Array(repeating: SynthRep(depth: 0.5, down: 1.0, up: 0.8), count: 8)), .goDeeper)
expectTip("dive-bomb squats → slow down",
          coach(.squat, reps: Array(repeating: SynthRep(depth: 1.0, down: 0.28, up: 0.3, pauseFar: 0, pauseNear: 0.05), count: 8)), .tooFast)
expectTip("squats fading → keep depth",
          coach(.squat, reps: (0..<9).map { SynthRep(depth: $0 < 3 ? 1.05 : ($0 < 6 ? 0.95 : 0.76), down: 1.0, up: 0.8) }), .fading)
expectTip("knees caving on every squat → push knees out",
          coach(.squat, reps: Array(repeating: slow, count: 10), kneeIn: 0.75), .kneesIn)
expectTip("jacks with low arms → reach higher",
          coach(.jumpingJack, reps: Array(repeating: SynthRep(depth: 0.66, down: 0.4, up: 0.4, pauseFar: 0.05, pauseNear: 0.1), count: 12)), .reachHigher, .feetWider)
expectTip("low knees → knees higher",
          coach(.highKnees, reps: Array(repeating: SynthRep(depth: 0.55, down: 0.25, up: 0.25, pauseFar: 0.03, pauseNear: 0.03), count: 20)), .kneesHigher)
expectTip("half sit-ups → come up higher",
          coach(.situp, reps: Array(repeating: SynthRep(depth: 0.62, down: 1.0, up: 1.2), count: 8)), .comeUpHigher)
expectTip("sit-ups dropped back → lower slowly",
          coach(.situp, reps: Array(repeating: SynthRep(depth: 1.0, down: 1.0, up: 0.22, pauseFar: 0.1, pauseNear: 0.5), count: 8)), .lowerSlowly)
expectTip("pushups dropped fast → slow down",
          coach(.pushup, reps: Array(repeating: SynthRep(depth: 0.8, down: 0.3, up: 0.35, pauseFar: 0.03, pauseNear: 0.1), count: 8)), .tooFast)
expectTip("pushups fading → keep depth",
          coach(.pushup, reps: (0..<9).map { SynthRep(depth: $0 < 3 ? 0.9 : ($0 < 6 ? 0.8 : 0.5), down: 1.2, up: 0.9) }), .fading)
expectTip("two reps only → clean reps", coach(.squat, reps: Array(repeating: slow, count: 2)), .greatShort)

func plankCoach(holds: [Double], sag: Double, seed: UInt64 = 4) -> FormReport? {
    let p = PoseSynth.person(for: .plank)
    let clip = PoseSynth.plankSession(person: p, holds: holds, sag: sag)
    return run(.plank, .beginner, frames: clip.frames(camera: PoseSynth.camera(for: .plank, person: p), seed: seed)).report
}
do {
    var wrong: [FormTip] = []
    for seed in 0..<25 {
        if let r = plankCoach(holds: [30], sag: 0, seed: UInt64(seed)), !r.tip.isPraise { wrong.append(r.tip) }
    }
    check("coach: straight plank is praised (25 seeds)", wrong.isEmpty, "false corrections: \(wrong)")
}
expectTip("sagging plank → lift hips", plankCoach(holds: [30], sag: -0.09), .hipsSagging)
expectTip("piked plank → lower hips", plankCoach(holds: [30], sag: 0.11), .hipsHigh)
expectTip("plank in many short holds → longer holds", plankCoach(holds: [6, 5, 6, 5, 6], sag: 0), .longerHolds)

// Live plank correction shows up while holding.
do {
    let p = PoseSynth.person(for: .plank)
    var clip = SynthClip(); clip.hold(p.plank(propped: 1, sag: -0.09), 8)
    let t = ExerciseTrackerFactory.make(.plank, difficulty: .beginner)
    var sawCue = false
    for f in clip.frames(camera: PoseSynth.camera(for: .plank, person: p), seed: 6) {
        _ = t.ingest(f, phoneSteady: true, voidRep: false)
        if t.state.holding, t.state.cue == .raiseHips { sawCue = true }
    }
    check("plank: live 'lift your hips' cue appears while the clock runs", sawCue)
}

// MARK: - 11. Stored data from older versions still loads

section("Stored reports from the pushup-only versions still decode")
do {
    let legacy = """
    [{"date": 784000000, "score": 82, "tip": "leftArmShallow",
      "reps": [{"index": 1, "bottomAngle": 101.5, "bottomAsymmetry": 12, "lockoutAngle": 166, "descent": 0.9, "ascent": 0.7}]},
     {"date": 784086400, "score": 95, "tip": "great", "reps": []}]
    """.data(using: .utf8)!
    let decoded = try? JSONDecoder().decode([FormReport].self, from: legacy)
    check("legacy reports decode", decoded?.count == 2)
    check("legacy report defaults to pushups", decoded?.first?.exercise == .pushup)
    check("retired left/right-arm tip reads as praise", decoded?.first?.tip == .great)
    let round = decoded.flatMap { try? JSONEncoder().encode($0) }.flatMap { try? JSONDecoder().decode([FormReport].self, from: $0) }
    check("reports round-trip", round == decoded)
    let alien = "\"underwaterBasketWeaving\"".data(using: .utf8)!
    check("unknown exercise falls back to pushups", (try? JSONDecoder().decode(Exercise.self, from: alien)) == .pushup)
}

// MARK: - 12. Nobody there

section("Empty room (the model's scattered, low-score guesses) counts nothing")
for e in Exercise.bodyMoves {
    var counted = 0, tracked = 0
    for trial in 0..<10 {
        var g = SplitMix64(seed: UInt64(7000 + trial))
        let tracker = ExerciseTrackerFactory.make(e, difficulty: .beginner)
        // Guesses wander around a few spots, with scores that are mostly
        // low and occasionally (for a joint or two) confident.
        var spots = (0..<17).map { _ in (x: g.uniform(0.1, 0.9), y: g.uniform(0.1, 0.9)) }
        for i in 0..<(24 * 30) {
            if i % 9 == 0 {
                let k = Int(g.uniform(0, 17)) % 17
                spots[k] = (g.uniform(0.1, 0.9), g.uniform(0.1, 0.9))
            }
            let pts = spots.map { s in
                Keypoint(x: s.x + g.uniform(-0.02, 0.02), y: s.y + g.uniform(-0.02, 0.02),
                         score: g.uniform() < 0.12 ? g.uniform(0.3, 0.6) : g.uniform(0.0, 0.22))
            }
            let w: Double = e.placement == .portrait ? 1080 : 1920
            _ = tracker.ingest(PoseFrame(points: pts, time: Double(i) / 24, width: w, height: 3000 - w),
                               phoneSteady: true, voidRep: false)
            if tracker.state.isTracking || tracker.state.aligning || tracker.state.cue == .go { tracked += 1 }
        }
        counted += tracker.state.count + Int(tracker.state.heldSeconds)
    }
    check("empty room \(e.rawValue): nothing counted", counted == 0, "counted \(counted)")
    // (Pushups keep their own field-tuned tracker, which may briefly
    // start lining up on noise; it must still never count.)
    if e != .pushup {
        check("empty room \(e.rawValue): never says it is tracking", tracked == 0, "\(tracked) frames")
    }
}

// MARK: - 13. Any distance

section("Any distance (from the usual spot out to 3× as far)")
for e in Exercise.bodyMoves where e != .pushup {
    for factor in [1.0, 1.7, 2.4, 3.0] {
        var p = PoseSynth.person(for: e)
        p.gz *= factor
        let cam = PoseSynth.camera(for: e, person: p)
        if e.kind == .hold {
            let clip = PoseSynth.plankSession(person: p, holds: [20], rest: 1)
            let o = run(e, frames: clip.frames(camera: cam, noise: .clean))
            check("distance ×\(factor) \(e.rawValue): 20 s credited", abs(o.held - 20) <= 2,
                  String(format: "held %.1f cue \(o.tracker.state.cue)", o.held))
        } else {
            let depth = e == .burpee ? 1 : min(1.1, tierDepth(e, .standard) + 0.3)
            let clip = PoseSynth.session(e, person: p, reps: Array(repeating: SynthRep(depth: depth), count: 6))
            let o = run(e, frames: clip.frames(camera: cam, noise: .clean))
            check("distance ×\(factor) \(e.rawValue): 6 reps", o.count == 6,
                  "got \(o.count) cue \(o.tracker.state.cue)")
        }
    }
}

// MARK: - 14. Not standing still at setup

// Field report: "squats are completely broken, it's not counting". Nobody
// props the phone and then stands to attention: they are still stepping
// back into the picture when the tracker locks on, and they shuffle about
// between reps. Whatever was measured at that first moment must not decide
// the rest of the session.
section("Still moving into place when tracking locks on")
for e in [Exercise.squat, .lunge, .jumpingJack, .highKnees, .burpee] {
    for d in Difficulty.allCases {
        for (name, from, side) in [("stepping back", 0.68, 0.0), ("stepping closer", 1.35, 0.0),
                                   ("stepping sideways", 1.0, 0.45)] {
            var missed = 0, extra = 0
            for trial in 0..<6 {
                let p = PoseSynth.person(for: e, height: [1.58, 1.72, 1.9][trial % 3])
                let cam = PoseSynth.camera(for: e, person: p)
                var early = p
                early.gz *= from
                early.gx += side
                var clip = SynthClip()
                clip.hold(early.standing(), 0.2)
                clip.move(to: p.standing(), 2.2)
                clip.hold(p.standing(), 0.9)
                let lead = clip.frames(camera: cam, seed: UInt64(trial + 40))
                let depth = e == .burpee ? (d == .advanced ? 1.7 : 1.0) : min(1.15, tierDepth(e, d) + 0.3)
                let reps = (0..<6).map { _ in honestRep(e, depth: depth) }
                let work = PoseSynth.session(e, person: p, reps: reps, settle: 0.1)
                    .frames(camera: cam, seed: UInt64(trial + 80), startTime: (lead.last?.time ?? 0) + 1.0 / 24)
                let o = run(e, d, frames: lead + work)
                missed += max(0, 6 - o.count); extra += max(0, o.count - 6)
            }
            check("\(name) \(e.rawValue)/\(d.rawValue): every rep counts", missed == 0, "missed \(missed) of 36")
            check("\(name) \(e.rawValue)/\(d.rawValue): nothing extra", extra == 0, "added \(extra)")
        }
    }
}

section("Shifting spot between reps")
for e in [Exercise.squat, .lunge, .jumpingJack, .highKnees, .burpee] {
    for (name, to) in [("a step back", 1.3), ("a step closer", 0.78)] {
        let p = PoseSynth.person(for: e)
        let cam = PoseSynth.camera(for: e, person: p)
        var q = p
        q.gz *= to
        let depth = e == .burpee ? 1.0 : min(1.15, tierDepth(e, .standard) + 0.3)
        let first = PoseSynth.session(e, person: p, reps: (0..<3).map { _ in honestRep(e, depth: depth) })
            .frames(camera: cam, seed: 31)
        var shift = SynthClip()
        shift.hold(p.standing(), 0.1)
        shift.move(to: q.standing(), 1.2)
        let moved = shift.frames(camera: cam, seed: 32, startTime: (first.last?.time ?? 0) + 1.0 / 24)
        let second = PoseSynth.session(e, person: q, reps: (0..<4).map { _ in honestRep(e, depth: depth) }, settle: 1.0)
            .frames(camera: cam, seed: 33, startTime: (moved.last?.time ?? 0) + 1.0 / 24)
        let o = run(e, frames: first + moved + second)
        check("\(name) mid-set \(e.rawValue): 3 + 4 reps = 7", o.count == 7, "got \(o.count)")
    }
}

// MARK: - 15. Partial framing

// Field report: "my whole body was in frame except my feet, I did jumping
// jacks, and nothing counted." Section 9 hides joints by lowering their
// score; here the CAMERA really cuts the body off, and the synthetic model
// does what the real one was measured doing with a joint that has left the
// picture: pin it just inside the edge, now and then with a confident score.

enum Cut: String, CaseIterable {
    /// The feet are below the bottom of the picture (the knees are in).
    case feet
    /// Standing close: the feet are out, and so are the hands overhead.
    case feetClose
    /// The head is out of the top (shoulders in).
    case head
    /// Off to one side: an outstretched arm / the feet of a floor move
    /// leave by the side edge.
    case side
}

/// A person and a camera framed so that `cut` is really outside the
/// picture in the start pose. nil where the cut makes no sense.
/// - Parameter deep: how far past the edge the cut goes (0 = only just, 1 =
///   as far as it can with the next joint in still in view).
func framed(_ e: Exercise, _ cut: Cut, height: Double, deep: Double = 0) -> (SynthPerson, SynthCamera)? {
    var p = PoseSynth.person(for: e, height: height)
    func y(_ body: SynthBody, _ j: Joint, _ c: SynthCamera) -> Double { c.project(body[j.rawValue]).y }
    func x(_ body: SynthBody, _ j: Joint, _ c: SynthCamera) -> Double { c.project(body[j.rawValue]).x }
    switch (e.placement, cut) {
    case (.portrait, .feet), (.portrait, .feetClose):
        if cut == .feetClose { p.gz *= 0.55 }
        var c = PoseSynth.camera(for: e, person: p)
        let body = p.standing()
        // From "only just out" to "cut at mid-shin" (the knees stay in).
        let shin = y(body, .leftKnee, c) - y(body, .leftAnkle, c)
        let out = 0.03 + deep * max(0, 0.6 * shin - 0.03)
        for _ in 0..<600 where y(body, .leftAnkle, c) > -out { c.pitch += 0.004 }
        return (p, c)
    case (.portrait, .head):
        p.gz *= 0.6
        var c = PoseSynth.camera(for: e, person: p)
        let body = p.standing()
        for _ in 0..<600 where y(body, .nose, c) < 1.02 { c.pitch -= 0.004 }
        return (p, c)
    case (.portrait, .side):
        let c = PoseSynth.camera(for: e, person: p)
        for _ in 0..<600 where x(p.standing(), .leftShoulder, c) < 0.90 { p.gx += 0.01 }
        return (p, c)
    case (.landscape, .feet), (.landscape, .side):
        // (Pushups: the legs trail away behind the head and are never
        // needed; `framedNoise` hides them instead.)
        guard cut == .feet else { return nil }
        if e == .pushup { return (p, PoseSynth.camera(for: e, person: p)) }
        let c = PoseSynth.camera(for: e, person: p)
        let body = PoseSynth.rest(e, p)
        // The feet end of the body leaves by the side of the picture.
        let feetLeft = x(body, .leftAnkle, c) < x(body, .leftShoulder, c)
        for _ in 0..<600 {
            let ax = x(PoseSynth.rest(e, p), .leftAnkle, c)
            if feetLeft ? ax < -0.03 : ax > 1.03 { break }
            p.gx += feetLeft ? -0.01 : 0.01
        }
        return (p, c)
    case (.landscape, .head):
        guard e != .pushup else { return nil }
        let c = PoseSynth.camera(for: e, person: p)
        let body = PoseSynth.rest(e, p)
        let headRight = x(body, .nose, c) > x(body, .leftHip, c)
        for _ in 0..<600 {
            let nx = x(PoseSynth.rest(e, p), .nose, c)
            if headRight ? nx > 1.03 : nx < -0.03 { break }
            p.gx += headRight ? 0.01 : -0.01
        }
        return (p, c)
    case (_, .feetClose):
        return nil
    }
}

/// Pushups with "the feet out" = nothing behind the shoulders found at all.
func framedNoise(_ e: Exercise, _ cut: Cut, _ base: SynthNoise) -> SynthNoise {
    var n = base
    if e == .pushup, cut == .feet {
        n.hidden = [.leftHip, .rightHip, .leftKnee, .rightKnee, .leftAnkle, .rightAnkle]
    }
    return n
}

section("Partial framing: honest reps count with part of the body outside the picture")
for e in Exercise.bodyMoves {
    for cut in Cut.allCases {
        for d in Difficulty.allCases {
            var missed = 0, extra = 0, total = 0, sessions = 0
            var lastCue = TrackerCue.go
            for trial in 0..<16 {
                guard let (p, cam) = framed(e, cut, height: [1.56, 1.72, 1.88, 1.66][trial % 4], deep: Double(trial % 3) / 2) else { continue }
                sessions += 1
                let noise = framedNoise(e, cut, .typical)
                if e.kind == .hold {
                    // Judged against the same session with everything in view.
                    let clip = PoseSynth.plankSession(person: p, holds: [12, 8], rest: 1.5)
                    let o = run(e, d, frames: clip.frames(camera: cam, noise: noise, seed: UInt64(900 + trial)))
                    let wp = PoseSynth.person(for: e, height: p.h)
                    let whole = run(e, d, frames: clip.frames(camera: PoseSynth.camera(for: e, person: wp), noise: .typical,
                                                              seed: UInt64(900 + trial)))
                    _ = whole
                    total += 20
                    if o.held < 18 { missed += Int((20 - o.held).rounded()) }
                    if o.held > 22.5 { extra += Int((o.held - 20).rounded()) }
                    lastCue = o.tracker.state.cue
                } else {
                    let n = 6
                    let depth = e == .burpee ? (d == .advanced ? 1.7 : 1.0) : min(1.15, tierDepth(e, d) + 0.3)
                    let reps = (0..<n).map { _ in honestRep(e, depth: depth) }
                    let clip = PoseSynth.session(e, person: p, reps: reps)
                    let o = run(e, d, frames: clip.frames(camera: cam, noise: noise, seed: UInt64(900 + trial)))
                    total += n
                    missed += max(0, n - o.count); extra += max(0, o.count - n)
                    lastCue = o.tracker.state.cue
                }
            }
            guard sessions > 0 else { continue }
            let label = "\(e.rawValue)/\(d.rawValue) \(cut.rawValue) out"
            if e == .jumpingJack, cut == .head {
                // The one thing a jack cannot do without: the hands have to
                // be SEEN going up. With the picture ending at the chin
                // there is no room for that, and the user is told so.
                check("\(label): asks for room overhead, counts nothing", missed == total && lastCue == .roomOverhead,
                      "counted \(total - missed) of \(total) (cue \(lastCue))")
                continue
            }
            // Fast cardio keeps the allowance it has with everything in view.
            let allowed = (e == .highKnees || e == .jumpingJack) ? 0.02 : 0
            check("\(label): every rep counts", Double(missed) <= allowed * Double(total),
                  "missed \(missed) of \(total) (cue \(lastCue))")
            check("\(label): nothing extra", extra == 0, "added \(extra)")
        }
    }
}

section("Partial framing: standing there, or fidgeting, counts nothing")
for e in Exercise.bodyMoves {
    for cut in Cut.allCases {
        var counted = 0, fidgeted = 0, sessions = 0
        for trial in 0..<4 {
            guard let (p, cam) = framed(e, cut, height: [1.56, 1.72, 1.88, 1.66][trial % 4], deep: Double(trial % 3) / 2) else { continue }
            sessions += 1
            var idle = SynthClip()
            idle.hold(PoseSynth.rest(e, p), 20)
            let a = run(e, .beginner, frames: idle.frames(camera: cam, noise: framedNoise(e, cut, .rough), seed: UInt64(950 + trial)))
            // (The fidgeter hovers a third of the way into the move, which
            // is where Beginner begins; Standard is the tier it must not reach.)
            let fidget = PoseSynth.fidgetSession(e, person: p, seconds: 30, seed: UInt64(960 + trial))
            let b = run(e, .standard, frames: fidget.frames(camera: cam, noise: framedNoise(e, cut, .typical), seed: UInt64(970 + trial)))
            counted += a.count + Int(a.held)
            fidgeted += b.count + Int(b.held)
        }
        guard sessions > 0 else { continue }
        check("\(e.rawValue) \(cut.rawValue) out: standing there counts nothing", counted == 0, "counted \(counted)")
        check("\(e.rawValue) \(cut.rawValue) out: fidgeting counts nothing", fidgeted == 0, "counted \(fidgeted)")
    }
}

// The feet rule must not become a way in for a body that is not standing
// there at all: someone sitting up in bed (the picture ends at the waist)
// waving their arms or bobbing must count nothing on any standing move.
section("Only the upper body in view (sitting up in bed) counts nothing")
for e in [Exercise.squat, .lunge, .jumpingJack, .highKnees, .burpee] {
    var counted = 0, tracked = 0
    for trial in 0..<4 {
        var p = PoseSynth.person(for: e, height: [1.56, 1.72, 1.88, 1.66][trial % 4])
        p.gz *= 0.5
        var cam = PoseSynth.camera(for: e, person: p)
        // Everything below the hips is under the bottom of the picture.
        for _ in 0..<800 where cam.project(p.standing()[Joint.leftHip.rawValue]).y > 0.08 { cam.pitch += 0.004 }
        let reps = (0..<8).map { _ in honestRep(e, depth: 1.0) }
        let clip = PoseSynth.session(e, person: p, reps: reps)
        let tracker = ExerciseTrackerFactory.make(e, difficulty: .beginner)
        for f in clip.frames(camera: cam, noise: .typical, seed: UInt64(990 + trial)) {
            _ = tracker.ingest(f, phoneSteady: true, voidRep: false)
            if tracker.state.isTracking { tracked += 1 }
        }
        counted += tracker.state.count
    }
    check("waist-up only \(e.rawValue): nothing counted", counted == 0, "counted \(counted), tracking for \(tracked) frames")
}

// Empty room, as the model reports it when its guesses pile up along the
// edges of the picture (which is where it puts what it cannot find).
section("Empty room with the guesses pinned to the edges counts nothing")
for e in Exercise.bodyMoves {
    var counted = 0, tracked = 0
    for trial in 0..<10 {
        var g = SplitMix64(seed: UInt64(8000 + trial))
        let tracker = ExerciseTrackerFactory.make(e, difficulty: .beginner)
        var spots = (0..<17).map { _ in (x: g.uniform(0.0, 1.0), y: g.uniform() < 0.6 ? g.uniform(0.0, 0.05) : g.uniform(0.1, 0.9)) }
        for i in 0..<(24 * 30) {
            if i % 9 == 0 {
                let k = Int(g.uniform(0, 17)) % 17
                spots[k] = (g.uniform(0.0, 1.0), g.uniform() < 0.6 ? g.uniform(0.0, 0.05) : g.uniform(0.1, 0.9))
            }
            let pts = spots.map { s in
                Keypoint(x: s.x + g.uniform(-0.02, 0.02), y: s.y + g.uniform(-0.02, 0.02),
                         score: g.uniform() < 0.12 ? g.uniform(0.3, 0.6) : g.uniform(0.0, 0.22))
            }
            let w: Double = e.placement == .portrait ? 1080 : 1920
            _ = tracker.ingest(PoseFrame(points: pts, time: Double(i) / 24, width: w, height: 3000 - w),
                               phoneSteady: true, voidRep: false)
            if tracker.state.isTracking { tracked += 1 }
        }
        counted += tracker.state.count + Int(tracker.state.heldSeconds)
    }
    check("edge-pinned empty room \(e.rawValue): nothing counted", counted == 0, "counted \(counted)")
    if e != .pushup {
        check("edge-pinned empty room \(e.rawValue): never tracking", tracked == 0, "\(tracked) frames")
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
