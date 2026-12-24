import Foundation

// Plays the camera games the way people will, through the same trackers the
// app uses. See run.sh.

var checks = 0, failures = 0
func check(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
    checks += 1
    if !ok { failures += 1; print("  ✗ \(name) \(detail())") }
}
func section(_ s: String) { print("\n== \(s)") }

let tiers = Difficulty.allCases

// MARK: - A session of the flying game

struct FlightRun {
    var score = 0, best = 0, crashes = 0, seconds = 0.0
    var reached: Double?          // when the target score was met
    var scoreAfterCrash: [Int] = []
    var minY = 1.0, maxY = 0.0
}

/// Camera at 24 fps, screen at 60 fps, exactly as in the app.
func fly(_ tier: Difficulty, target: Int, seconds: Double, seed: UInt64, size: Double = 0.32, chestY: Double = 0.42,
         aspect: Double = 0.46, steady: (Double) -> Bool = { _ in true }, visible: (Double) -> Bool = { _ in true },
         head: (inout FlightPilot, FlightTracker, Double) -> (x: Double, y: Double)) -> FlightRun {
    let tracker = FlightTracker(difficulty: tier, seed: seed)
    tracker.layout(aspect: aspect)
    var synth = PlaySynth(seed: seed &* 31 &+ 7)
    synth.size = size
    synth.chest.y = chestY
    var pilot = FlightPilot()
    var run = FlightRun()
    var t = 0.0, nextFrame = 0.0
    while t < seconds {
        if t >= nextFrame {
            nextFrame += 1 / 24
            var pose = PlaySynth.Pose()
            let h = head(&pilot, tracker, t)
            pose.headX = h.x
            pose.bounce = h.y          // the whole upper body goes with the head
            _ = tracker.ingest(synth.frame(pose, at: t, visible: visible(t)), phoneSteady: steady(t), voidRep: false)
        }
        for e in tracker.advance(to: t) where e == .crashed { run.crashes += 1; run.scoreAfterCrash.append(tracker.state.count) }
        run.minY = min(run.minY, tracker.game.wakeyY); run.maxY = max(run.maxY, tracker.game.wakeyY)
        if run.reached == nil, tracker.state.count >= target { run.reached = t; break }
        t += 1 / 60
    }
    run.score = tracker.state.count; run.best = tracker.game.best; run.seconds = t
    return run
}

func play(_ tier: Difficulty, target: Int, seconds: Double, seed: UInt64, size: Double = 0.32, chestY: Double = 0.42,
          aspect: Double = 0.46, reaction: Double = 0.22, quickness: Double = 1.5, slop: Double = 0,
          steady: (Double) -> Bool = { _ in true }, visible: (Double) -> Bool = { _ in true }) -> FlightRun {
    fly(tier, target: target, seconds: seconds, seed: seed, size: size, chestY: chestY, aspect: aspect, steady: steady, visible: visible) { pilot, tracker, t in
        pilot.reaction = reaction; pilot.quickness = quickness; pilot.sloppiness = slop
        return (0, pilot.move(tracker, travel: .of(tier), at: t))
    }
}

func median(_ v: [Double]) -> Double { v.isEmpty ? .nan : v.sorted()[v.count / 2] }

// MARK: - Flying

section("Head up is Wakey up, head down is Wakey down: every distance, every tier")
for tier in tiers {
    for size in [0.12, 0.20, 0.32, 0.42] {
        var up = 0.0, down = 1.0, rest = 0.0
        let tracker = FlightTracker(difficulty: tier, seed: 5)
        var synth = PlaySynth(seed: 9); synth.size = size
        let travel = HeadTracker.Travel.of(tier)
        for i in 0..<Int(24 * 9) {
            let t = Double(i) / 24
            var p = PlaySynth.Pose()
            if t > 3 { p.bounce = travel.up }
            if t > 6 { p.bounce = -travel.down }
            _ = tracker.ingest(synth.frame(p, at: t), phoneSteady: true, voidRep: false)
            if abs(t - 2.9) < 0.03 { rest = tracker.head.target ?? -1 }
            if abs(t - 5.9) < 0.03 { up = tracker.head.target ?? -1 }
            if abs(t - 8.9) < 0.03 { down = tracker.head.target ?? -1 }
        }
        check("\(tier) size \(size): rest", abs(rest - FlightGame.rest) < 0.05, "got \(rest)")
        check("\(tier) size \(size): up", up > 0.90, "got \(up)")
        check("\(tier) size \(size): down", down < 0.10, "got \(down)")
    }
}

