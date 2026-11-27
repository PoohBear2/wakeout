import Foundation

// The rules that decide whether an alarm owes a ring (RingLedger).
// Field report: "an alarm goes off, I finish it, I change that alarm and
// switch it on, it goes off again — and the exercise page never comes up."
// The finished ring and the new one were being told apart by comparing
// wall-clock times with a minute of slack; a new ring inside that minute
// was taken for the finished one, silenced, and the alarm switched off.
//
//   Tests/EngineTests/run.sh [verbose]

var failures: [String] = []
var checks = 0
let verbose = CommandLine.arguments.contains("verbose")
func check(_ name: String, _ ok: Bool) {
    checks += 1
    if !ok { failures.append(name); print("  ✗ \(name)") } else if verbose { print("  ✓ \(name)") }
}
func section(_ title: String) { print("\n== \(title)") }

let window: TimeInterval = 30 * 60
let T: TimeInterval = 1_800_000_000          // a scheduled instant (on the minute)

/// One alarm's persisted state, driven the way the engine drives it.
struct Sim {
    var record: TimeInterval?       // missed-fire record
    var answered: TimeInterval?
    var armedAt: TimeInterval?
    /// The occurrence computed from the schedule (the alarm's most recent
    /// instant inside the window), as the engine would ask the alarm for it.
    var scheduled: [TimeInterval] = []

    func computed(_ now: TimeInterval) -> TimeInterval? {
        scheduled.filter { $0 > now - window }.min()
    }
    func arrived(_ now: TimeInterval) -> [TimeInterval] {
        RingLedger.arrived(record: record, computed: computed(now), now: now)
    }
    func owed(_ now: TimeInterval) -> Bool {
        RingLedger.isOwed(arrived: arrived(now), answered: answered, armedAt: armedAt, now: now, window: window)
    }
    /// Engage + finish the ring that is up at `now` (the engine moves the
    /// record on to the next occurrence when a ring is engaged).
    mutating func finish(_ now: TimeInterval) {
        answered = RingLedger.answeredValue(arrived: arrived(now), existing: answered, now: now)
        record = scheduled.first { $0 > now + 90 }
    }
    /// The user edits the alarm to ring at `instant` and switches it on.
    mutating func rearm(at instant: TimeInterval, now: TimeInterval) {
        scheduled = [instant]; record = instant; armedAt = now
    }
    func finished(_ now: TimeInterval, outstanding: Bool = false) -> Bool {
        RingLedger.isFinished(answered: answered, due: record, outstanding: outstanding, now: now)
    }
}

section("A ring that has arrived is owed; one that has not is not")
do {
    var a = Sim(); a.rearm(at: T, now: T - 300)
    check("five minutes early: nothing owed", !a.owed(T - 300))
    check("a moment early (system alert lands early): owed", a.owed(T - 0.4))
    check("on the second: owed", a.owed(T))
    check("ten minutes late, never answered: still owed", a.owed(T + 600))
    check("past the window: no longer owed", !a.owed(T + window + 1))
    check("never 'finished' while unanswered", !a.finished(T + 5))
}

section("Finished stays finished")
do {
    var a = Sim(); a.rearm(at: T, now: T - 300)
    a.finish(T + 20)
    for late in [0.0, 1, 15, 45, 300, 900, 1799] {
        check("leftover alert \(Int(late)) s after finishing: not owed", !a.owed(T + 20 + late))
    }
    check("stop button on a leftover alert: finished, no re-ring", a.finished(T + 40))
    check("…but not while a challenge or wake-up check is outstanding", !a.finished(T + 40, outstanding: true))
    var early = Sim(); early.rearm(at: T, now: T - 300)
    early.finish(T - 0.3)            // answered a hair before its own instant
    check("answered a moment early: its own instant does not ring again", !early.owed(T) && !early.owed(T + 30))
}

