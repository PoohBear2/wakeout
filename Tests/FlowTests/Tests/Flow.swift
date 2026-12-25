import XCTest

/// Drives the real app on a Simulator: taps its screens like a person, and
/// reads what the alarm engine and the SYSTEM's alarm list hold
/// (Documents/state.json and debug.log, written by the app's DEBUG build).
class Flow: XCTestCase {
    static let id = "com.jerryzhou.PushupAlarm"
    let app = XCUIApplication(bundleIdentifier: Flow.id)
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    struct AlarmRow { var id = "", name = "", on = false, time = "", next = 0.0 }
    struct State {
        var ringing = "", exercise = "", success = false, owed = "", wakeCheck = ""
        /// What can be heard: "ring <file>", "practice <file>", "victory <file>" or nothing.
        var sound = "", volumeHeld = false
        var daemon: [String] = [], again = 0, checkNotification = false, done = 0, alarms: [AlarmRow] = []
        func alarm(_ name: String) -> AlarmRow? { alarms.first { $0.name == name } }
        /// What the system still holds for one alarm: its own next ring
        /// ("alarm"), and "ring again" copies ("again").
        func queued(_ id: String, _ kind: String) -> Int { daemon.filter { $0.hasPrefix(id + " " + kind) }.count }
    }

    // MARK: The app's files, seen from the test

    static let documents: URL = {
        let data = URL(fileURLWithPath: ProcessInfo.processInfo.environment["SIMULATOR_SHARED_RESOURCES_DIRECTORY"]!)
        let apps = data.appending(path: "Containers/Data/Application")
        for folder in (try? FileManager.default.contentsOfDirectory(at: apps, includingPropertiesForKeys: nil)) ?? [] {
            let plist = folder.appending(path: ".com.apple.mobile_container_manager.metadata.plist")
            if let d = NSDictionary(contentsOf: plist), d["MCMMetadataIdentifier"] as? String == Flow.id {
                return folder.appending(path: "Documents")
            }
        }
        fatalError("Wakeout is not installed on this simulator")
    }()

    var log: String { (try? String(contentsOf: Self.documents.appending(path: "debug.log"), encoding: .utf8)) ?? "" }
    /// How much of the log there was; `since(mark)` is what came after it.
    func mark() -> Int { log.count }
    func since(_ mark: Int) -> [String] { String(log.dropFirst(mark)).split(separator: "\n").map(String.init) }

    func send(_ command: String, file: StaticString = #filePath, line: UInt = #line) {
        let url = Self.documents.appending(path: "debug.cmd")
        try? (command + "\n").write(to: url, atomically: true, encoding: .utf8)
        XCTAssertTrue(wait(10 + slack) { !FileManager.default.fileExists(atPath: url.path) },
                      "the app did not take “\(command)”", file: file, line: line)
    }

    private static var token = Int(Date().timeIntervalSince1970)
    func state() -> State {
        Self.token += 1
        let token = "\(Self.token)", url = Self.documents.appending(path: "state.json")
        send("state " + token)
        var s = State()
        _ = wait(12 + slack) {
            guard let d = try? Data(contentsOf: url), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  j["token"] as? String == token else { return false }
            s = State(ringing: j["ringing"] as! String, exercise: j["exercise"] as! String, success: j["success"] as! Bool,
                      owed: j["owed"] as! String, wakeCheck: j["wakeCheck"] as! String,
                      sound: j["sound"] as? String ?? "", volumeHeld: j["volumeHeld"] as? Bool ?? false, daemon: j["daemon"] as! [String],
                      again: j["againNotifications"] as! Int, checkNotification: j["wakeCheckNotification"] as! Bool,
                      done: j["done"] as! Int,
                      alarms: (j["alarms"] as! [[String: Any]]).map {
                          AlarmRow(id: $0["id"] as! String, name: $0["name"] as! String, on: $0["on"] as! Bool,
                                   time: $0["time"] as! String, next: $0["next"] as! Double) })
            return true
        }
        return s
    }

    // MARK: Launching and closing

