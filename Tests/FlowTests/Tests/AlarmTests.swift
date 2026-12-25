import XCTest

/// Real alarms, set for the next minute and rung by the clock and the system.
/// Two promises: finishing the challenge turns the alarm OFF, and nothing
/// ever rings that should not.
final class AlarmTests: Flow {

    /// Set a small alarm for the next possible minute; the moment it is due.
    @discardableResult
    private func set(_ name: String, _ exercise: String = "squat", _ amount: Int = 3, in minutes: Int? = nil, _ flags: String = "") -> Date {
        let minutes = minutes ?? soon, due = moment(minutes)
        send("alarm \(name) \(exercise) \(amount) \(minutes) \(flags)")
        return due
    }
    private func ringAndBeat(_ name: String, _ due: Date, file: StaticString = #filePath, line: UInt = #line) {
        expectRing(name, by: due + 8, file: file, line: line)
        expectSuccess(file: file, line: line)
        tapDone(file: file, line: line)
    }
    private func rings(_ mark: Int) -> Int { since(mark).filter { $0.contains("beginRinging") }.count }

    // MARK: Every challenge turns its alarm off

    /// Exercise and the smallest honest amount.
    private func beatEach(_ list: [(String, Int)]) {
        let photos = ProcessInfo.processInfo.environment["HUNT_PHOTOS"] ?? ""
        kill()
        launch(["-debugHuntPhoto", photos, "-debugHuntItem", "bottle", "-debugHuntAuto", "1"])
        for (exercise, amount) in list {
            let before = state().done, from = mark()
            let due = set(exercise, exercise, amount)
            expectRing(exercise, by: due + 8)
            // From the log: on a slow Mac it can be beaten before we look.
            XCTAssertTrue(since(from).contains { $0.contains("beginRinging") && $0.contains(" \(exercise) x") }, "\(exercise): another challenge came up")
            expectSuccess()
            XCTAssertEqual(state().alarm(exercise)?.on, false, "\(exercise): beaten, but the alarm is still on")
            tapDone()
            expectQuiet(8)
            XCTAssertEqual(state().done, before + 1, "\(exercise): not counted exactly once")
            XCTAssertEqual(rings(from), 1, "\(exercise) rang more than once")
        }
        expectQuiet(50)      // past the system's 15 s guard and its first 30 s repeat
    }
    func testGamesTurnTheAlarmOff() { beatEach([("flight", 3), ("dance", 15), ("hunt", 1)]) }
    func testExercisesTurnTheAlarmOff1() { beatEach([("pushup", 3), ("squat", 3), ("jumpingJack", 4), ("lunge", 3)]) }
    func testExercisesTurnTheAlarmOff2() { beatEach([("situp", 3), ("highKnees", 4), ("plank", 10), ("burpee", 3)]) }

    /// Sitting still never turns it off.
    func testDoingNothingKeepsItRinging() {
        kill(); launch(pose: "idle")
        let due = set("A")
        expectRing("A", by: due + 8)
        sleep(40)
        XCTAssertEqual(state().ringing, "A", "it went off by itself")
        XCTAssertGreaterThan(state().queued(state().alarm("A")!.id, "again"), 1, "no system alarm standing by")
        send("quiet")
        expectQuiet(5)
    }

    // MARK: The app is closed, or gets closed

    func testAppClosedWhenItRings() {
        let due = set("A")
        sleep(3)
        kill()
        sleep(until: due + 8)
        launch()
        ringAndBeat("A", Date() + 4)
        expectQuiet(50)
        XCTAssertEqual(state().alarm("A")?.on, false)
    }

    func testKilledInTheMiddleRingsAgainThenEnds() {
        kill(); launch(pose: "idle")
        let due = set("A")
        expectRing("A", by: due + 8)
        sleep(8)
        kill()
        let queued = queuedWhileClosed { sleep(20); launch() }
        XCTAssertGreaterThan(queued, 1, "closed mid-challenge: the system has nothing left to ring with")
        ringAndBeat("A", Date() + 4)
        expectQuiet(50)
    }

    func testSwipedAwayInTheMiddleRingsAgainThenEnds() {
        kill(); launch(pose: "idle")
        let due = set("A")
        expectRing("A", by: due + 8)
        sleep(4)
        swipeAway()
        let queued = queuedWhileClosed { sleep(6); launch() }
        XCTAssertGreaterThan(queued, 1, "swiped away mid-challenge: the system has nothing left to ring with")
        ringAndBeat("A", Date() + 4)
        expectQuiet(50)
    }

