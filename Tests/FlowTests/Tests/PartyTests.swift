import XCTest

/// The success screen is a show that runs to the victory tune. It must start
/// with it, must never keep anybody waiting, and must leave everything on
/// the screen when it is over.
final class PartyTests: Flow {
    private func picture(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name; shot.lifetime = .keepAlways
        add(shot)
    }

    /// The cards, the words and the buttons are there, whole, and none of
    /// them lies on another.
    private func expectEverything(_ what: String, file: StaticString = #filePath, line: UInt = #line) {
        let screen = app.windows.firstMatch.frame
        var seen: [(String, CGRect)] = []
        for label in ["Share", "Done"] {
            let button = app.buttons[label].firstMatch
            XCTAssertTrue(button.exists && button.isHittable, "\(what): “\(label)” cannot be tapped", file: file, line: line)
            seen.append((label, button.frame))
        }
        let cheers = ["You're up!", "You did it!", "Good morning, champion!"]
        let cheer = app.staticTexts.matching(NSPredicate(format: "label IN %@", cheers)).firstMatch
        XCTAssertTrue(cheer.exists, "\(what): no cheer", file: file, line: line)
        seen.append(("the cheer", cheer.frame))
        let streak = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "day streak")).firstMatch
        XCTAssertTrue(streak.exists, "\(what): no streak", file: file, line: line)
        seen.append(("the streak", streak.frame))
        for (i, a) in seen.enumerated() {
            XCTAssertTrue(screen.contains(a.1), "\(what): \(a.0) is cut off: \(a.1) in \(screen)", file: file, line: line)
            for b in seen[..<i] { XCTAssertFalse(a.1.insetBy(dx: 2, dy: 2).intersects(b.1), "\(what): \(a.0) lies on \(b.0)", file: file, line: line) }
        }
    }

    func testTheShowRunsAndLeavesEverythingThere() {
        for (what, command) in [("squat", "celebrate squat"), ("flight with a wake-up check", "celebrate flight 5")] {
            let from = mark()
            send(command)
            for i in 1...6 { picture("\(what), \(i)"); sleep(0.9) }
            sleep(9)
            picture("\(what), over")
            expectEverything(what)
            let note = since(from).first { $0.contains("party: the tune") }
            XCTAssertNotNil(note, "\(what): the show never heard from the tune")
            print("🎵 \(what): \(note ?? "")")
            tapDone()
        }
    }

    /// Nobody has to sit through it.
    func testDoneWorksDuringTheShow() {
        send("celebrate squat")
        let done = app.buttons["Done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 3 + slack), "no Done button")
        XCTAssertTrue(wait(2 + slack) { done.isHittable }, "Done cannot be tapped yet")
        done.tap()
        XCTAssertTrue(wait(4 + slack) { !self.state().success }, "Done did nothing during the show")
        XCTAssertEqual(state().sound, "", "the tune plays on after Done")
    }

    func testAllLooks() {
        for look in ["classic", "lunarNewYear", "newYear", "valentines", "easter", "halloween", "christmas", "winter", "spring", "summer", "autumn"] {
            send("season \(look)")
            send("celebrate jumpingJack")
            sleep(2); picture("\(look), 1")
            sleep(3); picture("\(look), 2")
            expectEverything(look)
            send("quiet")
            XCTAssertTrue(wait(5 + slack) { !self.state().success })
        }
        send("season auto")
    }
}
