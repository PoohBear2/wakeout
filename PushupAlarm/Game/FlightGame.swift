import Foundation

/// The rules of the flying game ("Wakey Wings"), with no camera and no UI:
/// give it a time step and where the player's head says Wakey should be,
/// and it moves the world. The screen draws it, the tests play it.
///
/// Units: everything is in SCREEN HEIGHTS, origin at the bottom-left, y up.
/// So the game is the same on every phone, and an iPad simply sees further
/// ahead.
///
/// The rules the player asked for:
///   • one point for every pair of pipes flown through;
///   • touch a pipe and the score goes back to zero;
///   • reach the score that was set and the alarm is off.
///
/// The top and bottom of the screen are not deadly (Wakey follows the head,
/// it doesn't fall), so the only way to lose points is to hit a pipe.
struct FlightGame {
    struct Tuning: Equatable {
        /// Height of the opening.
        var gap: Double
        /// Screen heights per second.
        var speed: Double
        /// Distance from one pair of pipes to the next.
        var spacing: Double

        static func of(_ difficulty: Difficulty) -> Tuning {
            switch difficulty {
            case .beginner: return Tuning(gap: 0.36, speed: 0.17, spacing: 0.52)
            case .standard: return Tuning(gap: 0.31, speed: 0.20, spacing: 0.49)
            case .advanced: return Tuning(gap: 0.27, speed: 0.24, spacing: 0.47)
            }
        }
    }

    struct Pipe: Equatable, Identifiable {
        let id: Int
        /// Left edge.
        var x: Double
        /// Middle of the opening.
        let gapCentre: Double
        let gap: Double
        var passed = false

        var gapTop: Double { gapCentre + gap / 2 }
        var gapBottom: Double { gapCentre - gap / 2 }
    }

    enum Phase: Equatable {
        /// Nobody to follow yet; the world waits.
        case waiting
        case flying
        /// Hit a pipe; the world is frozen for a moment, then starts over.
        case crashed
    }

    enum Event: Equatable {
        case scored(Int)
        /// Hit a pipe with this many points; the score is now zero.
        case crashed(lost: Int)
        /// A new run began after a crash.
        case restarted
    }

    static let pipeWidth = 0.094
    /// Wakey's size on screen (height of the drawing) and the round body
    /// that can touch things: wings, hat and feet never count.
    static let wakeyHeight = 0.098
    static let radius = 0.032
    /// Where the head's resting position puts Wakey. Above the middle:
    /// people can duck a long way but can only stretch up a little.
    static let rest = 0.58
    static let crashPause = 1.15
    /// Where openings can be.
    static let centres = 0.27...0.75

    let tuning: Tuning
    /// Screen width ÷ height.
    var aspect: Double

    private(set) var phase: Phase = .waiting
    private(set) var score = 0
    /// Best run this session.
    private(set) var best = 0
    private(set) var crashes = 0
    private(set) var pipes: [Pipe] = []
    private(set) var wakeyY = FlightGame.rest
    /// Smoothed climb rate, for tilting the drawing.
    private(set) var climb = 0.0
    /// Seconds in the current phase.
    private(set) var phaseTime = 0.0
    /// How far the world has scrolled, for anything drawn behind.
    private(set) var distance = 0.0

    private var rng: SplitMix
    private var nextID = 0
    /// The last two openings laid, so that staying still can never win (see
    /// `nextCentre`).
    private var recent: [Double] = []

    init(difficulty: Difficulty, aspect: Double = 0.46, seed: UInt64 = .random(in: 1...UInt64.max)) {
        tuning = .of(difficulty)
        self.aspect = aspect
        rng = SplitMix(seed)
    }

    /// Wakey's place across the screen.
    var wakeyX: Double { min(0.13, aspect * 0.28) }

    /// The next opening Wakey has to get through.
    var nextPipe: Pipe? { pipes.first { !$0.passed } }

    // MARK: - Moving the world

