import Foundation

/// A day of the week an alarm can repeat on.
///
/// Raw values match `Calendar`'s `weekday` component (1 = Sunday ... 7 =
/// Saturday) so scheduling is a direct mapping.
enum Weekday: Int, Codable, CaseIterable, Identifiable, Comparable {
    case sunday = 1, monday, tuesday, wednesday, thursday, friday, saturday

    var id: Int { rawValue }

    /// Localized short weekday name ("Sun" / "dom" / "日"), following the
    /// in-app language. `shortWeekdaySymbols` is Sunday-first, matching our
    /// raw values (1 = Sunday).
    var shortLabel: String {
        Self.formatter(for: AppLanguage.current).shortWeekdaySymbols[rawValue - 1]
    }

    /// One-character weekday ("S" / "日" / "र"), for the day dots on the
    /// alarm card. Locale-correct, unlike taking the first letter of
    /// `shortLabel`.
    var veryShortLabel: String {
        Self.formatter(for: AppLanguage.current).veryShortWeekdaySymbols[rawValue - 1]
    }

    /// One formatter per language, built on first use. Keyed on the language
    /// so a language switch simply picks (or builds) a different entry.
    /// Main-thread only, like every caller.
    nonisolated(unsafe) private static var formatterCache: [AppLanguage: DateFormatter] = [:]

    private static func formatter(for language: AppLanguage) -> DateFormatter {
        if let cached = formatterCache[language] { return cached }
        let formatter = DateFormatter()
        formatter.locale = language.locale
        formatterCache[language] = formatter
        return formatter
    }

    static func < (lhs: Weekday, rhs: Weekday) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// What an alarm is FOR. Same engine, same challenge — different mood.
enum AlarmKind: String, Codable {
    /// The morning alarm: loud tone, vibration, "Time to move".
    case wake
    /// The bedtime alarm (Settings → Bedtime pushups): a calm tone at a
    /// gentler volume, no vibration, "Time to wind down". Managed by
    /// Settings, not by the alarm list — there is at most one and it repeats
    /// every day. Like any alarm, each time it rings it spends one of the
    /// free tier's free alarms (see `StoreManager`).
    case bedtime

}

/// A single alarm.
///
/// `Codable` so it can be persisted, `Identifiable` for SwiftUI lists.
struct Alarm: Identifiable, Codable, Equatable {
    var id: UUID = UUID()

    /// Wake-up (the default) or bedtime.
    var kind: AlarmKind = .wake

    /// Hour of day, 0...23.
    var hour: Int
    /// Minute of hour, 0...59.
    var minute: Int

    /// Days this alarm repeats. Empty == fires once at the next occurrence.
    var repeatDays: Set<Weekday> = []

    /// How much of the exercise dismisses this alarm: reps, or seconds for
    /// a hold. (Named for the pushup-only days; the stored key is kept so
    /// existing alarms load unchanged. New code reads `amount`.)
    var pushupCount: Int

    /// Difficulty tier for the challenge.
    var difficulty: Difficulty

    /// Which exercise the challenge uses (Milestone 9).
    var exercise: Exercise = .pushup

    /// Sound identifier.
    var sound: String = "default"

    /// Optional name shown on the alarm card ("🐥 Wake up early"). Empty = none.
    var label: String = ""

    /// Gentle wake-up: the in-app ring fades in from quiet to full over this
    /// many seconds. 0 = off (full volume from the first beat).
    var gentleWakeSeconds: Int = 0

    /// Surprise me: a different exercise is picked every time the alarm
    /// rings (at the alarm's difficulty, with that exercise's usual amount).
    var surprise: Bool = false

    /// Wake-up check: this many minutes after the challenge is done the app
    /// asks "Still up?". No answer in time and the alarm rings again.
    /// 0 = off.
    var wakeCheckMinutes: Int = 0

    /// A quick alarm ("wake me in 20 minutes"): a throwaway one-off that
    /// doesn't count toward the free tier's alarm slot and deletes itself
    /// once it has rung.
    var isQuick: Bool = false

    /// Whether the alarm is active / scheduled.
    var isEnabled: Bool = true

    init(hour: Int,
         minute: Int,
         repeatDays: Set<Weekday> = [],
         difficulty: Difficulty = .standard,
         pushupCount: Int? = nil,
         exercise: Exercise = .pushup,
         sound: String = "default",
         isEnabled: Bool = true,
         kind: AlarmKind = .wake) {
        self.kind = kind
        self.hour = hour
        self.minute = minute
        self.repeatDays = repeatDays
        self.difficulty = difficulty
        self.pushupCount = pushupCount ?? exercise.defaultAmount(for: difficulty)
        self.exercise = exercise
        self.sound = sound
        self.isEnabled = isEnabled
    }

