import Foundation

// MARK: - Per-rep sample

/// What the camera measured on ONE rep.
///
/// Pushups (head-on camera) record elbow angles; every other rep exercise
/// records `depth` / `rest` in that exercise's own absolute units (see the
/// spec for each in `ExerciseSpecs.swift`):
///   • squat, lunge — hip drop, 0 standing … 1 thighs parallel
///   • jumping jack — hand height above the shoulders in torso lengths
///     (≈1 fully overhead); `extra` = foot spread in shoulder widths
///   • high knees   — knee lift, 0 leg down … 1 knee at hip height
///   • burpee       — shoulder drop, 0 standing … ~0.8 on the floor
///   • sit-up       — torso angle ÷ 90, 0 flat … 1 upright
struct RepForm: Codable, Identifiable, Equatable {
    /// 1-based rep number within the session.
    var index: Int
    /// Pushups: smallest mean elbow angle reached (degrees). Smaller = deeper.
    var bottomAngle: Double = 0
    /// Retired (left/right arm difference — not measurable honestly from a
    /// head-on camera). Kept so stored reports still decode.
    var bottomAsymmetry: Double = 0
    /// Pushups: largest mean elbow angle held at the top after this rep.
    var lockoutAngle: Double = 0
    /// Seconds from the previous start position to the far end of this rep.
    var descent: Double
    /// Seconds from the far end back to the start position.
    var ascent: Double
    /// Furthest point reached on this rep (non-pushup exercises).
    var depth: Double?
    /// How completely the start position was regained before this rep.
    var rest: Double?
    /// Exercise-specific extra (squat: knee gap ÷ ankle gap at the bottom;
    /// jumping jack: foot spread).
    var extra: Double?

    var id: Int { index }
    var duration: Double { descent + ascent }

    /// Pushup sample.
    init(index: Int, bottomAngle: Double, lockoutAngle: Double, descent: Double, ascent: Double) {
        self.index = index
        self.bottomAngle = bottomAngle
        self.lockoutAngle = lockoutAngle
        self.descent = descent
        self.ascent = ascent
    }

    /// Generic sample.
    init(index: Int, descent: Double, ascent: Double, depth: Double?, rest: Double?, extra: Double?) {
        self.index = index
        self.descent = descent
        self.ascent = ascent
        self.depth = depth
        self.rest = rest
        self.extra = extra
    }
}

/// What the camera measured over a HOLD (plank).
struct HoldForm: Codable, Equatable {
    /// Seconds held in total, across every break.
    var total: Double
    /// Each unbroken stretch, in order.
    var segments: [Double]
    /// Seconds spent with the hips below / above the shoulder–heel line.
    var sagSeconds: Double
    var pikeSeconds: Double

    var longest: Double { segments.max() ?? total }
    var breaks: Int { max(0, segments.count - 1) }
}

// MARK: - Tips

/// The ONE thing to work on from a session. Raw values are persisted.
///
/// A tip only exists if the camera can measure it honestly from where the
/// phone sits and the fix is something a person can actually do on the next
/// rep. Fewer, true tips beat many clever ones — when nothing is clearly
/// wrong the coach says so.
enum FormTip: String, Codable, CaseIterable {
    case great
    /// Clean rep(s), but too few to compare depth.
    case greatShort
    /// Depth wobbled from rep to rep.
    case unevenDepth
    /// The last reps were clearly shallower than the first.
    case fading
    /// Dropping instead of lowering.
    case tooFast
    /// Pushups: arms never straightened at the top.
    case lockout
    /// Squat / lunge: stopping well short of full depth.
    case goDeeper
    /// Squat: knees collapsing inward at the bottom.
    case kneesIn
    /// Jumping jacks: hands not getting overhead.
    case reachHigher
    /// Jumping jacks: feet barely leaving shoulder width.
    case feetWider
    /// High knees: knees well below hip height.
    case kneesHigher
    /// Burpees: starting the next rep before standing up straight.
    case standTall
    /// Sit-ups: stopping well short of upright.
    case comeUpHigher
    /// Sit-ups: falling back instead of lowering.
    case lowerSlowly
    /// Plank: hips below the line.
    case hipsSagging
    /// Plank: hips above the line.
    case hipsHigh
    /// Plank: many short holds.
    case longerHolds