section("A still head doesn't shake Wakey")
for size in [0.12, 0.20, 0.32, 0.42] {
    let tracker = FlightTracker(difficulty: .advanced, seed: 5)
    var synth = PlaySynth(seed: 77); synth.size = size
    var ys: [Double] = []
    for i in 0..<Int(24 * 20) {
        let t = Double(i) / 24
        _ = tracker.ingest(synth.frame(PlaySynth.Pose(), at: t), phoneSteady: true, voidRep: false)
        if t > 3, let y = tracker.head.target { ys.append(y) }
    }
    let spread = ys.max()! - ys.min()!
    check("size \(size): spread", spread < (size < 0.15 ? 0.14 : 0.08), String(format: "%.3f of the screen", spread))
}

section("Somebody else in the picture doesn't take over")
for (name, size, x) in [("a grown-up behind", 0.62, 0.55), ("a child in front", 0.15, 0.30), ("someone the same size", 0.32, 0.88)] {
    let tracker = FlightTracker(difficulty: .standard, seed: 5)
    var me = PlaySynth(seed: 21), other = PlaySynth(seed: 22)
    other.size = size; other.chest.x = x
    var worst = 0.0, gaps = 0
    for i in 0..<Int(24 * 20) {
        let t = Double(i) / 24
        var p = PlaySynth.Pose()
        // A slow, known movement, so the right answer is known too.
        let move = t < 2 ? 0 : 0.14 * sin((t - 2) * 2)
        p.bounce = move
        let hop = t > 3 && i % 40 < 5   // five frames of the other person, over and over
        _ = tracker.ingest(hop ? other.frame(PlaySynth.Pose(), at: t) : me.frame(p, at: t), phoneSteady: true, voidRep: false)
        guard t > 3 else { continue }
        guard let y = tracker.head.target else { gaps += 1; continue }
        let travel = HeadTracker.Travel.of(.standard), rest = FlightGame.rest
        let right = move > 0 ? rest + (1 - rest) * move / travel.up : rest + rest * move / travel.down
        worst = max(worst, abs(y - right))
    }
    // Held still for a fifth of a second, it lags behind a moving head a
    // little; it must never jump to where the other person's head is.
    check("\(name): Wakey stays with the player", worst < 0.30, String(format: "off by %.2f of the screen", worst))
    check("\(name): the game isn't interrupted", gaps == 0, "\(gaps) frames without a player")

    // The player leaves for good and the other one stays: they can play.
    let after = FlightTracker(difficulty: .standard, seed: 5)
    for i in 0..<Int(24 * 9) {
        let t = Double(i) / 24
        _ = after.ingest(t < 3 ? me.frame(PlaySynth.Pose(), at: t) : other.frame(PlaySynth.Pose(), at: t), phoneSteady: true, voidRep: false)
    }
    check("\(name): takes over when left alone", after.head.status == .tracking && abs((after.head.target ?? 0) - FlightGame.rest) < 0.12, "\(after.head.status) \(after.head.target ?? -1)")
}

section("A reasonable player reaches the score")
for tier in tiers {
    var times: [Double] = [], crashes = 0, lost = 0
    for seed in 1...120 {
        let r = play(tier, target: Exercise.flight.defaultAmount(for: tier), seconds: 300, seed: UInt64(seed))
        if let t = r.reached { times.append(t) } else { lost += 1 }
        crashes += r.crashes
        check("\(tier): every crash means zero", r.scoreAfterCrash.allSatisfy { $0 == 0 }, "\(r.scoreAfterCrash)")
    }
    print(String(format: "  %@: %d of 120 reached %d points; median %.0f s, slowest %.0f s; %.2f crashes each", tier.rawValue,
                 times.count, Exercise.flight.defaultAmount(for: tier), median(times), times.max() ?? .nan, Double(crashes) / 120))
    check("\(tier): reached", lost <= 2, "\(lost) of 120 never did")
}