    /// - Parameter target: the height the player's head is asking for, or
    ///   nil when the head can't be seen. The world then waits where it is:
    ///   losing sight of someone must never cost them their score.
    mutating func step(_ dt: Double, target: Double?) -> [Event] {
        let dt = min(max(dt, 0), 0.05)
        phaseTime += dt

        if let target {
            let before = wakeyY
            wakeyY += (min(0.97, max(0.03, target)) - wakeyY) * (1 - exp(-dt / 0.05))
            if dt > 0 { climb += ((wakeyY - before) / dt - climb) * min(1, dt / 0.08) }
        } else {
            climb *= exp(-dt / 0.1)
        }

        switch phase {
        case .waiting:
            guard target != nil else { return [] }
            // Never start (or carry on) inside a pipe.
            guard !pipes.contains(where: hits) else { return [] }
            enter(.flying)
            if pipes.isEmpty { addPipes() }
            return []

        case .crashed:
            guard phaseTime >= Self.crashPause else { return [] }
            pipes = []
            recent = []
            enter(target == nil ? .waiting : .flying)
            addPipes()
            return [.restarted]

        case .flying:
            guard target != nil else { enter(.waiting); return [] }
            distance += tuning.speed * dt
            for i in pipes.indices { pipes[i].x -= tuning.speed * dt }
            var events: [Event] = []
            for i in pipes.indices where !pipes[i].passed && pipes[i].x + Self.pipeWidth < wakeyX - Self.radius {
                pipes[i].passed = true
                score += 1
                best = max(best, score)
                events.append(.scored(score))
            }
            pipes.removeAll { $0.x < -Self.pipeWidth - 0.05 }
            addPipes()
            if pipes.contains(where: hits) {
                events.append(.crashed(lost: score))
                score = 0
                crashes += 1
                enter(.crashed)
            }
            return events
        }
    }

    /// The world stops until the player is back (phone picked up, head out
    /// of the picture).
    mutating func pause() {
        if phase == .flying { enter(.waiting) }
    }

    private mutating func enter(_ next: Phase) {
        phase = next
        phaseTime = 0
    }

    /// Wakey's round body against the two solid columns.
    private func hits(_ pipe: Pipe) -> Bool {
        let nearestX = min(max(wakeyX, pipe.x), pipe.x + Self.pipeWidth)
        let dx = wakeyX - nearestX
        guard abs(dx) < Self.radius else { return false }
        let reach = (Self.radius * Self.radius - dx * dx).squareRoot()
        // Inside the opening only the lips can be touched.
        if dx == 0 { return wakeyY + Self.radius > pipe.gapTop || wakeyY - Self.radius < pipe.gapBottom }
        return wakeyY + reach > pipe.gapTop || wakeyY - reach < pipe.gapBottom
    }

    // MARK: - Laying pipes

    private mutating func addPipes() {
        // A runway first: time to find your feet.
        var x = pipes.last.map { $0.x + tuning.spacing } ?? max(aspect, wakeyX + tuning.speed * 2.4)
        while x < aspect + tuning.spacing {
            pipes.append(Pipe(id: nextID, x: x, gapCentre: nextCentre(), gap: tuning.gap))
            nextID += 1
            x += tuning.spacing
        }
    }

    /// Random, but never winnable by sitting still: the first opening is out
    /// of reach from the resting height, no single height gets through both
    /// of the first two, and none gets through any three in a row.
    private mutating func nextCentre() -> Double {
        let low = Self.centres.lowerBound, high = Self.centres.upperBound
        // Openings whose centres are further apart than this share no height.
        let apart = tuning.gap - 2 * Self.radius + 0.004
        let c: Double
        if recent.isEmpty {
            let reach = apart / 2 + 0.015
            // Below or above rest, whichever still leaves room.
            let below = Self.rest - reach - low, above = max(0, high - Self.rest - reach)
            let u = rng.unit() * (below + above)
            c = u < below ? low + u : Self.rest + reach + (u - below)
        } else {
            let a = recent[recent.count - 1], b = recent.count > 1 ? recent[recent.count - 2] : a
            let lo = min(a, b), hi = max(a, b)
            // Is it on this pipe to break up the run?
            let must = recent.count == 1 || hi - lo < apart
            var pick = (hi + lo) / 2 > (low + high) / 2 ? low : high   // always legal
            for _ in 0..<60 {
                let x = low + (high - low) * rng.unit()
                if abs(x - a) < 0.10 { continue }
                if must, max(hi, x) - min(lo, x) < apart { continue }
                // Leave the pipe after this one room to do its part.
                if max(a, x) - low < apart + 0.03, high - min(a, x) < apart + 0.03 { continue }
                pick = x
                break
            }
            c = pick
        }
        recent.append(c)
        if recent.count > 2 { recent.removeFirst() }
        return c
    }
}

/// A tiny seeded random generator, so a test can replay a run exactly.
struct SplitMix {
    private var state: UInt64
    init(_ seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state = state &+ 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    /// 0 ..< 1
    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
}