    /// Tolerant decoding: retired tips (the old left/right-arm ones) and
    /// tips from a newer build read as plain praise rather than failing
    /// the whole history.
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = FormTip(rawValue: raw) ?? .great
    }

    var isPraise: Bool { self == .great || self == .greatShort }

    /// 2–4 words for the glance tile.
    var shortLabel: String {
        switch self {
        case .great:        return L("Great form")
        case .greatShort:   return L("Clean reps")
        case .unevenDepth:  return L("Same depth every rep")
        case .fading:       return L("Keep depth to the end")
        case .tooFast:      return L("Slow down")
        case .lockout:      return L("Straighten arms at top")
        case .goDeeper:     return L("Go a little deeper")
        case .kneesIn:      return L("Push your knees out")
        case .reachHigher:  return L("Reach all the way up")
        case .feetWider:    return L("Jump your feet wider")
        case .kneesHigher:  return L("Knees to hip height")
        case .standTall:    return L("Stand all the way up")
        case .comeUpHigher: return L("Come up higher")
        case .lowerSlowly:  return L("Lower with control")
        case .hipsSagging:  return L("Lift your hips")
        case .hipsHigh:     return L("Lower your hips")
        case .longerHolds:  return L("Fewer, longer holds")
        }
    }

    /// What we saw, then the cue that fixes it. One or two short sentences,
    /// written for someone who just woke up.
    func message(for exercise: Exercise, hold: HoldForm? = nil) -> String {
        switch self {
        case .great:
            return exercise.kind == .hold
                ? L("Rock solid. Straight line from shoulders to heels the whole way.")
                : L("Great form. Full, even reps at a steady pace.")
        case .greatShort:
            return L("Clean reps. Do 3 or more to get depth feedback too.")
        case .unevenDepth:
            return L("Some reps were shallower than others. Pick one depth and hit it every time.")
        case .fading:
            return L("Your last reps were shallower than your first. Slow down near the end and keep the same depth.")
        case .tooFast:
            return exercise == .pushup
                ? L("You're dropping into each rep. Take about two seconds to lower yourself.")
                : L("You're dropping into each rep. Take about two seconds on the way down.")
        case .lockout:
            return L("Your arms never fully straightened. Push all the way up until your arms are straight.")
        case .goDeeper:
            return exercise == .lunge
                ? L("Your lunges stopped high. Lower until your back knee is close to the floor.")
                : L("Your squats stopped above knee height. Sit back until your hips are level with your knees, heels down.")
        case .kneesIn:
            return L("Your knees drifted inward at the bottom. Push them out so they track over your toes.")
        case .reachHigher:
            return L("Your hands stopped around head height. Finish each jack with your arms fully overhead.")
        case .feetWider:
            return L("Your feet barely left shoulder width. Jump them out wider than your shoulders.")
        case .kneesHigher:
            return L("Your knees stayed below hip height. Drive each knee up until your thigh is level with the floor.")
        case .standTall:
            return L("You started the next rep before standing up. Finish every burpee tall, hips and knees straight.")
        case .comeUpHigher:
            return L("You stopped partway up. Curl up until your chest is close to your thighs.")
        case .lowerSlowly:
            return L("You're falling back to the floor. Take about two seconds to lower down. That's where the work is.")
        case .hipsSagging:
            return L("Your hips sagged below the line. Squeeze your glutes and tuck your tailbone to lift them.")
        case .hipsHigh:
            return L("Your hips were too high. Lower them until shoulders, hips and heels make one line.")
        case .longerHolds:
            if let hold {
                return L("You held it in %d parts; the longest was %d seconds. Next time, make the first hold longer before you rest.",
                         hold.segments.count, Int(hold.longest.rounded()))
            }
            return L("Lots of short holds. Next time, make the first hold longer before you rest.")
        }
    }
}

