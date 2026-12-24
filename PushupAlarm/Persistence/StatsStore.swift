import Foundation
import Combine

/// One day's pushup total, for the trend chart. A named type (not a tuple) so
/// Swift Charts can key on `id`.
struct DayTotal: Identifiable {
    let date: Date
    let pushups: Int
    var id: Date { date }
}

/// Records alarm fires/completions and derives the stats shown on the Stats
/// screen (Milestone 5): completion rate, total pushups, current/best streak,
/// and per-day pushup totals for the chart + calendar heatmap.
///
/// Persistence mirrors `AlarmStore`: `UserDefaults` + `Codable`, hidden behind
/// this type so it can be swapped later.
@MainActor
final class StatsStore: ObservableObject {
    /// The app's one stats store (see `AlarmStore.shared`).
    static let shared = StatsStore()

    @Published private(set) var events: [AlarmEvent] = [] {
        didSet { derived = nil }
    }
    /// Form feedback per session (Milestone 12), oldest → newest. The alarm
    /// list shows the latest; the calendar colors each day by form.
    @Published private(set) var formReports: [FormReport] = []

    var lastFormReport: FormReport? { formReports.last }

    /// The newest report for each exercise that has one, newest first — the
    /// Coach tab's cards.
    var latestReportPerExercise: [FormReport] {
        var seen = Set<Exercise>()
        var out: [FormReport] = []
        for report in formReports.reversed() where !seen.contains(report.exercise) {
            seen.insert(report.exercise)
            out.append(report)
        }
        return out
    }

    /// Every report for one exercise, oldest → newest (score trend).
    func reports(for exercise: Exercise) -> [FormReport] {
        formReports.filter { $0.exercise == exercise }
    }

