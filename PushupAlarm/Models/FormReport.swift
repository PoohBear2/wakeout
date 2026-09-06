import Foundation

// MARK: - Per-rep sample

/// What the detector measured on ONE pushup (Milestone 12: form feedback).
///
/// Everything here is a *relative* measurement. The camera is head-on, so
/// every elbow angle is a foreshortened projection that depends on where the
/// phone is propped — a true 90° bottom can read anywhere from ~95° to ~125°.
/// The analyzer therefore never judges absolute depth; it compares reps
/// against each other within the same session (same phone, same spot).
struct RepForm: Codable, Identifiable, Equatable {
    /// 1-based rep number within the session.
    var index: Int
    /// Smallest mean elbow angle reached on this rep (degrees). Smaller = deeper.
    var bottomAngle: Double
    /// Mean (left − right) elbow angle near the bottom, degrees. Positive = the
    /// left arm stayed straighter (bent less) than the right.
    var bottomAsymmetry: Double
    /// Largest mean elbow angle held at the top after this rep (degrees).
    var lockoutAngle: Double
    /// Seconds from the previous top to this rep's bottom.
    var descent: Double
    /// Seconds from the bottom back to the top.
    var ascent: Double

    var id: Int { index }
    var duration: Double { descent + ascent }
}

// MARK: - Report

/// The single most useful thing to tell the user about their last session.
/// Stored as a raw value so the text can be localized at display time.
enum FormTip: String, Codable, CaseIterable {
    case great
    /// Depth varied — whether it faded late or wobbled throughout.
    case unevenDepth
    case tooFast
    case leftArmShallow
    case rightArmShallow
    case lockout
    /// Clean rep(s), but too few to judge depth consistency.
    case greatShort

    /// One or two short sentences. Written for someone who just woke up.
    var message: String {
        switch self {
        case .great:
            return L("Great form. Same depth every rep, steady pace, both arms even.")
        case .unevenDepth:
            return L("Some reps were shallower than others. Go to the same depth on every rep.")
        case .tooFast:
            return L("Too fast. Take about two seconds to lower yourself on each rep.")
        case .leftArmShallow:
            return L("Your left arm bends less than your right. Bend both arms the same amount.")
        case .rightArmShallow:
            return L("Your right arm bends less than your left. Bend both arms the same amount.")
        case .lockout:
            return L("Your arms never fully straightened. Push all the way up until your arms are straight.")
        case .greatShort:
            return L("Clean reps. Steady pace, even arms, arms straight at the top. Do 3 or more reps to get depth feedback too.")
        }
    }

    /// 2–4 words for the glance tile on the alarm list.
    var shortLabel: String {
        switch self {
        case .great:             return L("Great form")
        case .greatShort:        return L("Clean reps")
        case .unevenDepth:       return L("Same depth every rep")
        case .tooFast:           return L("Slow down")
        case .leftArmShallow:    return L("Bend left arm more")
        case .rightArmShallow:   return L("Bend right arm more")
        case .lockout:           return L("Straighten arms at top")
        }
    }
}

/// The form feedback for one completed (or abandoned) session. Shown on the
/// alarm list as the third card, Pro only.
struct FormReport: Codable, Equatable {
    var date: Date
    var reps: [RepForm]
    /// 0–100. Always set for one or more reps (kept optional for stored
    /// reports from before every session was rated).
    var score: Int?
    var tip: FormTip

    // The per-session aggregates (depth range, fatigue drop, tempo, asymmetry,
    // lockout) are intermediate values of `FormAnalyzer` only; they fold into
    // `score` and `tip` and are not stored. Older persisted reports that still
    // carry those keys decode fine — synthesized Codable ignores extra keys.

    var repCount: Int { reps.count }

    /// One short, always-encouraging word for the session.
    var grade: String {
        guard let score else { return L("Done") }
        return Self.gradeWord(for: score)
    }

    /// Score thresholds — the ONE place they live. Used for the grade word,
    /// the card's tint and the calendar legend, so a score can never read
    /// "Good" in one place and colour as "below Good" in another.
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

// MARK: - Analyzer

/// Turns per-rep samples into a `FormReport`. Pure and deterministic — no
/// model, no network. Every rule is relative to the user's own reps in the
/// same session, which is the only comparison the front-facing camera can
/// make honestly (see `RepForm`).
enum FormAnalyzer {
    // Tuning. Angles in degrees, times in seconds.