section("Other people, other places: slow, clumsy, close up, far away, iPad")
for (name, tier, size, reaction, quick, slop, aspect) in [
    ("slow", Difficulty.beginner, 0.32, 0.45, 0.7, 0.0, 0.46), ("clumsy", .beginner, 0.32, 0.3, 1.2, 0.05, 0.46),
    ("far away", .standard, 0.15, 0.25, 1.4, 0.0, 0.46), ("close up", .standard, 0.44, 0.25, 1.4, 0.0, 0.46),
    ("iPad", .standard, 0.30, 0.25, 1.4, 0.0, 0.75), ("small iPhone", .standard, 0.32, 0.25, 1.4, 0.0, 0.5622),
] {
    var ok = 0, crashes = 0
    for seed in 1...60 {
        let r = play(tier, target: 5, seconds: 300, seed: UInt64(seed + 500), size: size, aspect: aspect, reaction: reaction, quickness: quick, slop: slop)
        if r.reached != nil { ok += 1 }
        crashes += r.crashes
    }
    print("  \(name): \(ok) of 60 reached 5 points, \(crashes) crashes in all")
    check(name, ok >= 58, "\(ok) of 60")
}

section("Sitting still never wins, whatever height you sit at")
for tier in tiers {
    var best = 0, first = 0
    for seed in 1...150 {
        let level = Double(seed % 15) / 14 * 0.8 - 0.5   // shoulder widths from rest
        let r = fly(tier, target: 3, seconds: 60, seed: UInt64(seed + 9000)) { _, _, t in (0, t < 2.5 ? 0 : level) }
        best = max(best, r.best)
        if r.reached != nil { first += 1 }
    }
    check("\(tier): never 3 points", first == 0, "\(first) of 150 runs, best \(best)")
}
for tier in tiers {
    var points = 0
    for seed in 1...100 { points += fly(tier, target: 1, seconds: 40, seed: UInt64(seed + 300)) { _, _, _ in (0, 0) }.best }
    check("\(tier): not one point without moving", points == 0, "\(points)")
}

section("Bobbing without looking gets nowhere")
for tier in tiers {
    var wins = 0
    for seed in 1...100 {
        let rate = 0.6 + Double(seed % 10) * 0.35
        let r = fly(tier, target: Exercise.flight.defaultAmount(for: tier), seconds: 90, seed: UInt64(seed + 40_000)) { _, _, t in (0, t < 2.5 ? 0 : -0.1 + 0.3 * sin(t * rate)) }
        if r.reached != nil { wins += 1 }
    }
    check("\(tier)", wins <= 1, "\(wins) of 100")
}

section("Nobody there: nothing moves. Out of sight: a pause, not a crash")
do {
    let r = fly(.standard, target: 1, seconds: 60, seed: 3, visible: { _ in false }) { _, _, _ in (0, 0) }
    check("empty room", r.best == 0 && r.crashes == 0, "best \(r.best), crashes \(r.crashes)")
    for seed in 1...40 {
        // Gone for 6 s in the middle of a run, twice.
        let hidden: (Double) -> Bool = { !((12.0..<18.0).contains($0) || (30.0..<36.0).contains($0)) }
        let tracker = FlightTracker(difficulty: .standard, seed: UInt64(seed))
        var synth = PlaySynth(seed: UInt64(seed)), pilot = FlightPilot()
        var t = 0.0, next = 0.0, blind = 0, before = 0
        while t < 40 {
            if t >= next {
                next += 1 / 24
                var p = PlaySynth.Pose(); p.bounce = pilot.move(tracker, travel: .of(.standard), at: t)
                _ = tracker.ingest(synth.frame(p, at: t, visible: hidden(t)), phoneSteady: true, voidRep: false)
            }
            let events = tracker.advance(to: t)
            if (12.7..<18.0).contains(t) || (30.7..<36.0).contains(t) { if !events.isEmpty { blind += 1 } }
            if abs(t - 13) < 0.009 { before = tracker.state.count }
            if abs(t - 17.9) < 0.009 { check("score kept while away", tracker.state.count == before) }
            t += 1 / 60
        }
        check("seed \(seed): nothing happens while out of sight", blind == 0, "\(blind) events")
    }
}

section("Picking up the phone pauses the game")
do {
    var events = 0
    let tracker = FlightTracker(difficulty: .standard, seed: 12)
    var synth = PlaySynth(seed: 4), pilot = FlightPilot(), t = 0.0, next = 0.0
    while t < 30 {
        let moving = (10.0..<20.0).contains(t)
        if t >= next {
            next += 1 / 24
            var p = PlaySynth.Pose(); p.bounce = moving ? 0.5 * sin(t * 9) : pilot.move(tracker, travel: .of(.standard), at: t)
            _ = tracker.ingest(synth.frame(p, at: t), phoneSteady: !moving, voidRep: moving)
        }
        let e = tracker.advance(to: t)
        if (10.1..<20.0).contains(t) { events += e.count }
        t += 1 / 60
    }
    check("no points, no crashes", events == 0, "\(events)")
}