section("Finish it, change it, switch it on: it rings again")
for gap in [5.0, 20, 40, 59, 60, 61, 120, 600] {
    var a = Sim(); a.rearm(at: T, now: T - 300)
    a.finish(T + 20)
    let next = T + 20 + gap                       // the new ring, `gap` s after finishing
    a.rearm(at: next, now: T + 21)
    check("new ring \(Int(gap)) s after finishing: owed", a.owed(next))
    check("new ring \(Int(gap)) s after finishing: stop button re-rings (not 'finished')", !a.finished(next + 2))
    a.finish(next + 10)
    check("…and is finished once done", !a.owed(next + 12) && a.finished(next + 12))
}
do {
    // Minute after minute after minute, each ring finished within seconds.
    var a = Sim(); a.rearm(at: T, now: T - 30)
    var ok = true
    for i in 0..<30 {
        let at = T + Double(i) * 60
        if !a.owed(at) { ok = false }
        a.finish(at + 8)
        if a.owed(at + 9) { ok = false }
        a.rearm(at: at + 60, now: at + 11)
    }
    check("30 rings in 30 minutes, each one rings and each one ends", ok)
}

section("An alarm cannot owe a time older than its own schedule")
do {
    var a = Sim()
    a.rearm(at: T + 86_400, now: T + 30)          // saved at :30 for "the same minute" → tomorrow
    a.scheduled = [T, T + 86_400]                 // the schedule's instant today is in the past
    check("saved just after its minute: today's instant is not owed", !a.owed(T + 31))
    check("tomorrow's is", a.owed(T + 86_400))
}

section("Repeating alarm")
do {
    var a = Sim(); a.scheduled = (0..<5).map { T + Double($0) * 86_400 }; a.record = T
    check("day 1 owed", a.owed(T + 3))
    a.finish(T + 30)
    check("day 1 finished", !a.owed(T + 31))
    check("day 2 owed", a.owed(T + 86_400))
    // Day 2 never answered, app not opened until day 3 rings: the record is
    // an OLD fire, the schedule says a newer one is ringing now.
    a.record = T + 86_400
    check("day 3 owed although the record is yesterday's", a.owed(T + 2 * 86_400 + 2))
    check("mid-afternoon of day 2: nothing owed", !a.owed(T + 86_400 + 6 * 3600))
}

section("A ring with no scheduled instant (wake-up check re-ring, long challenge)")
do {
    var a = Sim(); a.scheduled = [T, T + 86_400]; a.record = T + 86_400
    a.finish(T + 3 * 3600)                        // nothing arrived: filed under 'now'
    check("answered value is the present moment", a.answered == T + 3 * 3600)
    check("tomorrow still rings", a.owed(T + 86_400))
    a.answered = RingLedger.answeredValue(arrived: [T], existing: a.answered, now: T + 4 * 3600)
    check("answered never moves backwards", a.answered == T + 3 * 3600)
}

// Field report: "on the lock screen I press a volume button, the passcode
// screen comes up, I unlock — and the exercise screen never shows."
// The alert's stop control leaves a handoff note. It used to be thrown
// away by any attempt that "handled" it, including attempts that could not
// ring at all (the alarm list not attached yet in a background launch).
section("handoff note: kept until the question is really answered")
do {
    check("a ring that started settles the note", RingTakeover.rang.settlesHandoff)
    check("a challenge already up settles the note", RingTakeover.alreadyRinging.settlesHandoff)
    check("nothing owed settles the note", RingTakeover.notOwed.settlesHandoff)
    check("'not ready to judge' KEEPS the note", !RingTakeover.notReady.settlesHandoff)
    check("'could not ring from here' KEEPS the note", !RingTakeover.deferred.settlesHandoff)
    check("only rang / alreadyRinging mean a challenge is up",
          RingTakeover.rang.challengeIsUp && RingTakeover.alreadyRinging.challengeIsUp
          && !RingTakeover.notOwed.challengeIsUp && !RingTakeover.notReady.challengeIsUp
          && !RingTakeover.deferred.challengeIsUp)

    // The launch from the lock screen, replayed: the note survives every
    // attempt that cannot ring and is consumed by the one that does.
    var note = true
    for outcome in [RingTakeover.notReady, .deferred, .deferred, .rang] {
        check("note still there before \(outcome)", note)
        if outcome.settlesHandoff { note = false }
    }
    check("note gone once the ring is up", !note)
}

