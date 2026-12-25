import XCTest

/// The screens, used with a finger: every step is a tap, a swipe or a turn of the wheel.
final class TapTests: Flow {
    private func wheels(_ date: Date) {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date), w = app.pickerWheels
        XCTAssertTrue(w.firstMatch.waitForExistence(timeout: 5 + slack), "no time wheel")
        w.element(boundBy: 0).adjust(toPickerWheelValue: "\((c.hour! + 11) % 12 + 1)")
        w.element(boundBy: 1).adjust(toPickerWheelValue: String(format: "%02d", c.minute!))
        w.element(boundBy: 2).adjust(toPickerWheelValue: c.hour! < 12 ? "AM" : "PM")
    }
    /// The switch itself: the card around it is one big button to a finger.
    private var cardSwitch: XCUICoordinate {
        app.switches.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0)).withOffset(CGVector(dx: -46, dy: 34))
    }
    private func shoot(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name; shot.lifetime = .keepAlways
        add(shot)
    }

    /// Set an alarm by hand, let it ring, beat it, find it switched off.
    func testSetByHandRingBeatOff() {
        app.buttons["Set my first alarm"].tap()
        wheels(Date() + 120)
        app.buttons["Set alarm"].tap()
        XCTAssertTrue(app.switches.firstMatch.waitForExistence(timeout: 5 + slack))
        XCTAssertEqual(state().alarms.count, 1)
        XCTAssertEqual(state().alarms.first?.on, true)
        XCTAssertTrue(wait(130) { self.state().exercise != "" }, "the alarm set by hand never rang")
        expectSuccess(within: 90); tapDone()
        expectQuiet(20)
        XCTAssertEqual(state().alarms.first?.on, false)
        XCTAssertEqual(app.switches.firstMatch.value as? String, "0", "the switch on the card still says on")
    }

    func testEditToggleDelete() {
        send("alarm A squat 5 120")
        let toggle = app.switches.firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5 + slack))
        cardSwitch.tap()
        XCTAssertTrue(wait(4) { self.state().alarm("A")?.on == false }, "the switch did not turn it off")
        XCTAssertTrue(wait(6) { self.state().daemon.isEmpty }, "off, but the system still has it")
        cardSwitch.tap()
        XCTAssertTrue(wait(6) { self.state().daemon.count == 1 }, "on, but the system does not have it")

        app.staticTexts["A"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Save changes"].waitForExistence(timeout: 5 + slack))
        wheels(Date() + 5 * 3600)
        app.buttons["Every day"].firstMatch.tap()
        app.buttons["Save changes"].tap()
        XCTAssertTrue(wait(6) { (self.state().alarm("A")?.next ?? 0) - Date().timeIntervalSince1970 > 4.8 * 3600 }, "the new time was not saved")
        XCTAssertTrue(wait(6) { self.state().daemon.count == 1 }, "edited: the system should hold exactly one: \(state().daemon)")

        // Across the card, as a finger does it (the name alone is too short).
        let name = app.staticTexts["A"].firstMatch.frame, wide = app.windows.firstMatch.frame.width
        let edge = app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
        edge.withOffset(CGVector(dx: wide * 0.65, dy: name.midY))
            .press(forDuration: 0.05, thenDragTo: edge.withOffset(CGVector(dx: wide * 0.25, dy: name.midY)))
        let delete = app.buttons["Delete"].firstMatch
        if delete.waitForExistence(timeout: 3) { delete.tap() }
        XCTAssertTrue(wait(6) { self.state().alarms.isEmpty }, "not deleted")
        XCTAssertTrue(wait(6) { self.state().daemon.isEmpty }, "deleted, but the system still has it")
        XCTAssertTrue(app.buttons["Set my first alarm"].waitForExistence(timeout: 4 + slack))
    }

    func testQuickAlarmRingsOnceAndIsGone() {
        app.buttons["Add alarm"].firstMatch.press(forDuration: 1)
        app.buttons["Quick alarm"].firstMatch.tap()
        app.buttons["1 min"].firstMatch.tap()
        app.buttons["Start"].firstMatch.tap()
        XCTAssertTrue(wait(5) { self.state().alarms.count == 1 })
        XCTAssertTrue(wait(125) { self.state().exercise != "" }, "the quick alarm never rang")
        expectSuccess(within: 90); tapDone()
        XCTAssertTrue(state().alarms.isEmpty, "a quick alarm should remove itself")
        expectQuiet(40)
    }

    func testPracticeCountsAndNothingRings() {
        for name in ["pushup", "dance", "flight"] {
            let before = state().done
            send("practice " + name)
            sleep(14)
            let finish = app.buttons["Finish"].firstMatch
            XCTAssertTrue(finish.waitForExistence(timeout: 20 + slack), "\(name): no Finish button")
            finish.tap()
            let done = app.buttons["Done"].firstMatch
            XCTAssertTrue(done.waitForExistence(timeout: 8 + slack), "\(name): no success screen")
            done.tap()
            sleep(1)
            XCTAssertEqual(state().done, before + 1, "\(name): practice not counted")
        }
        expectQuiet(5)
    }

    /// Every tab opens.
    func testEveryTab() {
        for name in ["Exercises", "Coach", "Stats", "Settings", "Alarms"] {
            let tab = app.buttons.matching(NSPredicate(format: "label == %@", name)).firstMatch
            XCTAssertTrue(tab.waitForExistence(timeout: 5 + slack), "no \(name) tab")
            tab.tap()
            sleep(1.5)
            shoot(name)
            XCTAssertEqual(app.state, .runningForeground)
        }
    }
}
