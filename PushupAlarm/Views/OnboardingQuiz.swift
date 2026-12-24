import SwiftUI

/// What onboarding learns about the user, persisted so nothing is asked
/// twice: the goal drives what onboarding recommends, the "your plan"
/// screen and the paywall headline; the wake time and the rest of the alarm
/// (`OnboardingPlan`) become the first alarm once the user is in the app.
enum OnboardingQuiz {
    enum Goal: String, CaseIterable, Identifiable {
        case stopSnoozing, getFit, consistency, energy
        var id: String { rawValue }

        var title: String {
            switch self {
            case .stopSnoozing: return L("Stop hitting snooze")
            case .getFit:       return L("Get stronger")
            case .consistency:  return L("Wake up at the same time every day")
            case .energy:       return L("Start the day with energy")
            }
        }
        var emoji: String {
            switch self {
            case .stopSnoozing: return "😴"
            case .getFit:       return "💪"
            case .consistency:  return "📅"
            case .energy:       return "⚡️"
            }
        }
        /// What this alarm does about it.
        var promise: String {
            switch self {
            case .stopSnoozing: return L("There is no snooze button to press.")
            case .getFit:       return L("15 push-ups a morning is 5,460 a year.")   // 15 × 7 × 52
            case .consistency:  return L("One alarm, and you're up. Every single day.")
            case .energy:       return L("On your feet and moving in the first minute.")
            }
        }
        /// The paywall headline tailored to the goal.
        var paywallHeadline: String {
            switch self {
            case .stopSnoozing: return L("Your snooze-proof plan is ready")
            case .getFit:       return L("Your get-stronger plan is ready")
            case .consistency:  return L("Your same-time-every-day plan is ready")
            case .energy:       return L("Your high-energy-morning plan is ready")
            }
        }
        /// The workout onboarding pre-selects (and marks "For you").
        var recommendedExercise: Exercise {
            switch self {
            case .stopSnoozing: return .squat        // on your feet, out of bed
            case .getFit:       return .pushup
            case .consistency:  return .pushup
            case .energy:       return .jumpingJack
            }
        }
        /// The tier onboarding starts the amount at.
        var recommendedDifficulty: Difficulty {
            switch self {
            case .stopSnoozing, .consistency: return .beginner   // easy to keep doing
            case .getFit, .energy:            return .standard
            }
        }
        /// Suggested pushups for the first alarm.
        var suggestedReps: Int {
            switch self {
            case .stopSnoozing: return 8
            case .getFit:       return 15
            case .consistency:  return 10
            case .energy:       return 10
            }
        }
    }

    enum Snoozes: Int, CaseIterable, Identifiable {
        case never = 0, once = 1, few = 3, many = 6
        var id: Int { rawValue }
        var title: String {
            switch self {
            case .never: return L("Never")
            case .once: return L("Once")
            case .few:  return L("2–4 times")
            case .many: return L("5+ (every morning is a battle)")
            }
        }
        /// What that adds up to each morning.
        var cost: String {
            self == .never ? L("Let's keep it that way.") : L("%d min lost every morning", rawValue * OnboardingQuiz.snoozeMinutes)
        }
        var emoji: String {
            switch self {
            case .never: return "😌"
            case .once: return "🙂"
            case .few:  return "😴"
            case .many: return "🥊"
            }
        }
    }

    // MARK: - What snoozing costs (arithmetic on the user's own answers)

    /// One snooze, in minutes: the iPhone Clock's snooze length. The screens
    /// that use the sums below say "9 min" next to them, so the user can see
    /// exactly what was multiplied.
    static let snoozeMinutes = 9

    /// Minutes a week spent snoozing: snoozes a morning × 9 × alarm mornings.
    static func snoozeMinutesPerWeek(_ snoozes: Snoozes, mornings: Int) -> Int {
        snoozes.rawValue * snoozeMinutes * max(0, mornings)
    }

    /// The same over 52 weeks, in whole hours.
    static func snoozeHoursPerYear(_ snoozes: Snoozes, mornings: Int) -> Int {
        Int((Double(snoozeMinutesPerWeek(snoozes, mornings: mornings)) * 52 / 60).rounded())
    }

    static var goal: Goal? {
        UserDefaults.standard.string(forKey: AppSettings.quizGoal).flatMap(Goal.init(rawValue:))
    }
    static var snoozes: Snoozes? {
        guard UserDefaults.standard.object(forKey: AppSettings.quizSnoozes) != nil else { return nil }
        return Snoozes(rawValue: UserDefaults.standard.integer(forKey: AppSettings.quizSnoozes))
    }
    /// (hour, minute) the user said they want to be up, if they answered.
    static var wakeTime: (hour: Int, minute: Int)? {
        let d = UserDefaults.standard
        guard d.object(forKey: AppSettings.quizWakeHour) != nil else { return nil }
        return (d.integer(forKey: AppSettings.quizWakeHour), d.integer(forKey: AppSettings.quizWakeMinute))
    }
    /// "6:30 AM" in the current locale, or nil.
    static var wakeTimeText: String? {
        guard let t = wakeTime,
              let date = Calendar.current.date(from: DateComponents(hour: t.hour, minute: t.minute)) else { return nil }
        return date.formatted(date: .omitted, time: .shortened)
    }

