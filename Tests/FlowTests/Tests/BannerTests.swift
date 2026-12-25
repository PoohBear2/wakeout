import XCTest

/// The rule: whatever turns the alarm off, the Wakeout logo and name are at
/// the very top of the screen while you do it.
final class BannerTests: Flow {
    private static let all = ["flight", "dance", "hunt", "pushup", "squat", "jumpingJack", "plank", "situp", "lunge", "highKnees", "burpee"]
    private static let floor: Set = ["pushup", "plank", "situp"]     // drawn on its side on a phone

    /// There, whole, at the top, a sensible size, and under nothing.
    private func expectBanner(_ what: String, sideways: Bool, file: StaticString = #filePath, line: UInt = #line) {
        let banner = app.descendants(matching: .any)["wakeout-banner"].firstMatch
        XCTAssertTrue(banner.waitForExistence(timeout: 6 + slack), "\(what): no Wakeout banner", file: file, line: line)
        let b = banner.frame, w = app.windows.firstMatch.frame
        XCTAssertTrue(w.contains(b), "\(what): the banner is cut off: \(b) in \(w)", file: file, line: line)
        // On its side, the phone's right edge is the top.
        let gap = sideways ? w.maxX - b.maxX : b.minY - w.minY
        let long = sideways ? b.height : b.width, screen = min(w.width, w.height)
        XCTAssertLessThan(gap, 100, "\(what): the banner is not at the top", file: file, line: line)
        XCTAssertGreaterThan(long / screen, 0.25, "\(what): the banner is too small", file: file, line: line)
        XCTAssertLessThan(long / screen, 0.7, "\(what): the banner is too big", file: file, line: line)
        for button in app.buttons.allElementsBoundByIndex where button.exists && button.isHittable {
            XCTAssertFalse(button.frame.intersects(b.insetBy(dx: 2, dy: 2)), "\(what): “\(button.label)” covers the banner", file: file, line: line)
        }
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "banner \(what)"; shot.lifetime = .keepAlways
        add(shot)
    }
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    func testBannerIsOnEveryChallenge() {
        for e in Self.all {
            send("ring \(e) 40")
            XCTAssertTrue(wait(5 + slack) { self.state().exercise == e }, "\(e) did not come up")
            expectBanner(e, sideways: Self.floor.contains(e) && !isPad)
            send("quiet")
            XCTAssertTrue(wait(5 + slack) { self.state().exercise == "" }, "\(e) did not go away")
        }
    }

    func testBannerIsOnEveryPractice() {
        for e in Self.all {
            send("practice \(e)")
            expectBanner("\(e), practice", sideways: Self.floor.contains(e) && !isPad)
            send("tab alarms")
            XCTAssertTrue(app.descendants(matching: .any)["wakeout-banner"].firstMatch.waitForNonExistence(timeout: 6 + slack), "\(e): practice did not close")
        }
    }

    /// The hunt changes its whole screen on the way: machine, item, camera.
    func testBannerStaysThroughTheHunt() {
        kill(); launch(["-debugHuntPhoto", ProcessInfo.processInfo.environment["HUNT_PHOTOS"] ?? "", "-debugHuntItem", "bottle"])
        send("ring hunt")
        expectBanner("hunt, machine", sideways: false)
        app.buttons["Pull the lever"].firstMatch.tap()
        let open = app.buttons["Open the camera"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 15 + slack), "the machine never landed")
        expectBanner("hunt, item", sideways: false)
        open.tap()
        XCTAssertTrue(app.buttons["Take the photo"].firstMatch.waitForExistence(timeout: 8 + slack), "no camera")
        expectBanner("hunt, camera", sideways: false)
        app.buttons["Take the photo"].firstMatch.tap()
        expectSuccess(within: 20)
        tapDone()
    }
}
