import Foundation
import CoreGraphics
// (Localization: titles/nouns go through L() so they follow the app language.)

/// Difficulty presets for the challenge. The tier sets how much of the move
/// the camera demands (depth, range) and suggests an amount; the user can
/// always change the amount.
enum Difficulty: String, Codable, CaseIterable, Identifiable {
    case beginner   // easier / shallower
    case standard
    case advanced   // stricter + more

    var id: String { rawValue }

    var title: String {
        switch self {
        case .beginner: return L("Beginner")
        case .standard: return L("Standard")
        case .advanced: return L("Advanced")
        }
    }

    /// Suggested default number of pushups for this tier (kept for the
    /// onboarding quiz and old call sites; see `Exercise.defaultAmount`).
    var defaultReps: Int { Exercise.pushup.defaultAmount(for: self) }

    /// PUSHUP elbow-angle endpoints (degrees, mean of both arms). TOP must be
    /// reached at or above `top`; BOTTOM at or below `bottom`. A true lockout
    /// is ~170–180°, a true pushup bottom ~90°.
    ///
    /// Field report: "I'm kneeling, I slightly bend my arms and slightly
    /// straighten them, and it counts." The old Standard pair was 140 / 118 —
    /// a 22° wobble of the elbows was a rep. The bottoms are lower now, and
    /// `pushupTravel` below demands the range of a real pushup on top.
    var thresholds: (top: CGFloat, bottom: CGFloat) {
        switch self {
        case .beginner: return (140, 115)
        case .standard: return (145, 108)
        case .advanced: return (150, 102)
        }
    }

    /// What a pushup must do besides reaching the two angles:
    ///   • `drop` — how far the SHOULDERS come down toward the hands, as a
    ///     fraction of their height above the hands at the top. Measured on
    ///     real footage, a chest-to-floor pushup is about 0.50 and a half
    ///     rep about 0.30; bending the elbows a little is under 0.10.
    ///   • `swing` — degrees the elbows must travel within the one rep.
    var pushupTravel: (drop: Double, swing: Double) {
        switch self {
        case .beginner: return (0.22, 40)
        case .standard: return (0.30, 50)
        case .advanced: return (0.36, 60)
        }
    }

    /// 0 = most lenient … 2 = strictest. Indexes the per-exercise tables.
    var level: Int {
        switch self {
        case .beginner: return 0
        case .standard: return 1
        case .advanced: return 2
        }
    }
}

/// The exercise an alarm's challenge requires — Wakeout's "missions".
///
/// Raw values are persisted on `Alarm`, in stats and in form reports; never
/// rename one. Adding a case needs: the catalog entries below, a tracker in
/// `ExerciseTrackers.swift`, a figure in `ExerciseFigure`, a coach in
/// `FormCoach`, and a row in the detection tests.
enum Exercise: String, Codable, CaseIterable, Identifiable {
    case pushup
    case squat
    case jumpingJack
    case plank
    case situp
    case lunge
    case highKnees
    case burpee

    var id: String { rawValue }