    /// Somebody who does the exercise properly unless told otherwise.
    func launch(_ extra: [String] = [], pose: String = "good") {
        looked = mark()
        app.launchArguments = ["-onboarded.v1", "YES", "-debugPro", "1", "-debugRemote", "1", "-debugLanguage", "en",
                               "-simulatePose", pose] + extra
        // An overloaded Mac sometimes fails to open the app at all. That says
        // nothing about the app, so it gets two more goes; a crash does not
        // look like this (the app opens, and is then gone).
        for go in 1...3 {
            simulatorGaveUp = false
            mayGiveUp = go < 3
            app.launch()
            let open = simulatorGaveUp ? false : app.state == .runningForeground || app.wait(for: .runningForeground, timeout: 10 + slack)
            mayGiveUp = false
            if open { break }
            guard simulatorGaveUp, go < 3 else { XCTFail("the app did not open"); break }
            print("⏳ the simulator could not open the app, go \(go)")
            sleep(10)
        }
        for _ in 0..<2 {      // the system's own "allow alarms / notifications?"
            let allow = springboard.buttons["Allow"].firstMatch
            if allow.waitForExistence(timeout: 1.5) { allow.tap() }
        }
    }

    private var mayGiveUp = false, simulatorGaveUp = false
    override func record(_ issue: XCTIssue) {
        let text = issue.compactDescription
        if mayGiveUp, ["Failed to launch", "does not have a process ID", "Timed out attempting to launch"].contains(where: text.contains) {
            simulatorGaveUp = true
        } else {
            super.record(issue)
        }
    }

    /// Closed the hard way: no goodbye code runs.
    func kill() { app.terminate() }