/// Something the session did WELL — shown as green chips next to the tip so
/// feedback never reads as only criticism. Raw values are persisted.
enum FormWin: String, Codable, CaseIterable {
    case evenDepth, goodDepth, controlled, fullLockout
    case fullReach, wideJump, highKnees, steadyRhythm
    case fullRange, standsTall, straightLine, unbroken

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = FormWin(rawValue: raw) ?? .steadyRhythm
    }

    var label: String {
        switch self {
        case .evenDepth:    return L("Even depth")
        case .goodDepth:    return L("Good depth")
        case .controlled:   return L("Controlled tempo")
        case .fullLockout:  return L("Full lockout")
        case .fullReach:    return L("Full reach")
        case .wideJump:     return L("Wide jump")
        case .highKnees:    return L("High knees")
        case .steadyRhythm: return L("Steady rhythm")
        case .fullRange:    return L("Full range")
        case .standsTall:   return L("Stands tall")
        case .straightLine: return L("Straight line")
        case .unbroken:     return L("Unbroken hold")
        }
    }
}

// MARK: - Report

/// The coach's feedback for one session of one exercise.
struct FormReport: Codable, Equatable, Identifiable {
    var date: Date
    var exercise: Exercise
    var reps: [RepForm]
    var hold: HoldForm?
    /// 0–100.
    var score: Int?
    var tip: FormTip
    var wins: [FormWin]

    var id: Date { date }

    init(date: Date, exercise: Exercise, reps: [RepForm], hold: HoldForm? = nil,
         score: Int?, tip: FormTip, wins: [FormWin] = []) {
        self.date = date
        self.exercise = exercise
        self.reps = reps
        self.hold = hold
        self.score = score
        self.tip = tip
        self.wins = wins
    }

    private enum CodingKeys: String, CodingKey { case date, exercise, reps, hold, score, tip, wins }

    /// Reports stored before other exercises existed have no `exercise`,
    /// `hold` or `wins`; they were all pushups.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        date = try c.decode(Date.self, forKey: .date)
        exercise = try c.decodeIfPresent(Exercise.self, forKey: .exercise) ?? .pushup
        reps = try c.decodeIfPresent([RepForm].self, forKey: .reps) ?? []
        hold = try c.decodeIfPresent(HoldForm.self, forKey: .hold)
        score = try c.decodeIfPresent(Int.self, forKey: .score)
        tip = try c.decodeIfPresent(FormTip.self, forKey: .tip) ?? .great
        wins = try c.decodeIfPresent([FormWin].self, forKey: .wins) ?? []
    }

    var repCount: Int { reps.count }

    /// "12 reps" / "45 sec".
    var amountText: String {
        if let hold { return Exercise.durationText(Int(hold.total.rounded())) }
        return L("%d reps", reps.count)
    }

    var message: String { tip.message(for: exercise, hold: hold) }

    /// Per-rep bar heights for the "depth by rep" strip, 0…1 (taller =
    /// deeper), scaled to the session's own range so the SHAPE of the set
    /// reads: a fade, a wobble, or steady. Empty for holds.
    var depthBars: [Double] {
        let values: [Double] = exercise == .pushup
            ? reps.map { -$0.bottomAngle }           // smaller angle = deeper
            : reps.compactMap(\.depth)
        guard values.count >= FormCoach.minRepsForDepth,
              let lo = values.min(), let hi = values.max() else { return [] }
        let floorSpan = exercise == .pushup ? 8.0 : 0.12
        let span = max(floorSpan, hi - lo)
        return values.map { 0.35 + 0.65 * ($0 - (hi - span)) / span }
    }

    /// One short, always-encouraging word for the session.
    var grade: String {
        guard let score else { return L("Done") }
        return Self.gradeWord(for: score)
    }

    /// Score thresholds — the ONE place they live.
    static let amazingScore = 90
    static let goodScore = 70

    /// 2 = Amazing, 1 = Good, 0 = Improving. Shared by the calendar.
    static func gradeLevel(for score: Int) -> Int {
        switch score {
        case amazingScore...: return 2
        case goodScore..<amazingScore: return 1
        default: return 0
        }
    }

    /// Representative score for each grade level (legend / previews).
    static let levelScores = [0, goodScore, amazingScore]

    static func gradeWord(for score: Int) -> String {
        switch gradeLevel(for: score) {
        case 2: return L("Amazing")
        case 1: return L("Good")
        default: return L("Improving")
        }
    }
}