    /// Tolerant decoding: an exercise this build doesn't know (data written
    /// by a newer version) falls back to pushups instead of failing the
    /// whole alarm list.
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Exercise(rawValue: raw) ?? .pushup
    }

    // MARK: - Shape of the challenge

    enum Kind { case reps, hold }

    /// Counted reps, or seconds held (which accumulate across breaks).
    var kind: Kind { self == .plank ? .hold : .reps }

    /// How the phone is placed. Floor moves prop it on its side, low;
    /// standing moves lean it upright so the whole body fits.
    enum Placement { case landscape, portrait }

    var placement: Placement {
        switch self {
        case .pushup, .plank, .situp: return .landscape
        case .squat, .jumpingJack, .lunge, .highKnees, .burpee: return .portrait
        }
    }

    // MARK: - Names

    var title: String {
        switch self {
        case .pushup:      return L("Push-ups")
        case .squat:       return L("Squats")
        case .jumpingJack: return L("Jumping jacks")
        case .plank:       return L("Plank")
        case .situp:       return L("Sit-ups")
        case .lunge:       return L("Lunges")
        case .highKnees:   return L("High knees")
        case .burpee:      return L("Burpees")
        }
    }

    /// Lower-case plural for sentences, e.g. "Do 10 push-ups".
    var noun: String {
        switch self {
        case .pushup:      return L("push-ups")
        case .squat:       return L("squats")
        case .jumpingJack: return L("jumping jacks")
        case .plank:       return L("plank")
        case .situp:       return L("sit-ups")
        case .lunge:       return L("lunges")
        case .highKnees:   return L("high knees")
        case .burpee:      return L("burpees")
        }
    }

    var emoji: String {
        switch self {
        case .pushup:      return "💪"
        case .squat:       return "🦵"
        case .jumpingJack: return "⭐️"
        case .plank:       return "🪵"
        case .situp:       return "🔥"
        case .lunge:       return "🚶"
        case .highKnees:   return "🏃"
        case .burpee:      return "🚀"
        }
    }

    /// One playful line for the catalog card.
    var tagline: String {
        switch self {
        case .pushup:      return L("The classic. Chest down, push up.")
        case .squat:       return L("Sit back, stand tall. Legs awake.")
        case .jumpingJack: return L("Arms up, feet wide. Instant energy.")
        case .plank:       return L("Hold the line. Breaks are allowed.")
        case .situp:       return L("Roll up, lower slow. Core on.")
        case .lunge:       return L("Step, dip, stand. One leg at a time.")
        case .highKnees:   return L("Run on the spot. Knees to hips.")
        case .burpee:      return L("Floor to sky. The ultimate wake-up.")
        }
    }

    /// Which part of the day it wakes up — the catalog's grouping, in the
    /// spirit of "wake your body / wake your brain".
    enum Group: String, CaseIterable, Identifiable {
        case strength, cardio, core
        var id: String { rawValue }
        var title: String {
            switch self {
            case .strength: return L("Wake your muscles")
            case .cardio:   return L("Wake your heart")
            case .core:     return L("Wake your core")
            }
        }
        var emoji: String {
            switch self {
            case .strength: return "💪"
            case .cardio:   return "❤️‍🔥"
            case .core:     return "🎯"
            }
        }
    }

    var group: Group {
        switch self {
        case .pushup, .squat, .lunge:            return .strength
        case .jumpingJack, .highKnees, .burpee:  return .cardio
        case .plank, .situp:                     return .core
        }
    }

    // MARK: - Amounts

    /// Suggested amount for a tier: reps, or seconds for a hold.
    func defaultAmount(for difficulty: Difficulty) -> Int {
        let table: [Int]
        switch self {
        case .pushup:      table = [5, 10, 20]
        case .squat:       table = [10, 15, 25]
        case .jumpingJack: table = [15, 25, 40]
        case .plank:       table = [20, 40, 60]
        case .situp:       table = [8, 12, 20]
        case .lunge:       table = [8, 12, 20]
        case .highKnees:   table = [20, 30, 50]
        case .burpee:      table = [3, 6, 10]
        }
        return table[difficulty.level]
    }

    var amountRange: ClosedRange<Int> { kind == .hold ? 10...300 : 1...100 }
    var amountStep: Int { kind == .hold ? 5 : 1 }

    /// "10 pushups" / "40 sec plank".
    func amountText(_ amount: Int) -> String {
        switch kind {
        case .reps: return "\(amount) \(noun)"
        case .hold: return L("%@ plank", Exercise.durationText(amount))
        }
    }

    /// "45 sec" / "1 min" / "1 min 30 sec".
    static func durationText(_ seconds: Int) -> String {
        if seconds < 60 { return L("%d sec", seconds) }
        let m = seconds / 60, s = seconds % 60
        return s == 0 ? L("%d min", m) : L("%d min %d sec", m, s)
    }

    /// "0:42" clock for the hold counter.
    static func clockText(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    /// What the tier demands, for the editor ("deeper", "full range"…).
    func tierDetail(_ difficulty: Difficulty) -> String {
        switch (self, difficulty) {
        case (.pushup, .beginner):      return L("Shallow reps count.")
        case (.pushup, .standard):      return L("Half-depth reps count.")
        case (.pushup, .advanced):      return L("Full lockout and a deep bottom.")
        case (.squat, .beginner):       return L("Quarter squats count.")
        case (.squat, .standard):       return L("Half squats count.")
        case (.squat, .advanced):       return L("Hips down to knee height.")
        case (.jumpingJack, .beginner): return L("Hands above shoulders, a small hop.")
        case (.jumpingJack, .standard): return L("Hands overhead, feet past your shoulders.")
        case (.jumpingJack, .advanced): return L("Full reach and a wide jump on every rep.")
        case (.plank, .beginner):       return L("A loose line counts. Rest when you need to.")
        case (.plank, .standard):       return L("Hold a straight line. The clock pauses when you drop.")
        case (.plank, .advanced):       return L("A strict straight line, or the clock stops.")
        case (.situp, .beginner):       return L("Crunch halfway up.")
        case (.situp, .standard):       return L("Sit most of the way up.")
        case (.situp, .advanced):       return L("All the way up, all the way down.")
        case (.lunge, .beginner):       return L("A small dip counts.")
        case (.lunge, .standard):       return L("Dip halfway down.")
        case (.lunge, .advanced):       return L("Back knee close to the floor.")
        case (.highKnees, .beginner):   return L("A brisk march counts.")
        case (.highKnees, .standard):   return L("Knees most of the way to your hips.")
        case (.highKnees, .advanced):   return L("Knees all the way to hip height.")
        case (.burpee, .beginner):      return L("Hands to the floor, then stand.")
        case (.burpee, .standard):      return L("Down to a plank, then stand tall.")
        case (.burpee, .advanced):      return L("Chest low, then stand all the way up.")
        }
    }

    // MARK: - Setup

    /// One line telling a groggy person where to put the phone.
    var setupLine: String {
        switch self {
        case .pushup:
            return L("Phone on its side on the floor, facing you.")
        case .plank, .situp:
            return L("Phone on its side on the floor. Lie side-on to it.")
        case .squat, .jumpingJack, .lunge, .highKnees, .burpee:
            return L("Stand the phone upright. Step back until you fit.")
        }
    }

    /// How to start, shown under the setup line and while aligning.
    var startLine: String {
        switch self {
        case .pushup:      return L("Get into a plank with straight arms.")
        case .squat:       return L("Stand tall, feet shoulder-width apart.")
        case .jumpingJack: return L("Stand tall, arms by your sides.")
        case .plank:       return L("Get into a plank, body in one straight line.")
        case .situp:       return L("Lie on your back with your knees bent.")
        case .lunge:       return L("Stand tall, feet hip-width apart.")
        case .highKnees:   return L("Stand tall, facing the phone.")
        case .burpee:      return L("Stand tall, facing the phone.")
        }
    }

    /// Three short how-to steps for the catalog's detail page.
    var howTo: [String] {
        switch self {
        case .pushup:
            return [L("Hands under your shoulders, body in one line."),
                    L("Lower your chest until you hear the ding."),
                    L("Push back up until your arms are straight.")]
        case .squat:
            return [L("Feet shoulder-width apart, chest up."),
                    L("Sit back and down, knees tracking over your toes."),
                    L("Drive through your heels to stand all the way up.")]
        case .jumpingJack:
            return [L("Start with feet together, arms by your sides."),
                    L("Jump your feet wide and swing your arms overhead."),
                    L("Jump back to the start. That's one.")]
        case .plank:
            return [L("Elbows or hands under your shoulders."),
                    L("Squeeze your glutes and brace your belly."),
                    L("Keep shoulders, hips and heels in one line.")]
        case .situp:
            return [L("Lie back, knees bent, feet flat."),
                    L("Curl up until your chest is close to your knees."),
                    L("Lower slowly until your shoulders touch down.")]
        case .lunge:
            return [L("Take a big step forward or back."),
                    L("Lower until both knees are bent, torso upright."),
                    L("Push back to standing. Switch legs.")]
        case .highKnees:
            return [L("Run on the spot, staying tall."),
                    L("Drive each knee up toward hip height."),
                    L("Stay light on the balls of your feet.")]
        case .burpee:
            return [L("From standing, drop your hands to the floor."),
                    L("Jump or step your feet back to a plank."),
                    L("Bring your feet in and stand all the way up.")]
        }
    }
}
