import XCTest

/// What is heard, and when. Nothing reaches the speakers: the app's DEBUG
/// build opens, loops and stops its sounds for real, at volume zero, and
/// says which file is playing.
final class MusicTests: Flow {
    private let flight = "ring sky_hop.caf", victory = "victory you_did_it.caf"
    private let dances = ["disco_sunrise", "neon_bounce", "island_shake", "arcade_party"].map { "ring \($0).caf" }

    /// Rung by the clock and the system, like any alarm.
    private func ring(_ exercise: String, _ amount: Int, _ flags: String = "") -> Int {
        let minutes = soon, due = moment(minutes), from = mark()
        send("alarm A \(exercise) \(amount) \(minutes) \(flags)")
        expectRing("A", by: due + 8)
        return from
    }
    /// The same ring without waiting for the minute.
    private func ringNow(_ exercise: String, _ amount: Int, _ flags: String = "") -> Int {
        let from = mark()
        send("ring \(exercise) \(amount) \(flags)")
        expectRing("A", by: Date() + 5)
        return from
    }
    /// Everything the ring has played since then, in order.
    private func played(_ from: Int) -> [String] {
        since(from).compactMap { line in
            guard let r = line.range(of: "ring: playing ") ?? line.range(of: "ring: now playing the music ") else { return nil }
            let said = line[r.upperBound...]      // "<file> 29.1s loop, …": a file's name may have spaces
            let end = said.range(of: #"(, | [0-9.]+s loop)"#, options: .regularExpression)?.lowerBound ?? said.endIndex
            return "ring " + said[..<end]
        }
    }
    /// The game is on: its music, all the time, and the alarm tone at no time.
    private func listen(for wanted: Set<String>, from: Int, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        while true {
            let s = state()
            if s.success { break }
            XCTAssertTrue(wanted.contains(s.sound), "\(what): hearing “\(s.sound)”", file: file, line: line)
            XCTAssertTrue(s.volumeHeld, "\(what): the volume is not held", file: file, line: line)
            if since(from).count > 5000 { break }
            sleep(1)
        }
        let heard = played(from)
        XCTAssertFalse(heard.isEmpty, "\(what): nothing ever played", file: file, line: line)
        XCTAssertTrue(heard.allSatisfy(wanted.contains), "\(what): ALARM TONE HEARD: \(heard)", file: file, line: line)
    }
    /// Then the success screen: its tune, until Done, and silence after it.
    private func expectVictoryThenSilence(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(wait(4 + slack) { self.state().sound == self.victory }, "no victory tune: “\(state().sound)”", file: file, line: line)
        XCTAssertFalse(state().volumeHeld, "the volume buttons are still locked", file: file, line: line)
        tapDone(file: file, line: line)
        XCTAssertTrue(wait(3 + slack) { self.state().sound == "" }, "still hearing “\(state().sound)” after Done", file: file, line: line)
    }

    func testFlyingGameHasItsMusic() {
        let from = ring("flight", 3)
        listen(for: [flight], from: from, "flying game")
        XCTAssertGreaterThanOrEqual(since(from).filter { $0.contains("effect point over “\(flight)”") }.count, 3, "no sound for the pipes passed")
        expectVictoryThenSilence()
    }

    func testCrashHasItsSoundAndTheMusicGoesOn() {
        kill(); launch(pose: "idle")
        let from = ringNow("flight", 3)
        XCTAssertTrue(wait(40) { self.since(from).contains { $0.contains("effect crash over “\(self.flight)”") } }, "no crash sound")
        sleep(2)
        XCTAssertEqual(state().sound, flight, "the music did not go on after the crash")
        XCTAssertEqual(Set(played(from)), [flight])
        send("quiet")
        XCTAssertTrue(wait(3 + slack) { self.state().sound == "" }, "skipped, but still hearing “\(state().sound)”")
    }

    func testDancePlaysTheSongThatWasSet() {
        let from = ring("dance", 15, "song=neon_bounce")
        listen(for: ["ring neon_bounce.caf"], from: from, "dance")
        expectVictoryThenSilence()
    }

    func testDanceMixedPlaysOneOfOurs() {
        let from = ringNow("dance", 15)
        listen(for: Set(dances), from: from, "dance, mixed")
        XCTAssertEqual(Set(played(from)).count, 1, "the track changed in the middle: \(played(from))")
        expectVictoryThenSilence()
    }

    /// A song of the user's own (the test imports one).
    func testDancePlaysAnImportedSong() {
        let song = ProcessInfo.processInfo.environment["IMPORT_SONG"] ?? ""
        kill(); launch(["-debugImportSound", song])
        let from = ringNow("dance", 15, "song=imported")
        let heard = state().sound
        XCTAssertTrue(heard.hasPrefix("ring ") && heard != "ring SILENT", "hearing “\(heard)”")
        XCTAssertFalse(dances.contains(heard) || heard.contains("alarm_loop"), "not the imported song: \(heard)")
        listen(for: [heard], from: from, "dance, own song")
        expectVictoryThenSilence()
    }

    /// The system cuts in (its own alert, a call): the music comes back, not the alarm.
    func testMusicComesBackAfterAnInterruption() {
        let from = ringNow("dance", 30, "song=island_shake")
        for _ in 0..<3 {
            sleep(2)
            send("interrupt")
            XCTAssertTrue(wait(5 + slack) { self.state().sound == "ring island_shake.caf" }, "after an interruption: “\(state().sound)”")
        }
        XCTAssertEqual(Set(played(from)), ["ring island_shake.caf"])
        send("quiet")
    }

    /// It rang with the app in the background: once the app is open, the music.
    func testMusicTakesOverWhenTheAppIsOpened() {
        let minutes = soon, due = moment(minutes)
        send("alarm A flight 3 \(minutes)")
        XCUIDevice.shared.press(.home)
        sleep(until: due + 4)
        let from = mark()
        app.activate()
        XCTAssertTrue(wait(8 + slack) { self.state().sound == self.flight }, "opened from the alarm: “\(state().sound)”")
        listen(for: [flight], from: from, "flying game, opened late")
        expectVictoryThenSilence()
    }

    /// Exercises keep the alarm sound that was chosen, and win with the same tune.
    func testExercisesKeepTheirAlarmSound() {
        let from = ringNow("squat", 3)
        let heard = state().sound
        XCTAssertTrue(heard.hasPrefix("ring ") && heard != flight && !dances.contains(heard), "squats: “\(heard)”")
        expectSuccess()
        XCTAssertEqual(Set(played(from)), [heard])
        expectVictoryThenSilence()
    }

    /// The tune plays once: it ends by itself with the success screen still up.
    func testVictoryTuneEndsByItself() {
        _ = ringNow("squat", 3)
        expectSuccess()
        XCTAssertTrue(wait(4 + slack) { self.state().sound == self.victory })
        XCTAssertTrue(wait(14) { self.state().sound == "" }, "the tune does not end")
        XCTAssertTrue(state().success)
        sleep(4)
        XCTAssertEqual(state().sound, "", "the tune started again")
        tapDone()
    }

    func testPracticeHasTheSameMusic() {
        for (name, wanted) in [("flight", ["practice sky_hop.caf"]), ("dance", dances.map { $0.replacingOccurrences(of: "ring", with: "practice") })] {
            send("practice \(name)")
            XCTAssertTrue(wait(8 + slack) { wanted.contains(self.state().sound) }, "practising \(name): “\(state().sound)”")
            sleep(12)
            XCTAssertTrue(wanted.contains(state().sound), "practising \(name): the music stopped (“\(state().sound)”)")
            app.buttons["Finish"].firstMatch.tap()
            XCTAssertTrue(wait(4 + slack) { self.state().sound == self.victory }, "no victory tune after practice")
            app.buttons["Done"].firstMatch.tap()
            XCTAssertTrue(wait(3 + slack) { self.state().sound == "" }, "still hearing “\(state().sound)”")
        }
    }
}
