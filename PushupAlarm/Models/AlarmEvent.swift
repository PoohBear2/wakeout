import Foundation

/// One occurrence of an alarm going off (Milestone 5 stats).
///
/// A record is created when an alarm *fires* (the challenge is first presented),
/// and closed when the pushups are *completed*. That lets us measure both how
/// many alarms you actually finished (completion rate) and how many pushups you
/// did per day (from `repsDone` on completed records).
struct AlarmEvent: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var alarmID: UUID
    /// When the alarm rang.
    var firedAt: Date
    /// When the pushups were finished, or nil if never completed.
    var completedAt: Date?
    /// How many pushups were actually done (the alarm's required count on
    /// completion; 0 while open / if never completed).
    var repsDone: Int = 0
    /// Which exercise this was. Nil on records from before other exercises
    /// existed — those were all pushups. For a hold, `repsDone` is seconds.
    var exercise: Exercise? = nil

    var resolvedExercise: Exercise { exercise ?? .pushup }

    var isCompleted: Bool { completedAt != nil }

    /// The day this event belongs to (for daily/streak grouping) — the
    /// completion day if completed, else the fire day.
    var day: Date {
        Calendar.current.startOfDay(for: completedAt ?? firedAt)
    }
}