// A ring owed by the SCHEDULE is owed whether or not a missed-fire record
// survived (a reschedule or clock change can rewrite the record).
section("owed from the schedule alone")
do {
    let owedNoRecord = RingLedger.isOwed(arrived: RingLedger.arrived(record: nil, computed: T, now: T + 20),
                                         answered: nil, armedAt: T - 3600, now: T + 20, window: window)
    check("no record, schedule arrived → owed", owedNoRecord)
    let answered = RingLedger.isOwed(arrived: RingLedger.arrived(record: nil, computed: T, now: T + 20),
                                     answered: T, armedAt: T - 3600, now: T + 20, window: window)
    check("no record, but answered → not owed", !answered)
    let rearmed = RingLedger.isOwed(arrived: RingLedger.arrived(record: nil, computed: T, now: T + 20),
                                    answered: nil, armedAt: T + 10, now: T + 20, window: window)
    check("no record, alarm re-set after that instant → not owed", !rearmed)
    let early = RingLedger.arrived(record: nil, computed: T, now: T - 30)
    check("a system alert may be 30 s early", early == [T])
    check("the app's own clock never rings early", early.filter { $0 <= T - 30 }.isEmpty)
}

// The volume lock (VolumeLockPolicy): one press is always caught, and a
// press that makes the phone louder is cancelled in the ringer's gain.
section("volume lock")
do {
    let lock: Float = 0.75
    let step = VolumeLockPolicy.buttonStep
    check("on the lock: nothing to do", !VolumeLockPolicy.needsPin(actual: lock, target: lock))
    check("rounding noise is not a press", !VolumeLockPolicy.needsPin(actual: lock + 0.01, target: lock))
    check("one press down is caught", VolumeLockPolicy.needsPin(actual: lock - step, target: lock))
    check("one press up is caught", VolumeLockPolicy.needsPin(actual: lock + step, target: lock))
    check("volume zero is caught", VolumeLockPolicy.needsPin(actual: 0, target: lock))
    check("the calm lock is held too", VolumeLockPolicy.needsPin(actual: 0.45 + step, target: 0.45))

    check("no gain change on the lock", VolumeLockPolicy.compensation(actual: lock, target: lock) == 1)
    check("no gain change under the lock (cannot boost past full scale)",
          VolumeLockPolicy.compensation(actual: lock - step, target: lock) == 1
          && VolumeLockPolicy.compensation(actual: 0, target: lock) == 1)
    let up1 = VolumeLockPolicy.compensation(actual: lock + step, target: lock)
    let up4 = VolumeLockPolicy.compensation(actual: 1, target: lock)
    check("one press up is attenuated", up1 < 1 && up1 > 0.7)
    check("full volume is attenuated more", up4 < up1 && abs(up4 - 0.5625) < 0.001)
    // Loudness ~ (slider × √gain)²: the product must come back to the lock.
    check("attenuation lands back on the locked loudness",
          abs((lock + step) * up1.squareRoot() - lock) < 0.001 && abs(1 * up4.squareRoot() - lock) < 0.001)
    check("gain never exceeds 1", (0...16).allSatisfy {
        let g = VolumeLockPolicy.compensation(actual: Float($0) / 16, target: lock); return g > 0 && g <= 1 })
}

print("\n\(checks) checks, \(failures.count) failed")
if !failures.isEmpty { print("\nFAILED:"); failures.forEach { print("  ✗ \($0)") }; exit(1) }
print("ALL PASSED")