// MARK: - Coach

/// Turns a session's measurements into a `FormReport`. Pure and
/// deterministic — no model, no network.
///
/// Each rule yields a deduction; the biggest one becomes the headline tip,
/// and anything clearly good becomes a win. A rule fires only when the
/// evidence is strong (a median over the set, never one odd rep), because a
/// wrong correction is worse than none.
enum FormCoach {
    /// Rules that compare reps against each other need at least this many.
    static let minRepsForDepth = 3

    static func analyze(exercise: Exercise, reps: [RepForm], hold: HoldForm?,
                        at date: Date = Date()) -> FormReport? {
        if exercise.kind == .hold {
            guard let hold, hold.total >= 1 else { return nil }
            return plank(hold, at: date)
        }
        guard !reps.isEmpty else { return nil }
        switch exercise {
        case .pushup:      return pushups(reps, at: date)
        case .squat:       return legs(.squat, reps, at: date)
        case .lunge:       return legs(.lunge, reps, at: date)
        case .jumpingJack: return jacks(reps, at: date)
        case .highKnees:   return knees(reps, at: date)
        case .burpee:      return burpees(reps, at: date)
        case .situp:       return situps(reps, at: date)
        case .plank:       return nil
        }
    }

    // MARK: Pushups

    private static func pushups(_ reps: [RepForm], at date: Date) -> FormReport {
        let bottoms = reps.map(\.bottomAngle)
        let range = spread(bottoms)
        let descent = median(reps.map(\.descent))
        let repTime = median(reps.map(\.duration))
        let lockout = mean(reps.map(\.lockoutAngle))
        // Shallower at the end = a LARGER angle in the last third.
        let fade = thirds(bottoms).last - thirds(bottoms).first

        var d = Deductions()
        var wins: [FormWin] = []
        if reps.count >= minRepsForDepth {
            let fadeCost = min(25, max(0, fade - 4) * 2.0)
            let spreadCost = min(25, max(0, range - max(10, fade)) * 1.2)
            d.add(.fading, fadeCost, fires: fade >= 10)
            d.add(.unevenDepth, spreadCost, fires: range >= 25 && fade < 10)
            if range < 10 { wins.append(.evenDepth) }
        }
        let fast = descent < 0.45 || repTime < 0.9
        d.add(.tooFast, fast ? 20 : 0, fires: fast)
        if descent >= 0.8 { wins.append(.controlled) }
        d.add(.lockout, min(15, max(0, 160 - lockout) * 1.5), fires: lockout < 152)
        if lockout >= 160 { wins.append(.fullLockout) }
        return d.report(.pushup, reps: reps, wins: wins, at: date)
    }

    // MARK: Squats & lunges