    private let defaults: UserDefaults
    private let storageKey = "stats.events.v1"
    /// Id of the currently-open (fired, not yet completed) event. Persisted so a
    /// completion after an app relaunch still closes the right record.
    private let openKey = "stats.openEvent.v1"
    private let formKey = "stats.lastForm.v1"          // legacy single report
    private let formHistoryKey = "stats.formReports.v1"
    /// Form reports are kept for the last 12 months (this month plus the 11
    /// before it); older ones are pruned on save and on load.
    private let formHistoryMonths = 12

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        load()
    }

    // MARK: - Recording

    /// Log that an alarm fired. No-op if there's already an open event for the
    /// SAME alarm on the SAME calendar day (a reloop / relaunch re-presenting
    /// the same occurrence must not double-count). An open event for a
    /// different alarm or day is stale — it is abandoned (left uncompleted, so
    /// it counts as missed) and the new fire is recorded.
    func logFire(alarmID: UUID, at date: Date = Date()) {
        if let openID = openEventID,
           let open = events.first(where: { $0.id == openID }) {
            if open.alarmID == alarmID,
               Calendar.current.isDate(open.firedAt, inSameDayAs: date) {
                return
            }
            openEventID = nil
        }
        let event = AlarmEvent(alarmID: alarmID, firedAt: date)
        events.append(event)
        openEventID = event.id
        save()
    }

    /// Give up on the open event without completing it (grace exit): it stays
    /// in the log as a missed fire, and a later fire starts a fresh record.
    func abandonOpenEvent() {
        openEventID = nil
        save()
    }

    /// Log that the current alarm's pushups were completed. Closes the open event.
    func logCompletion(reps: Int, exercise: Exercise = .pushup, at date: Date = Date()) {
        guard let id = openEventID, let idx = events.firstIndex(where: { $0.id == id }) else { return }
        events[idx].completedAt = date
        events[idx].repsDone = reps
        events[idx].exercise = exercise
        openEventID = nil
        save()
    }

    /// Sentinel `alarmID` for free workouts (started from the alarm list's
    /// workout button, no alarm ringing). They count toward pushup totals,
    /// days completed and the streak exactly like alarm sessions, but are
    /// left out of the completion rate (nothing "fired", so nothing to miss).
    nonisolated static let freeWorkoutID = UUID(uuidString: "00000000-0000-0000-0000-00000000F4EE")!

    /// Log a finished free workout as an already-completed session. Never
    /// touches the open (ringing) alarm event.
    func logFreeWorkout(reps: Int, exercise: Exercise = .pushup, at date: Date = Date()) {
        guard reps > 0 else { return }
        var event = AlarmEvent(alarmID: Self.freeWorkoutID, firedAt: date)
        event.completedAt = date
        event.repsDone = reps
        event.exercise = exercise
        events.append(event)
        save()
    }

    /// Store the form report for the session that just ended.
    func saveFormReport(_ report: FormReport) {
        formReports.append(report)
        pruneFormReports()
        do {
            defaults.set(try JSONEncoder().encode(formReports), forKey: formHistoryKey)
        } catch {
        }
    }

    /// Drop reports older than the retention window.
    private func pruneFormReports() {
        let cal = Calendar.current
        guard let thisMonth = cal.date(from: cal.dateComponents([.year, .month], from: Date())),
              let cutoff = cal.date(byAdding: .month, value: -(formHistoryMonths - 1), to: thisMonth)
        else { return }
        formReports.removeAll { $0.date < cutoff }
    }

    /// Average form score per calendar day (keyed by start-of-day). Days with
    /// only unscored sessions are omitted.
    func dailyFormScore() -> [Date: Int] {
        var sums: [Date: (total: Int, n: Int)] = [:]
        for report in formReports {
            guard let score = report.score else { continue }
            let day = Calendar.current.startOfDay(for: report.date)
            let cur = sums[day] ?? (0, 0)
            sums[day] = (cur.total + score, cur.n + 1)
        }
        return sums.mapValues { $0.total / max(1, $0.n) }
    }

    private var openEventID: UUID? {
        get { defaults.string(forKey: openKey).flatMap(UUID.init(uuidString:)) }
        set {
            if let newValue { defaults.set(newValue.uuidString, forKey: openKey) }
            else { defaults.removeObject(forKey: openKey) }
        }
    }

    // MARK: - Derived stats

    /// Everything the Stats screen, the alarm list header, the widget bridge
    /// and the share card read — computed ONCE per change to `events` and
    /// memoized. Views read these several times per render (streak value +
    /// its plural, chart + heatmap, header tiles), and each used to be a
    /// fresh O(n) pass over the whole event log.
    private struct Derived {
        let completedEvents: [AlarmEvent]
        /// Reps across every rep exercise (holds are counted in seconds,
        /// separately).
        let totalPushups: Int
        let totalHoldSeconds: Int
        let perExercise: [Exercise: Int]
        let completionRate: Double
        let dailyPushups: [Date: Int]
        let currentStreak: Int
        let bestStreak: Int
        /// `currentStreak` depends on what "today" is; recompute after midnight.
        let day: Date
    }

    private var derived: Derived?

    private var stats: Derived {
        let today = Calendar.current.startOfDay(for: Date())
        if let derived, derived.day == today { return derived }
        let completed = events.filter(\.isCompleted)
        // Completion rate is about ALARMS: free workouts never "fire", so
        // they're excluded from both sides of the ratio.
        let alarmEvents = events.filter { $0.alarmID != Self.freeWorkoutID }
        let alarmCompleted = alarmEvents.reduce(0) { $0 + ($1.isCompleted ? 1 : 0) }
        var totals: [Date: Int] = [:]
        var perExercise: [Exercise: Int] = [:]
        for event in completed {
            // The daily figure is "work done": reps, plus a hold's or a
            // dance's seconds. A game's points or a found item count as a
            // short set, so the day shows as done without inflating it.
            totals[event.day, default: 0] += event.resolvedExercise.workDone(event.repsDone)
            perExercise[event.resolvedExercise, default: 0] += event.repsDone
        }
        let days = Set(totals.keys)
        let reps = perExercise.filter { $0.key.kind == .reps && !$0.key.isGame }.values.reduce(0, +)
        let held = perExercise.filter { $0.key.kind == .hold && !$0.key.isGame }.values.reduce(0, +)
        let d = Derived(
            completedEvents: completed,
            totalPushups: reps,
            totalHoldSeconds: held,
            perExercise: perExercise,
            completionRate: alarmEvents.isEmpty ? 0 : Double(alarmCompleted) / Double(alarmEvents.count),
            dailyPushups: totals,
            currentStreak: Self.currentStreak(days: days),
            bestStreak: Self.bestStreak(days: days),
            day: today)
        derived = d
        return d
    }

    var completedEvents: [AlarmEvent] { stats.completedEvents }

    /// All-time reps across every rep exercise.
    var totalPushups: Int { stats.totalPushups }
    var totalReps: Int { stats.totalPushups }
    /// All-time seconds held (plank).
    var totalHoldSeconds: Int { stats.totalHoldSeconds }
    /// All-time amount per exercise (reps, or seconds for a hold).
    var totalsByExercise: [Exercise: Int] { stats.perExercise }

    /// Completed ÷ fired alarms, in 0...1 (free workouts excluded). Zero when
    /// nothing has fired yet.
    var completionRate: Double { stats.completionRate }

    /// Total pushups done per calendar day (keyed by start-of-day).
    func dailyPushups() -> [Date: Int] { stats.dailyPushups }

    /// Consecutive days (ending today or yesterday) with at least one completion.
    var currentStreak: Int { stats.currentStreak }

    /// Longest run of consecutive completed days ever.
    var bestStreak: Int { stats.bestStreak }

    private static func currentStreak(days: Set<Date>) -> Int {
        let cal = Calendar.current
        guard !days.isEmpty else { return 0 }
        var cursor = cal.startOfDay(for: Date())
        if !days.contains(cursor) {
            // Allow the streak to still be "alive" if you finished yesterday but
            // haven't done today yet.
            cursor = cal.date(byAdding: .day, value: -1, to: cursor) ?? cursor
            if !days.contains(cursor) { return 0 }
        }
        var streak = 0
        while days.contains(cursor) {
            streak += 1
            guard let prev = cal.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = prev
        }
        return streak
    }

    private static func bestStreak(days: Set<Date>) -> Int {
        let cal = Calendar.current
        let sorted = days.sorted()
        guard !sorted.isEmpty else { return 0 }
        var best = 1, run = 1
        for i in 1..<sorted.count {
            if let next = cal.date(byAdding: .day, value: 1, to: sorted[i - 1]),
               cal.isDate(next, inSameDayAs: sorted[i]) {
                run += 1
            } else {
                run = 1
            }
            best = max(best, run)
        }
        return best
    }

    /// Pushups per day for the last `days` days, oldest→newest, zero-filled.
    func recentDailyTotals(days: Int) -> [DayTotal] {
        let cal = Calendar.current
        let totals = dailyPushups()
        let today = cal.startOfDay(for: Date())
        return (0..<days).reversed().map { offset in
            let date = cal.date(byAdding: .day, value: -offset, to: today) ?? today
            return DayTotal(date: date, pushups: totals[date] ?? 0)
        }
    }

    // MARK: - Persistence

    private func save() {
        do {
            let data = try JSONEncoder().encode(events)
            defaults.set(data, forKey: storageKey)
        } catch {
        }
    }

    private func load() {
        if let data = defaults.data(forKey: formHistoryKey),
           let saved = try? JSONDecoder().decode([FormReport].self, from: data) {
            formReports = saved
            pruneFormReports()
        } else if let data = defaults.data(forKey: formKey),
                  let legacy = try? JSONDecoder().decode(FormReport.self, from: data) {
            formReports = [legacy]   // migrate the pre-history single report
        }
        guard let data = defaults.data(forKey: storageKey) else { return }
        do {
            events = try JSONDecoder().decode([AlarmEvent].self, from: data)
        } catch {
        }
    }
}