    /// Beaten, and the app swiped away from the success screen (Done never tapped).
    func testSwipedAwayOnTheSuccessScreenStaysOff() {
        let due = set("A")
        expectRing("A", by: due + 8)
        expectSuccess()
        sleep(3)
        swipeAway()
        let queued = queuedWhileClosed { sleep(10); launch() }
        XCTAssertEqual(queued, 0, "ROGUE: the beaten alarm was queued to ring \(queued) more times")
        expectQuiet(40)
    }

    func testKilledOnTheSuccessScreenStaysOff() {
        let due = set("A")
        expectRing("A", by: due + 8)
        expectSuccess()
        kill()
        let queued = queuedWhileClosed { sleep(18); launch() }
        XCTAssertEqual(queued, 0, "ROGUE: the beaten alarm was queued to ring \(queued) more times")
        expectQuiet(40)
    }

    // MARK: Changed before it rings

    func testDeletedSwitchedOffAndMoved() {
        let minutes = soon, due = moment(minutes)
        for name in ["GONE", "OFF", "MOVED"] { set(name, in: minutes) }
        sleep(1)
        send("alarm-delete GONE"); send("alarm-off OFF")
        send("alarm-in MOVED \(Int((due.timeIntervalSinceNow / 60).rounded(.up)) + 1)")
        let from = mark()
        expectQuiet(due.timeIntervalSinceNow + 12, except: ["MOVED"])
        ringAndBeat("MOVED", due + 60)
        expectQuiet(40)
        XCTAssertEqual(rings(from), 1)
    }

    /// Beaten, moved to the next minute, switched on: it must ring again.
    func testSetAgainRightAfterBeatingIt() {
        ringAndBeat("A", set("A"))
        let minutes = soon, due = moment(minutes)
        send("alarm-in A \(minutes)")
        ringAndBeat("A", due)
        expectQuiet(40)
    }

    func testDailyAlarmStaysOnForTomorrowOnly() {
        ringAndBeat("A", set("A", "squat", 3, "daily"))
        expectQuiet(50, except: ["A"])
        let s = state(), a = s.alarm("A")!
        XCTAssertTrue(a.on)
        XCTAssertEqual(s.queued(a.id, "alarm"), 1, "a daily alarm keeps exactly one registration")
        XCTAssertGreaterThan(a.next - Date().timeIntervalSince1970, 23 * 3600, "next ring is not tomorrow")
    }

    func testSurpriseTurnsItOff() {
        ringAndBeat("A", set("A", "squat", 3, "surprise"))
        expectQuiet(20)
        XCTAssertEqual(state().alarm("A")?.on, false)
    }

    // MARK: Skipping

    func testSkipTurnsItOff() {
        kill(); launch(pose: "idle")
        let before = state().done, due = set("A")
        expectRing("A", by: due + 8)
        let skip = app.buttons["Skip alarm"]
        XCTAssertTrue(skip.waitForExistence(timeout: 75 + slack), "no way out after a minute")
        skip.tap()
        app.buttons["Skip"].firstMatch.tap()
        XCTAssertTrue(wait(6) { self.state().ringing == "" })
        expectQuiet(50)
        XCTAssertEqual(state().alarm("A")?.on, false)
        XCTAssertEqual(state().done, before, "a skipped alarm must not count as done")
    }

    // MARK: Several alarms

    /// A backup alarm that comes due during the workout is answered by it.
    func testBackupAlarmDuringTheWorkout() {
        let minutes = soon, due = moment(minutes)
        set("A", "plank", 65, in: minutes)
        set("B", in: minutes + 1)
        expectRing("A", by: due + 8)
        sleep(until: due + 62)
        expectSuccess(); tapDone()
        expectQuiet(45)
        XCTAssertEqual(state().alarm("B")?.on, false)
    }

    /// Slept through three alarms: one workout ends all of them.
    func testSleptThroughSeveralAlarms() {
        let minutes = soon, due = moment(minutes)
        for (i, name) in ["A", "B", "C"].enumerated() { set(name, in: minutes + i) }
        sleep(3)
        kill()
        sleep(until: due + 128)
        let from = mark()
        launch()
        expectSuccess(); tapDone()
        expectQuiet(50)
        XCTAssertEqual(rings(from), 1, "had to do more than one workout")
        XCTAssertTrue(state().alarms.allSatisfy { !$0.on }, "still on: \(state().alarms)")
    }