    // Custom decoding so alarms saved before `exercise` existed still load
    // (they default to pushups) — otherwise decoding old data would throw and
    // wipe the user's alarms.
    private enum CodingKeys: String, CodingKey {
        case id, hour, minute, repeatDays, pushupCount, difficulty, exercise, sound, isEnabled, kind, label, gentleWakeSeconds, surprise, wakeCheckMinutes, isQuick
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        hour = try c.decode(Int.self, forKey: .hour)
        minute = try c.decode(Int.self, forKey: .minute)
        repeatDays = try c.decodeIfPresent(Set<Weekday>.self, forKey: .repeatDays) ?? []
        pushupCount = try c.decode(Int.self, forKey: .pushupCount)
        difficulty = try c.decodeIfPresent(Difficulty.self, forKey: .difficulty) ?? .standard
        exercise = try c.decodeIfPresent(Exercise.self, forKey: .exercise) ?? .pushup
        sound = try c.decodeIfPresent(String.self, forKey: .sound) ?? "default"
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        kind = try c.decodeIfPresent(AlarmKind.self, forKey: .kind) ?? .wake
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? ""
        gentleWakeSeconds = try c.decodeIfPresent(Int.self, forKey: .gentleWakeSeconds) ?? 0
        surprise = try c.decodeIfPresent(Bool.self, forKey: .surprise) ?? false
        wakeCheckMinutes = try c.decodeIfPresent(Int.self, forKey: .wakeCheckMinutes) ?? 0
        isQuick = try c.decodeIfPresent(Bool.self, forKey: .isQuick) ?? false
    }

    var isBedtime: Bool { kind == .bedtime }

    /// Reps, or seconds for a hold.
    var amount: Int {
        get { pushupCount }
        set { pushupCount = newValue }
    }

    /// "10 pushups" / "40 sec plank" / "Surprise me".
    var challengeText: String {
        surprise ? L("Surprise me") : exercise.amountText(amount)
    }

    /// The alarm as it should be challenged RIGHT NOW: a "Surprise me"
    /// alarm gets an exercise drawn from `pool` (never the same one twice in
    /// a row, when there is a choice) with that exercise's usual amount for
    /// the alarm's difficulty. Any other alarm is returned unchanged.
    func resolvedForRing(pool: [Exercise], avoiding last: Exercise? = nil) -> Alarm {
        guard surprise else { return self }
        var choices = pool.filter { $0 != last }
        if choices.isEmpty { choices = pool }
        guard let pick = choices.randomElement() else { return self }
        var copy = self
        copy.exercise = pick
        copy.pushupCount = pick.defaultAmount(for: difficulty)
        return copy
    }
}

extension Alarm {
    /// A human-friendly "7:05 AM"-style string for the alarm's time.
    var displayTime: String {
        var components = DateComponents()
        components.hour = hour
        components.minute = minute
        let date = Calendar.current.date(from: components) ?? Date()
        return Self.timeFormatter(for: AppLanguage.current).string(from: date)
    }

    /// One time formatter per language, built on first use (see
    /// `Weekday.formatterCache`). Main-thread only, like every caller.
    nonisolated(unsafe) private static var timeFormatterCache: [AppLanguage: DateFormatter] = [:]

    private static func timeFormatter(for language: AppLanguage) -> DateFormatter {
        if let cached = timeFormatterCache[language] { return cached }
        let formatter = DateFormatter()
        formatter.locale = language.locale
        // "jmm" resolves to 12h or 24h as the locale prefers.
        formatter.setLocalizedDateFormatFromTemplate("jmm")
        timeFormatterCache[language] = formatter
        return formatter
    }

    /// Next occurrence after `reference`, honoring repeat days: a one-off
    /// fires at the next matching time of day; a repeating alarm at the
    /// soonest of its weekdays. Shared by the engine (missed-fire records,
    /// widget) and the AlarmKit scheduler (one-off registrations).
    func nextFireDate(after reference: Date = Date()) -> Date? {
        let cal = Calendar.current
        if repeatDays.isEmpty {
            var comps = DateComponents()
            comps.hour = hour
            comps.minute = minute
            return cal.nextDate(after: reference, matching: comps, matchingPolicy: .nextTime)
        }
        return repeatDays.compactMap { day -> Date? in
            var comps = DateComponents()
            comps.weekday = day.rawValue
            comps.hour = hour
            comps.minute = minute
            return cal.nextDate(after: reference, matching: comps, matchingPolicy: .nextTime)
        }.min()
    }

    /// "Once", "Every day", "Weekdays", or a compact list like "Mon Wed Fri".
    var repeatSummary: String {
        if repeatDays.isEmpty { return L("Once") }
        if repeatDays.count == 7 { return L("Every day") }
        let weekdays: Set<Weekday> = [.monday, .tuesday, .wednesday, .thursday, .friday]
        if repeatDays == weekdays { return L("Weekdays") }
        return repeatDays.sorted().map(\.shortLabel).joined(separator: " ")
    }
}