section("A stalled camera pauses the game")
do {
    let tracker = FlightTracker(difficulty: .standard, seed: 12)
    var synth = PlaySynth(seed: 4), t = 0.0, next = 0.0, late = 0
    while t < 30 {
        if t >= next, t < 5 { next += 1 / 24; _ = tracker.ingest(synth.frame(PlaySynth.Pose(), at: t), phoneSteady: true, voidRep: false) }
        let e = tracker.advance(to: t)
        if t > 5.6 { late += e.count }
        t += 1 / 60
    }
    check("frozen", late == 0, "\(late)")
}

section("Slumping mid-game: still reaches both ends")
do {
    let tracker = FlightTracker(difficulty: .standard, seed: 2)
    var synth = PlaySynth(seed: 8), high = 0.0, low = 1.0
    for i in 0..<Int(24 * 30) {
        let t = Double(i) / 24
        var p = PlaySynth.Pose()
        p.bounce = t < 3 ? 0 : -0.9 + 0.42 * sin(t * 1.6)     // slid a long way down the pillow
        _ = tracker.ingest(synth.frame(p, at: t), phoneSteady: true, voidRep: false)
        if t > 12, let y = tracker.head.target { high = max(high, y); low = min(low, y) }
    }
    check("range", high > 0.85 && low < 0.20, String(format: "%.2f to %.2f", low, high))
}

section("Pipes: always reach the edges, always leave a way through")
for tier in tiers {
    var g = FlightGame(difficulty: tier, seed: 99)
    var ids = Set<Int>(), centres: [Double] = []
    for _ in 0..<200_000 {
        let y = g.nextPipe?.gapCentre ?? FlightGame.rest
        _ = g.step(1 / 60, target: y)
        for p in g.pipes where ids.insert(p.id).inserted {
            centres.append(p.gapCentre)
            check("gap on screen", p.gapBottom > 0.05 && p.gapTop < 0.96, "\(p)")
        }
    }
    check("\(tier): a perfect pilot never crashes", g.crashes == 0, "\(g.crashes) in \(g.best)")
    let r = tier == .beginner ? 0.36 : tier == .standard ? 0.31 : 0.27
    let slack = r / 2 - FlightGame.radius
    var three = 0
    for i in 2..<centres.count {
        let w = centres[(i - 2)...i]
        if w.max()! - w.min()! < 2 * slack { three += 1 }
    }
    check("\(tier): no height passes three in a row", three == 0, "\(three) of \(centres.count)")
    print("  \(tier.rawValue): \(centres.count) pipes, openings from \(String(format: "%.2f to %.2f", centres.min()!, centres.max()!))")
}

// MARK: - Dancing

func dance(_ d: PlaySynth.Dance, _ tier: Difficulty, seconds: Double, seed: UInt64, size: Double = 0.24, steady: Bool = true,
           visible: Bool = true, fps: Double = 24, from start: Double = 0, tracker: DanceTracker? = nil) -> DanceTracker {
    let tr = tracker ?? DanceTracker(difficulty: tier)
    var synth = PlaySynth(seed: seed); synth.size = size
    for i in 0..<Int(seconds * fps) {
        let t = start + Double(i) / fps
        _ = tr.ingest(synth.frame(PlaySynth.pose(d, at: t), at: t, visible: visible), phoneSteady: steady, voidRep: !steady)
    }
    return tr
}

section("Dancing runs the clock")
for tier in tiers {
    for d in [PlaySynth.Dance.groove, .hands, .sway] {
        for size in [0.10, 0.16, 0.24, 0.34] {
            for fps in [24.0, 14.0] {
                let held = dance(d, tier, seconds: 30, seed: UInt64(size * 1000), size: size, fps: fps).state.heldSeconds
                // A lazy sway is not "full energy": Advanced may refuse it.
                if d == .sway && tier == .advanced { continue }
                check("\(d) \(tier) size \(size) \(Int(fps)) fps", held > 26, String(format: "%.1f of 30 s", held))
            }
        }
    }
}