    private static func legs(_ exercise: Exercise, _ reps: [RepForm], at date: Date) -> FormReport {
        let depths = reps.compactMap(\.depth)
        let depth = median(depths)
        let range = spread(depths)
        let fade = thirds(depths).first - thirds(depths).last   // shallower late = positive
        let descent = median(reps.map(\.descent))
        // "Deep enough" is a little short of parallel for a squat; a lunge
        // rarely reads as deep, so its bar is lower.
        let shallow = exercise == .squat ? 0.72 : 0.58
        let deep = exercise == .squat ? 0.9 : 0.75

        var d = Deductions()
        var wins: [FormWin] = []
        d.add(.goDeeper, min(25, max(0, shallow + 0.1 - depth) * 80), fires: depth < shallow)
        if depth >= deep { wins.append(.goodDepth) }
        if reps.count >= minRepsForDepth {
            d.add(.fading, min(20, max(0, fade - 0.08) * 90), fires: fade >= 0.2)
            d.add(.unevenDepth, min(20, max(0, range - 0.25) * 60), fires: range >= 0.45 && fade < 0.2)
            if range < 0.2 { wins.append(.evenDepth) }
        }
        // Travel time (15→85% of the rep's range), so about 0.6 of the
        // whole lowering: under 0.3 s is a drop, 0.6 s+ is controlled.
        let fast = descent < 0.3
        d.add(.tooFast, fast ? 15 : 0, fires: fast)
        if descent >= 0.6 { wins.append(.controlled) }

        // Knees caving: only with plenty of face-on evidence. The knee and
        // ankle gaps are small in the picture, so one reading is noise; it
        // takes most of a set agreeing to say anything.
        if exercise == .squat {
            let ratios = reps.compactMap(\.extra)
            if ratios.count >= 5, ratios.count * 10 >= reps.count * 7 {
                let caved = ratios.filter { $0 < 0.8 }.count
                let fires = median(ratios) <= 0.65 && caved * 10 >= ratios.count * 7
                d.add(.kneesIn, fires ? 22 : 0, fires: fires)
            }
        }
        return d.report(exercise, reps: reps, wins: wins, at: date)
    }

    // MARK: Jumping jacks

    private static func jacks(_ reps: [RepForm], at date: Date) -> FormReport {
        let reach = median(reps.compactMap(\.depth))
        let spread = median(reps.compactMap(\.extra))
        var d = Deductions()
        var wins: [FormWin] = []
        d.add(.reachHigher, min(25, max(0, 0.75 - reach) * 60), fires: reach < 0.6)
        if reach >= 0.85 { wins.append(.fullReach) }
        d.add(.feetWider, min(20, max(0, 1.7 - spread) * 40), fires: spread < 1.5)
        if spread >= 1.8 { wins.append(.wideJump) }
        if steady(reps) { wins.append(.steadyRhythm) }
        return d.report(.jumpingJack, reps: reps, wins: wins, at: date)
    }

    // MARK: High knees

    private static func knees(_ reps: [RepForm], at date: Date) -> FormReport {
        let lift = median(reps.compactMap(\.depth))
        var d = Deductions()
        var wins: [FormWin] = []
        d.add(.kneesHigher, min(30, max(0, 0.9 - lift) * 100), fires: lift < 0.75)
        if lift >= 0.9 { wins.append(.highKnees) }
        if steady(reps) { wins.append(.steadyRhythm) }
        return d.report(.highKnees, reps: reps, wins: wins, at: date)
    }

    // MARK: Burpees

    private static func burpees(_ reps: [RepForm], at date: Date) -> FormReport {
        // `rest` = how far the shoulders still were from standing height at
        // the top of each rep. Standing straight reads about 0.
        let slump = median(reps.compactMap(\.rest))
        var d = Deductions()
        var wins: [FormWin] = []
        d.add(.standTall, min(25, max(0, slump - 0.03) * 300), fires: slump >= 0.07)
        if slump < 0.04 { wins.append(.standsTall) }
        if reps.count >= minRepsForDepth, steady(reps) { wins.append(.steadyRhythm) }
        return d.report(.burpee, reps: reps, wins: wins, at: date)
    }

    // MARK: Sit-ups

