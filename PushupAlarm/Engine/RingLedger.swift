import Foundation

/// What came of an attempt to hand a ring to the app's own challenge.
///
/// The lock-screen alert's stop control leaves a HANDOFF note ("this alarm's
/// workout was asked for") that the app picks up when it can. The note may
/// only be thrown away when the question it asks has a real answer — the
/// ring is up, or there is affirmatively nothing to ring. "Could not tell
/// yet" and "could not ring from here" keep it, so the next attempt (the
/// app coming to the front) still knows an alarm is waiting.
enum RingTakeover: Equatable {
    /// The challenge was started by this attempt.
    case rang
    /// A challenge was already up; it is the alarm now.
    case alreadyRinging
    /// Nothing is outstanding for that alarm (finished, expired, deleted).
    case notOwed
    /// The app is not in a position to judge yet (no alarm list attached).
    case notReady
    /// Owed, but it cannot ring from where the app is right now (in the
    /// background with no way to start audio): the system keeps the ring.
    case deferred

    /// Has the handoff note been answered, so it can be discarded?
    var settlesHandoff: Bool {
        switch self {
        case .rang, .alreadyRinging, .notOwed: return true
        case .notReady, .deferred: return false
        }
    }

    /// Is a challenge up as a result?
    var challengeIsUp: Bool { self == .rang || self == .alreadyRinging }
}

/// The bookkeeping rules behind "does this alarm owe a ring right now?",
/// kept free of the engine, the store and the clock so they can be tested
/// with nothing but numbers (Tests/EngineTests).
///
/// Everything is expressed in OCCURRENCES: the scheduled instant an alarm
/// was set to ring at. A ring is "answered" by recording the occurrence it
/// belonged to — not the time the answer happened — so two rings of one
/// alarm can never be mistaken for each other, however close together.
enum RingLedger {
    /// How early a system alert may land before its scheduled instant and
    /// still be that occurrence.
    static let earlySlack: TimeInterval = 60

    /// Two timestamps closer than this are the same scheduled instant
    /// (alarms are set to the minute; this only absorbs rounding).
    static let sameInstant: TimeInterval = 1

    /// The scheduled instants the clock has reached, oldest first:
    /// `record` is the alarm's missed-fire record, `computed` the
    /// occurrence worked out from the alarm's own schedule.
    static func arrived(record: TimeInterval?, computed: TimeInterval?, now: TimeInterval) -> [TimeInterval] {
        [record, computed].compactMap { $0 }.filter { $0 <= now + earlySlack }.sorted()
    }

    /// Is one of the arrived occurrences still unanswered?
    ///   • `answered`: the occurrence last answered (nil = never);
    ///   • `armedAt`: when the alarm took its current schedule (nil =
    ///     unknown) — it cannot owe an occurrence older than that;
    ///   • `window`: how long after its instant an occurrence can ring.
    static func isOwed(arrived: [TimeInterval], answered: TimeInterval?, armedAt: TimeInterval?,
                       now: TimeInterval, window: TimeInterval) -> Bool {
        arrived.contains { occurrence in
            occurrence > (answered ?? -.infinity) + sameInstant
                && occurrence > (armedAt ?? -.infinity) - sameInstant
                && now - occurrence <= window
        }
    }

    /// What to record when the ring that is up right now is answered: the
    /// newest arrived occurrence, or the present moment for a ring that
    /// belongs to no scheduled instant. Never moves backwards.
    static func answeredValue(arrived: [TimeInterval], existing: TimeInterval?, now: TimeInterval) -> TimeInterval {
        max(arrived.last ?? now, existing ?? 0)
    }

    /// May a "ring again" be skipped because the alarm's latest ring is
    /// affirmatively over? Only when it was answered recently, no challenge
    /// or wake-up check is outstanding, and no newer occurrence has come
    /// due. Anything unclear answers false: a spare ring beats a missing one.
    static func isFinished(answered: TimeInterval?, due: TimeInterval?, outstanding: Bool,
                           now: TimeInterval, recent: TimeInterval = 20 * 60) -> Bool {
        guard let answered, now - answered < recent, now >= answered - earlySlack else { return false }
        if outstanding { return false }
        if let due, due <= now + earlySlack, due > answered + sameInstant { return false }
        return true
    }
}