    /// Closed the way people do it: the app switcher, swiped up.
    func swipeAway(file: StaticString = #filePath, line: UInt = #line) {
        let bottom = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.999))
        let middle = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55))
        bottom.press(forDuration: 0.05, thenDragTo: middle, withVelocity: .slow, thenHoldForDuration: 0.8)
        let card = springboard.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "card:\(Flow.id)")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 5), "the app switcher did not open", file: file, line: line)
        card.swipeUp(velocity: .fast)
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 8), "still running after the swipe", file: file, line: line)
        XCUIDevice.shared.press(.home)
    }

    /// iOS 27 Simulators refuse alarms without ever showing the prompt
    /// (developer.apple.com/forums/thread/849449). Switched on the way a
    /// person who said no would do it: the app's own card → Settings.
    func allowAlarms() {
        // Never asked yet: the card's own button asks, for alarms and camera.
        if app.staticTexts["Your alarms can’t ring"].firstMatch.waitForExistence(timeout: 3), app.buttons["Continue"].firstMatch.exists {
            app.buttons["Continue"].firstMatch.tap()
            for _ in 0..<3 {
                let allow = springboard.buttons["Allow"].firstMatch
                if allow.waitForExistence(timeout: 3) { allow.tap() }
            }
        }
        let open = app.buttons["Open Settings"].firstMatch
        guard app.staticTexts["Your alarms can’t ring"].firstMatch.waitForExistence(timeout: 4),
              open.waitForExistence(timeout: 4) else { return }     // already allowed
        open.tap()
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        let alarms = settings.switches.matching(NSPredicate(format: "label CONTAINS[c] 'alarm'")).firstMatch
        if !alarms.waitForExistence(timeout: 8) {
            // A simulator's Settings may open on its front page: Apps → Wakeout.
            for row in ["Apps", "Wakeout"] {
                let button = settings.buttons[row].firstMatch
                for _ in 0..<6 where !(button.exists && button.isHittable) { settings.swipeUp() }
                button.tap()
            }
        }
        XCTAssertTrue(alarms.waitForExistence(timeout: 15), "“Open Settings” did not lead to the alarm switch: \(settings.debugDescription)")
        for _ in 0..<4 where alarms.value as? String == "0" {      // the switch, not the row around it
            alarms.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5)).withOffset(CGVector(dx: -48, dy: 0)).tap()
            sleep(2)
        }
        app.activate()
        // (The button may stay for the camera, which a simulator does not have.)
        XCTAssertTrue(app.staticTexts["Your alarms can’t ring"].firstMatch.waitForNonExistence(timeout: 10), "alarms are allowed, but the app still says they can't ring")
    }

    private static var askedForBanners = false
    override func setUp() {
        continueAfterFailure = false
        launch()
        if !Self.askedForBanners {      // the "alarm still on" banners need permission
            Self.askedForBanners = true
            send("notify")
            let allow = springboard.buttons["Allow"].firstMatch
            if allow.waitForExistence(timeout: 3) { allow.tap() }
            allowAlarms()
        }
        clean()
    }

    /// No alarms, nothing ringing, nothing queued.
    func clean() {
        let s = state()
        if s.ringing != "" || s.success || s.exercise != "" { send("quiet") }
        send("alarms-clear")
        XCTAssertTrue(wait(15 + slack) { self.state().daemon.isEmpty }, "could not start clean: \(state())")
    }

    override func tearDown() {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.lifetime = .keepAlways
        add(shot)
    }

    // MARK: Waiting and checking

    @discardableResult
    func wait(_ seconds: TimeInterval, until done: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        repeat {
            if done() { return true }
            Thread.sleep(forTimeInterval: 0.25)
        } while Date() < end
        return false
    }

    /// Minutes from now for the soonest ring that leaves time to set it up.
    var soon: Int { Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 60) > 48 ? 2 : 1 }
    /// The clock time that many minutes from now, on the minute.
    func moment(_ minutes: Int) -> Date {
        Date(timeIntervalSince1970: ((Date().timeIntervalSince1970 / 60).rounded(.down) + Double(minutes)) * 60)
    }
    func sleep(_ seconds: TimeInterval) { Thread.sleep(forTimeInterval: max(0, seconds)) }
    func sleep(until date: Date) { sleep(date.timeIntervalSinceNow) }

    /// Extra patience on a busy Mac (FLOW_SLACK, seconds): there, asking the
    /// app how it is doing can itself take longer than the ring took to start.
    let slack = TimeInterval(ProcessInfo.processInfo.environment["FLOW_SLACK"] ?? "") ?? 0

    /// The challenge comes up for this alarm.
    func expectRing(_ name: String, by date: Date, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(wait(date.timeIntervalSinceNow + slack) {
            let s = self.state()
            if s.ringing == name { return true }
            // Rung AND beaten already, while a slow Mac was still opening the
            // app or answering: the app's own log has it.
            guard s.success, let id = s.alarm(name)?.id else { return false }
            return self.since(self.looked).contains { $0.contains("beginRinging \(id)") }
        }, "\(name) never rang: \(state())", file: file, line: line)
        looked = mark()
    }
    /// The log up to here has been accounted for (a ring in it is an old one).
    private var looked = 0
    func expectSuccess(within seconds: TimeInterval = 75, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(wait(seconds + slack) { self.state().success }, "the challenge was never finished: \(state())", file: file, line: line)
    }
    func tapDone(file: StaticString = #filePath, line: UInt = #line) {
        let done = app.buttons["Done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 8), "no Done button", file: file, line: line)
        done.tap()
        XCTAssertTrue(wait(6 + slack) { !self.state().success }, "Done did not close the success screen", file: file, line: line)
    }

    /// Nothing rings for `seconds`, and nothing is queued to ring later —
    /// except the regular next ring of the alarms named in `keep`.
    func expectQuiet(_ seconds: TimeInterval, except keep: [String] = [], file: StaticString = #filePath, line: UInt = #line) {
        let from = mark(), end = Date().addingTimeInterval(seconds)
        while Date() < end {
            let rang = since(from).filter { $0.contains("beginRinging") || $0.contains(" alerting") }
            XCTAssertTrue(rang.isEmpty, "ROGUE RING: \(rang)", file: file, line: line)
            Thread.sleep(forTimeInterval: 1)
        }
        let s = state()
        XCTAssertEqual(s.ringing, "", "something is ringing", file: file, line: line)
        XCTAssertEqual(s.again, 0, "\(s.again) “alarm still on” notifications are queued", file: file, line: line)
        let wanted = Set(s.alarms.filter { keep.contains($0.name) }.map(\.id))
        let rogue = s.daemon.filter { !($0.contains(" alarm ") && wanted.contains(String($0.prefix(36)))) }
        XCTAssertTrue(rogue.isEmpty, "ROGUE RINGS queued in the system: \(rogue)", file: file, line: line)
    }

    /// With the app closed: how many rings the system still held when the
    /// app opened again (the first list it hands over, before any tidying).
    func queuedWhileClosed(_ relaunch: () -> Void) -> Int {
        let from = mark()
        relaunch()
        var count = -1
        wait(10) {
            guard let first = self.since(from).first(where: { $0.contains("update: [") }) else { return false }
            count = first.contains("update: []") ? 0 : first.components(separatedBy: ", ").count
            return true
        }
        return count
    }
}