    /// Depth rules (fade, consistency) compare reps against each other, so
    /// they need at least this many. Tempo, balance and lockout are per-rep
    /// and apply from the very first pushup.
    static let minRepsForDepth = 3
    /// Depth spread (shallowest − deepest) that starts costing points.
    static let depthRangeFree = 10.0
    /// Depth spread that reads as "inconsistent".
    static let depthRangeBad = 25.0
    /// Last-third vs first-third shallowing that reads as fatigue.
    static let fatigueBad = 10.0
    /// Mean descent faster than this is bouncing, not lowering.
    static let descentFast = 0.6
    /// …or a whole rep faster than this.
    static let repFast = 1.2
    /// Left/right bottom difference that reads as uneven.
    static let asymmetryBad = 15.0
    /// Asymmetry that starts costing points.
    static let asymmetryFree = 8.0
    /// Mean lockout below this means the arms never straightened at the top.
    static let lockoutBad = 152.0

    static func analyze(reps: [RepForm], at date: Date = Date()) -> FormReport? {
        guard !reps.isEmpty else { return nil }

        let bottoms = reps.map(\.bottomAngle)
        let depthRange = (bottoms.max() ?? 0) - (bottoms.min() ?? 0)
        let avgDescent = mean(reps.map(\.descent))
        let avgRepTime = mean(reps.map(\.duration))
        let asymmetry = mean(reps.map(\.bottomAsymmetry))
        let avgLockout = mean(reps.map(\.lockoutAngle))

        // Fatigue: compare the first and last thirds (at least one rep each).
        let third = max(1, reps.count / 3)
        let firstThird = mean(Array(bottoms.prefix(third)))
        let lastThird = mean(Array(bottoms.suffix(third)))
        let fatigueDrop = lastThird - firstThird

        // Each rule yields a deduction; the biggest one becomes the headline.
        var deductions: [(FormTip, Double)] = []

        // Depth rules only make sense with enough reps to compare.
        var fatigueCost = 0.0, spreadCost = 0.0
        if reps.count >= minRepsForDepth {
            // A late fade and a rep-to-rep wobble are both "uneven depth" to
            // the user; they're scored separately (a clean fade isn't charged
            // twice) but share one tip.
            fatigueCost = min(25, max(0, fatigueDrop - 4) * 2.0)
            spreadCost = min(25, max(0, depthRange - max(depthRangeFree, fatigueDrop)) * 1.2)
            if fatigueDrop >= fatigueBad || depthRange >= depthRangeBad {
                deductions.append((.unevenDepth, fatigueCost + spreadCost))
            }
        }

        let fast = avgDescent < descentFast || avgRepTime < repFast
        let tempoCost = fast ? 20.0 : 0
        if fast { deductions.append((.tooFast, tempoCost)) }

        let asymCost = min(20, max(0, abs(asymmetry) - asymmetryFree) * 2.0)
        if abs(asymmetry) >= asymmetryBad {
            // Positive asymmetry = left elbow angle larger = left arm bent LESS.
            deductions.append((asymmetry > 0 ? .leftArmShallow : .rightArmShallow, asymCost))
        }

        let lockoutCost = min(15, max(0, lockoutBad + 8 - avgLockout) * 1.5)
        if avgLockout < lockoutBad { deductions.append((.lockout, lockoutCost)) }

        // Score subtracts every cost, whether or not its rule fired hard
        // enough to become a tip, so "almost" issues still nudge the number.
        let total = fatigueCost + spreadCost + tempoCost + asymCost + lockoutCost
        let score = Int((100 - total).rounded()).clamped(to: 0...100)

        let tip = deductions.max { $0.1 < $1.1 }?.0
            ?? (reps.count >= minRepsForDepth ? .great : .greatShort)

        return FormReport(date: date, reps: reps, score: score, tip: tip)
    }

    private static func mean(_ xs: [Double]) -> Double {
        xs.isEmpty ? 0 : xs.reduce(0, +) / Double(xs.count)
    }
}

private extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