    // MARK: Wake-up check

    private func beatWithCheck(_ name: String = "A", file: StaticString = #filePath, line: UInt = #line) {
        ringAndBeat(name, set(name, "squat", 3, "check=1"), file: file, line: line)
        XCTAssertEqual(state().wakeCheck, name, file: file, line: line)
        sleep(6)            // the check arms its ring 2 s after the workout
    }

    func testWakeCheckAnswered() {
        beatWithCheck()
        let up = app.buttons["I’m up!"]
        XCTAssertTrue(up.waitForExistence(timeout: 75 + slack), "never asked “Still up?”")
        up.tap()
        XCTAssertTrue(wait(5) { self.state().wakeCheck == "" })
        expectQuiet(110)         // past the moment it would have rung again
        XCTAssertEqual(state().alarm("A")?.on, false)
    }

    func testWakeCheckIgnoredRingsAgain() {
        beatWithCheck()
        expectRing("A", by: Date() + 60 + 100 + 20)
        expectSuccess()
        send("quiet")
    }

    /// Switching the alarm off, or deleting it, while the check is waiting ends the check too.
    func testWakeCheckEndsWithItsAlarm() {
        for end in ["alarm-off", "alarm-delete"] {
            beatWithCheck()
            XCTAssertGreaterThan(state().queued(state().alarm("A")!.id, "again"), 0, "the check is not armed")
            send("\(end) A")
            sleep(3)
            XCTAssertEqual(state().wakeCheck, "", "\(end): the check outlived its alarm")
            expectQuiet(5)
            XCTAssertFalse(state().checkNotification, "\(end): “Still up?” would still be asked")
            clean()
        }
    }

    /// The alarm is set for another time while the check waits: it must still be on afterwards.
    func testAlarmMovedDuringItsWakeCheckStaysOn() {
        beatWithCheck()
        send("alarm-in A 180")
        sleep(65)
        send("awake")
        sleep(3)
        let s = state(), a = s.alarm("A")!
        XCTAssertTrue(a.on, "MISSED ALARM: the new time was switched off")
        XCTAssertEqual(s.queued(a.id, "alarm"), 1, "MISSED ALARM: the system does not have the new time")
        expectQuiet(5, except: ["A"])
    }

    /// Two alarms, each with a check: only the newer check may ring.
    func testSecondWakeCheckReplacesTheFirst() {
        beatWithCheck("A")
        beatWithCheck("B")
        let s = state()
        XCTAssertEqual(s.queued(s.alarm("A")!.id, "again"), 0, "ROGUE: A would ring again although only B is asked about")
        XCTAssertEqual(s.alarm("A")?.on, false, "A was a one-time alarm and is done, but is still on")
        send("alarm-off B")
        sleep(3)
        expectQuiet(5)
    }

    /// While the check waits, a one-time alarm must not already be set for tomorrow.
    func testOneTimeAlarmWithCheckIsNotSetForTomorrow() {
        beatWithCheck()
        let s = state(), id = s.alarm("A")!.id
        XCTAssertGreaterThan(s.queued(id, "again"), 0, "the check is not armed")
        XCTAssertEqual(s.queued(id, "alarm"), 0, "ROGUE: a one-time alarm is queued for tomorrow")
    }

    // MARK: Whatever is on screen

    func testRingsOverAnythingThatIsOpen() {
        let due = set("A")
        app.buttons["Add alarm"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Set alarm"].waitForExistence(timeout: 5 + slack))
        ringAndBeat("A", due)
        XCTAssertTrue(app.buttons["Set alarm"].exists, "the open editor was lost")
        app.buttons["Close"].firstMatch.tap()
        let next = set("B")
        send("practice pushup")
        ringAndBeat("B", next)
        expectQuiet(20)
    }

    /// Phone in a pocket: the system rings, its button hands over to the app.
    func testRingsInTheBackgroundAndHandsOver() {
        kill(); launch(["-debugStopIntentOnAlert", "3"])
        let due = set("A")
        sleep(2)
        XCUIDevice.shared.press(.home)
        sleep(until: due + 9)
        app.activate()
        XCTAssertTrue(wait(10) { let s = self.state(); return s.ringing == "A" || s.success }, "not up after opening the app: \(state())")
        expectSuccess(); tapDone()
        expectQuiet(50)
    }
}
