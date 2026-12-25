import XCTest

/// The rule: whatever turns the alarm off, the Wakeout logo and name are at
/// the very top of the screen while you do it.
final class BannerTests: Flow {
    private static let all = ["flight", "dance", "hunt", "pushup", "squat", "jumpingJack", "plank", "situp", "lunge", "highKnees", "burpee"]
    private static let floor: Set = ["pushup", "plank", "situp"]     // drawn on its side on a phone

    /// There, whole, at the top, a sensible size, and under nothing.
    private func expectBanner(_ what: String, sideways: Bool, camera: Bool = true, phone: Bool = !(UIDevice.current.userInterfaceIdiom == .pad), file: StaticString = #filePath, line: UInt = #line) {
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
        if camera {     // below it, down to the bottom; whole, unless it fills an upright phone
            let picture = app.descendants(matching: .any)["camera-picture"].firstMatch
            XCTAssertTrue(picture.waitForExistence(timeout: 4 + slack), "\(what): no camera picture", file: file, line: line)
            let p = picture.frame
            XCTAssertTrue(w.insetBy(dx: -1, dy: -1).contains(p), "\(what): the camera picture is cut off: \(p) in \(w)", file: file, line: line)
            XCTAssertFalse(p.intersects(b), "\(what): the banner lies on the camera picture: \(b), \(p)", file: file, line: line)
            XCTAssertGreaterThan(p.width / w.width, 0.75, "\(what): the camera picture is small: \(p) in \(w)", file: file, line: line)
            if phone {
                XCTAssertEqual(p.maxY, w.maxY, accuracy: 1, "\(what): the picture does not reach the bottom: \(p) in \(w)", file: file, line: line)
                XCTAssertEqual(p.minX, w.minX, accuracy: 1, "\(what): the picture does not reach the side: \(p) in \(w)", file: file, line: line)
            }
            if phone, !sideways {
                XCTAssertEqual(p.width, w.width, accuracy: 1, "\(what): the picture is not full width: \(p) in \(w)", file: file, line: line)
            } else {
                XCTAssertEqual(min(p.width, p.height) / max(p.width, p.height), 0.75, accuracy: 0.01, "\(what): not the camera's own shape", file: file, line: line)
            }
        }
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
            expectBanner(e, sideways: Self.floor.contains(e) && !isPad, camera: e != "hunt")
            send("quiet")
            XCTAssertTrue(wait(5 + slack) { self.state().exercise == "" }, "\(e) did not go away")
        }
    }

    func testBannerIsOnEveryPractice() {
        for e in Self.all {
            send("practice \(e)")
            expectBanner("\(e), practice", sideways: Self.floor.contains(e) && !isPad, camera: e != "hunt")
            send("tab alarms")
            XCTAssertTrue(app.descendants(matching: .any)["wakeout-banner"].firstMatch.waitForNonExistence(timeout: 6 + slack), "\(e): practice did not close")
        }
    }

    /// The same on an iPad with the app laid out as on an iPhone, large and
    /// small (`phone` in DebugHooks): banner on top, the whole picture below.
    func testBannerAtPhoneSizes() throws {
        try XCTSkipUnless(isPad, "a phone is a phone already")
        for size in ["440 956", "375 667"] {
            send("phone \(size)")
            for e in Self.all {
                send("ring \(e) 40")
                XCTAssertTrue(wait(5 + slack) { self.state().exercise == e }, "\(e) did not come up")
                Thread.sleep(forTimeInterval: 0.6)
                expectBanner("\(e) at \(size)", sideways: Self.floor.contains(e), camera: e != "hunt", phone: true)
                send("quiet")
                XCTAssertTrue(wait(5 + slack) { self.state().exercise == "" }, "\(e) did not go away")
            }
        }
        send("phone")
    }

    /// The hunt changes its whole screen on the way: machine, item, camera.
    func testBannerStaysThroughTheHunt() {
        kill(); launch(["-debugHuntPhoto", ProcessInfo.processInfo.environment["HUNT_PHOTOS"] ?? "", "-debugHuntItem", "bottle"])
        send("ring hunt")
        expectBanner("hunt, machine", sideways: false, camera: false)
        app.buttons["Pull the lever"].firstMatch.tap()
        let open = app.buttons["Open the camera"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 15 + slack), "the machine never landed")
        expectBanner("hunt, item", sideways: false, camera: false)
        open.tap()
        XCTAssertTrue(app.buttons["Take the photo"].firstMatch.waitForExistence(timeout: 8 + slack), "no camera")
        expectBanner("hunt, camera", sideways: false)
        app.buttons["Take the photo"].firstMatch.tap()
        expectSuccess(within: 20)
        tapDone()
    }
}