    private static func situps(_ reps: [RepForm], at date: Date) -> FormReport {
        let peaks = reps.compactMap(\.depth)
        let peak = median(peaks)
        let lowering = median(reps.map(\.ascent))
        let fade = thirds(peaks).first - thirds(peaks).last
        var d = Deductions()
        var wins: [FormWin] = []
        d.add(.comeUpHigher, min(25, max(0, 0.8 - peak) * 120), fires: peak < 0.7)
        if peak >= 0.8 { wins.append(.fullRange) }
        d.add(.lowerSlowly, lowering < 0.3 ? 20 : 0, fires: lowering < 0.3)
        if lowering >= 0.6 { wins.append(.controlled) }
        if reps.count >= minRepsForDepth {
            d.add(.fading, min(20, max(0, fade - 0.06) * 120), fires: fade >= 0.15)
        }
        return d.report(.situp, reps: reps, wins: wins, at: date)
    }

    // MARK: Plank

    private static func plank(_ hold: HoldForm, at date: Date) -> FormReport {
        let sag = hold.sagSeconds / hold.total
        let pike = hold.pikeSeconds / hold.total
        var d = Deductions()
        var wins: [FormWin] = []
        d.add(.hipsSagging, min(40, sag * 80), fires: sag >= 0.25)
        d.add(.hipsHigh, min(30, pike * 60), fires: pike >= 0.25)
        let choppy = hold.breaks >= 2 && hold.longest < 0.5 * hold.total
        d.add(.longerHolds, min(20, Double(hold.breaks) * 5), fires: choppy)
        if sag + pike < 0.1 { wins.append(.straightLine) }
        if hold.breaks == 0 { wins.append(.unbroken) }
        return d.report(.plank, reps: [], hold: hold, wins: wins, at: date)
    }

    // MARK: Helpers

    /// Collects each rule's cost; the costliest rule that FIRED is the tip,
    /// while every cost (fired or not) nudges the score.
    private struct Deductions {
        private var total = 0.0
        private var fired: [(FormTip, Double)] = []

        mutating func add(_ tip: FormTip, _ cost: Double, fires: Bool) {
            total += cost
            if fires { fired.append((tip, max(cost, 0.01))) }
        }

        func report(_ exercise: Exercise, reps: [RepForm], hold: HoldForm? = nil,
                    wins: [FormWin], at date: Date) -> FormReport {
            let score = min(100, max(0, Int((100 - total).rounded())))
            let enough = exercise.kind == .hold || reps.count >= FormCoach.minRepsForDepth
            let tip = fired.max { $0.1 < $1.1 }?.0 ?? (enough ? .great : .greatShort)
            return FormReport(date: date, exercise: exercise, reps: reps, hold: hold,
                              score: score, tip: tip, wins: Array(wins.prefix(3)))
        }
    }

    private static func mean(_ xs: [Double]) -> Double {
        xs.isEmpty ? 0 : xs.reduce(0, +) / Double(xs.count)
    }

    private static func median(_ xs: [Double]) -> Double {
        guard !xs.isEmpty else { return 0 }
        let s = xs.sorted()
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }

    /// Largest minus smallest — ignoring the single most extreme rep at
    /// each end once there are five or more, so one odd rep (or one bad
    /// measurement) can't make a whole set read as uneven.
    private static func spread(_ xs: [Double]) -> Double {
        let s = xs.sorted()
        guard s.count >= 2 else { return 0 }
        return s.count >= 5 ? s[s.count - 2] - s[1] : s[s.count - 1] - s[0]
    }

    /// Mean of the first and last thirds (at least one rep each).
    private static func thirds(_ xs: [Double]) -> (first: Double, last: Double) {
        let n = max(1, xs.count / 3)
        return (mean(Array(xs.prefix(n))), mean(Array(xs.suffix(n))))
    }

    /// An even rhythm: rep times vary by less than a quarter of their mean.
    private static func steady(_ reps: [RepForm]) -> Bool {
        let times = reps.dropFirst().map(\.duration)
        guard times.count >= 4 else { return false }
        let m = mean(Array(times))
        guard m > 0 else { return false }
        let variance = times.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Double(times.count)
        return variance.squareRoot() / m < 0.25
    }
}