    /// Saved the moment each is answered, so the paywall and the alarm
    /// editor can read them back.
    static func saveGoal(_ goal: Goal) {
        UserDefaults.standard.set(goal.rawValue, forKey: AppSettings.quizGoal)
    }

    static func saveSnoozes(_ snoozes: Snoozes) {
        UserDefaults.standard.set(snoozes.rawValue, forKey: AppSettings.quizSnoozes)
    }

    static func saveWake(_ wake: Date) {
        let d = UserDefaults.standard
        let c = Calendar.current.dateComponents([.hour, .minute], from: wake)
        d.set(c.hour ?? 7, forKey: AppSettings.quizWakeHour)
        d.set(c.minute ?? 0, forKey: AppSettings.quizWakeMinute)
    }
}

/// The alarm onboarding put together from the user's answers.
///
/// Saved when onboarding ends and turned into a real alarm the first time
/// the user is INSIDE the app (`ContentView`), i.e. once they have an
/// entitlement — not before: with a hard paywall, someone who never pays
/// must not be left with a working alarm in an app they cannot open. Until
/// then it personalises the paywall ("Up at 6:30 with 15 push-ups").
struct OnboardingPlan: Equatable {
    var hour: Int
    var minute: Int
    var repeatDays: Set<Weekday>
    var exercise: Exercise
    var difficulty: Difficulty
    var amount: Int
    var soundID: String
    private enum Key {
        static let days = "onboarding.plan.days"
        static let exercise = "onboarding.plan.exercise"
        static let difficulty = "onboarding.plan.difficulty"
        static let amount = "onboarding.plan.amount"
        static let sound = "onboarding.plan.sound"
        static let pending = "onboarding.plan.pending"
    }

    /// The saved plan, whether or not its alarm has been made yet.
    static var saved: OnboardingPlan? {
        let d = UserDefaults.standard
        guard let wake = OnboardingQuiz.wakeTime,
              let exercise = d.string(forKey: Key.exercise).flatMap(Exercise.init(rawValue:)) else { return nil }
        let days = (d.array(forKey: Key.days) as? [Int])?.compactMap(Weekday.init(rawValue:))
        return OnboardingPlan(
            hour: wake.hour, minute: wake.minute,
            repeatDays: days.map(Set.init) ?? Set(Weekday.allCases), exercise: exercise,
            difficulty: d.string(forKey: Key.difficulty).flatMap(Difficulty.init(rawValue:)) ?? .standard,
            amount: d.integer(forKey: Key.amount),
            soundID: d.string(forKey: Key.sound) ?? AlarmSound.default.id)
    }

    /// The plan whose alarm still has to be made, if any.
    static var pending: OnboardingPlan? {
        UserDefaults.standard.bool(forKey: Key.pending) ? saved : nil
    }

    func save() {
        let d = UserDefaults.standard
        d.set(hour, forKey: AppSettings.quizWakeHour)
        d.set(minute, forKey: AppSettings.quizWakeMinute)
        d.set(repeatDays.map(\.rawValue).sorted(), forKey: Key.days)
        d.set(exercise.rawValue, forKey: Key.exercise)
        d.set(difficulty.rawValue, forKey: Key.difficulty)
        d.set(amount, forKey: Key.amount)
        d.set(soundID, forKey: Key.sound)
        d.set(true, forKey: Key.pending)
    }

    static func clearPending() {
        UserDefaults.standard.removeObject(forKey: Key.pending)
    }

    /// The alarm the plan describes, switched on.
    var alarm: Alarm {
        Alarm(hour: hour, minute: minute,
              repeatDays: repeatDays,
              difficulty: difficulty,
              pushupCount: amount,
              exercise: exercise,
              sound: soundID)
    }

    /// "6:30 AM" in the app's language.
    var timeText: String { alarm.displayTime }
    /// "15 push-ups" / "45 sec plank".
    var challengeText: String { exercise.amountText(amount) }
    /// "Every day" / "Weekdays" / "Mon Wed Fri".
    var daysText: String { alarm.repeatSummary }
    var soundName: String { AlarmSound.resolve(soundID).displayName }

    /// "Your 6:30 AM alarm, 15 push-ups, Classic, is ready" — the plan
    /// screen's and the paywall's line.
    var readyLine: String {
        L("Your %@ alarm, %@, %@, is ready", timeText, challengeText, soundName)
    }

    /// Hours a year this alarm takes back from snooze, by the user's own
    /// answer (0 if they don't snooze, or never said).
    var snoozeHoursPerYear: Int {
        guard let snoozes = OnboardingQuiz.snoozes else { return 0 }
        return OnboardingQuiz.snoozeHoursPerYear(snoozes, mornings: repeatDays.count)
    }
}