section("Dancing next to somebody still counts")
for d in [PlaySynth.Dance.groove, .hands] {
    let tr = DanceTracker(difficulty: .standard)
    var me = PlaySynth(seed: 41), other = PlaySynth(seed: 42)
    me.size = 0.24; other.size = 0.36; other.chest.x = 0.85
    for i in 0..<Int(24 * 30) {
        let t = Double(i) / 24
        _ = tr.ingest(i % 40 < 5 ? other.frame(PlaySynth.pose(.still, at: t), at: t) : me.frame(PlaySynth.pose(d, at: t), at: t), phoneSteady: true, voidRep: false)
    }
    check("\(d)", tr.state.heldSeconds > 24, String(format: "%.1f of 30 s", tr.state.heldSeconds))
}

section("Two people standing still aren't dancing, even when the model hops between them")
for (name, size, x) in [("bigger", 0.36, 0.55), ("smaller", 0.14, 0.35), ("the same size", 0.24, 0.85), ("just behind", 0.17, 0.62)] {
    for (every, hop) in [(40, 5), (24, 12), (10, 3)] {
        let tr = DanceTracker(difficulty: .beginner)
        var me = PlaySynth(seed: 31), other = PlaySynth(seed: 32)
        me.size = 0.24; other.size = size; other.chest.x = x
        for i in 0..<Int(24 * 40) {
            let t = Double(i) / 24, p = PlaySynth.pose(.still, at: t)
            _ = tr.ingest(i % every < hop ? other.frame(p, at: t) : me.frame(p, at: t), phoneSteady: true, voidRep: false)
        }
        check("\(name), \(hop) of every \(every) frames", tr.state.heldSeconds < 1, String(format: "%.1f of 40 s banked", tr.state.heldSeconds))
    }
}

section("Not dancing doesn't: standing, waving a hand, looking at the phone, an empty room, shaking the phone")
for tier in tiers {
    for size in [0.10, 0.16, 0.24, 0.34] {
        for seed in 1...6 {
            for d in [PlaySynth.Dance.still, .wave, .phone] {
                let held = dance(d, tier, seconds: 60, seed: UInt64(seed * 77), size: size).state.heldSeconds
                check("\(d) \(tier) size \(size)", held < 1.0, String(format: "%.1f s banked", held))
            }
            let empty = dance(.still, tier, seconds: 60, seed: UInt64(seed), visible: false).state.heldSeconds
            check("empty room \(tier)", empty == 0, "\(empty)")
            let shaken = dance(.groove, tier, seconds: 30, seed: UInt64(seed), steady: false).state.heldSeconds
            check("moving phone \(tier)", shaken == 0, "\(shaken)")
        }
    }
}

section("Stopping pauses within about a second, and keeps the time")
for tier in tiers {
    let tr = dance(.groove, tier, seconds: 10, seed: 5)
    let banked = tr.state.heldSeconds
    _ = dance(.still, tier, seconds: 1.6, seed: 6, from: 10, tracker: tr)
    check("\(tier): paused", !tr.state.holding && tr.state.cue == .keepMoving)
    let extra = tr.state.heldSeconds - banked
    check("\(tier): at most a second and a half over", extra < 1.5, String(format: "%.2f s", extra))
    let paused = tr.state.heldSeconds
    _ = dance(.still, tier, seconds: 20, seed: 7, from: 11.6, tracker: tr)
    check("\(tier): kept", tr.state.heldSeconds == paused)
    _ = dance(.groove, tier, seconds: 10, seed: 8, from: 31.6, tracker: tr)
    check("\(tier): carries on", tr.state.heldSeconds > paused + 8.5, "\(tr.state.heldSeconds) from \(paused)")
}

// MARK: - The catalog

section("The new modes in the exercise list")
check("old alarms still decode", (try? JSONDecoder().decode([Exercise].self, from: Data(#"["pushup","plank","somethingNew"]"#.utf8))) == [.pushup, .plank, .pushup])
check("games are not body moves", Exercise.bodyMoves.count == 8 && Exercise.allCases.count == 11)
for e in Exercise.allCases {
    for tier in tiers {
        check("\(e) default in range", e.amountRange.contains(e.defaultAmount(for: tier)))
        check("\(e) texts", !e.title.isEmpty && !e.tierDetail(tier).isEmpty && !e.amountText(e.defaultAmount(for: tier)).isEmpty && e.howTo.count == 3)
    }
    if e.isGame { check("\(e): no coach report", FormCoach.analyze(exercise: e, reps: [], hold: nil) == nil) }
}

print("\n\(checks) checks, \(failures) failed")
print(failures == 0 ? "ALL PASSED" : "FAILED")
exit(failures == 0 ? 0 : 1)
