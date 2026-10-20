import Foundation
import CoreGraphics

/// Difficulty presets for the challenge.
enum Difficulty: String, Codable, CaseIterable, Identifiable {
    case beginner   // easier / shallower
    case standard
    case advanced   // stricter + more reps

    var id: String { rawValue }

    var title: String {
        switch self {
        case .beginner: return L("Beginner")
        case .standard: return L("Standard")
        case .advanced: return L("Advanced")
        }
    }

    /// Suggested default number of reps for this tier.
    var defaultReps: Int {
        switch self {
        case .beginner: return 5
        case .standard: return 10
        case .advanced: return 20
        }
    }

    /// Elbow-angle endpoints the detector judges reps by (degrees, mean of
    /// both arms). TOP must be reached at or above `top`; BOTTOM at or below
    /// `bottom`. A true lockout is ~170–180°, a true pushup bottom ~90°.
    ///   • Beginner — shallow is fine: arms "mostly straight", chest a
    ///     little way down.
    ///   • Standard — the v4 defaults the detector shipped with.
    ///   • Advanced — near-lockout at the top and a deep bottom.
    var thresholds: (top: CGFloat, bottom: CGFloat) {
        switch self {
        case .beginner: return (135, 122)
        case .standard: return (140, 118)
        case .advanced: return (150, 105)
        }
    }

    /// One-line description of what the tier demands, for the editor.
    var detail: String {
        switch self {
        case .beginner: return L("5 reps · shallow reps count")
        case .standard: return L("10 reps · half-depth pushups")
        case .advanced: return L("20 reps · full lockout, deep bottom")
        }
    }
}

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

    /// How many reps are required to dismiss this alarm.
    var pushupCount: Int

    /// Difficulty tier for the challenge.
    var difficulty: Difficulty

    /// Which exercise the challenge uses (Milestone 9).
    var exercise: Exercise = .pushup

    /// Sound identifier.
    var sound: String = "default"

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
        self.pushupCount = pushupCount ?? difficulty.defaultReps
        self.exercise = exercise
        self.sound = sound
        self.isEnabled = isEnabled
    }

    // Custom decoding so alarms saved before `exercise` existed still load
    // (they default to pushups) — otherwise decoding old data would throw and
    // wipe the user's alarms.
    private enum CodingKeys: String, CodingKey {
        case id, hour, minute, repeatDays, pushupCount, difficulty, exercise, sound, isEnabled, kind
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
    }

    var isBedtime: Bool { kind == .bedtime }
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
