#if DEBUG
import SwiftUI
import UserNotifications

/// Launch-argument hooks for driving the app without touching it — used to
/// screenshot and smoke-test every screen from the command line (and handy
/// in Xcode's scheme arguments). DEBUG builds only; none of this ships.
///
///     xcrun simctl launch booted com.jerryzhou.PushupAlarm \
///         -onboarded.v1 YES -debugSeed 1 -debugTab coach
///
///   -onboarded.v1 YES          skip onboarding (it's an @AppStorage key).
///                              On its own this now lands on the PAYWALL:
///                              there is no free tier. Add -debugPro 1 (or
///                              buy a plan with the local StoreKit file) to
///                              get into the app.
///   -debugSeed 1               add an alarm, a week of sessions and reviews
///   -debugShowcase 1           App Store screenshot data: three alarms, a
///                              23-day streak, six weeks of sessions
///   -debugSeason <name>        pin a season (a `Season` raw value, e.g.
///                              classic), exactly as Settings → Look does
///   -debugPro 1                behave as a subscriber: the one way past the
///                              paywall without a purchase (DEBUG only)
///   -debugTab <name>           alarms | exercises | coach | stats | settings
///   -debugPaywall <context>    show the paywall whatever the entitlement
///                              (onboarding | lapsed; anything else is
///                              treated as onboarding)
///   -debugPractice <exercise>  start a practice session
///   -debugRing <exercise>      ring an alarm with that exercise right now
///   -debugCelebrate <exercise> show the success screen for that exercise
///   -debugAlarmInMinutes <n>   add a REAL one-off alarm n minutes from now
///                              (3 reps; -debugAlarmExercise picks the move)
///                              so the system alarm → challenge path can be
///                              watched end to end
///   -debugRealarm <n>          after each of the next n rings ends, EDIT that
///                              same debug alarm to the next minute and
///                              switch it back on (-debugRealarmDelay <sec>
///                              after the ring ends, default 3): the
///                              "finish it, change it, it must ring again" path
///   -debugRingWakeCheck <min>  …with a wake-up check that many minutes out
///   -debugStopIntentOnAlert <s> when a system alert is left ringing with the
///                              app in the BACKGROUND, act s seconds later
///                              exactly as the alert's stop control does
///                              (the Simulator shows no alert to press):
///                              the alert is stopped and the stop intent's
///                              own code runs in the background
///   -debugTraceVolume 1        print the ring volume every 0.5 s
///   -debugImportSound <path>   import that audio file exactly as the sound
///                              picker does (the result is logged)
///   -debugRingSound <id>       the sound for -debugRing / -debugAlarmInMinutes
///                              ("imported" = the newest imported song)
///   -debugScreen <name>        editor | sounds | exercise | quick | picker
///   -debugWakeCheck <seconds>  start a wake-up check due in that many seconds
///   -debugLanguage <code>      pick a language exactly as the Settings
///                              picker does (en es fr de pt zh ja hi)
///   -debugSwitchLanguage <code> switch to it 4 s after launch, live
///   -simulatePose <mode>       good | sloppy | idle (see ExerciseDetector);
///                              the games also take wave (one arm waves, the
///                              body stands still), away (nobody in the
///                              picture), leaving (steps out now and then)
///                              and drag (your finger moves the
///                              synthetic person's head)
///   -debugCameraVideo <path>   play that video as the camera, through the
///                              real pose model (DebugCameraVideo)
///   -debugHuntPhoto <path>     the item hunt's shutter takes this file, or
///                              <item>_1.jpg from this folder; with
///                              -debugHuntItem <item>, -debugHuntAuto 1 and
///                              -debugHuntWrongFirst 1 (HuntCamera)
///   -simulateFraming <cut>     noFeet | close | noHead: part of the synthetic
///                              person is outside the picture (ExerciseDetector)
///   -debugOnboardingTry <ex>   onboarding's "try it" challenge for an exercise
///
/// NEVER pass the app's own storage keys (e.g. -appLanguage.v1) as launch
/// arguments: an argument outranks the saved value on every read, so the
/// in-app setting would appear stuck for as long as that process lives.
enum DebugHooks {
    private static var stoppedAlerts = Set<UUID>()

    /// See `-debugStopIntentOnAlert`.
    @MainActor
    static func alertLeftRinging(_ id: UUID) {
        let delay = UserDefaults.standard.double(forKey: "debugStopIntentOnAlert")
        guard delay > 0, stoppedAlerts.insert(id).inserted else { return }
        let task = UIApplication.shared.beginBackgroundTask()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            log("🧪 simulating the alert's stop control for \(id)")
            #if canImport(AlarmKit)
            if #available(iOS 26.0, *) {
                AlarmKitScheduler.shared.stop(alarmID: id)
                await RearmOnStopIntent.alertStopped(alarmID: id.uuidString)
            }
            #endif
            UIApplication.shared.endBackgroundTask(task)
        }
    }

    /// Append a line to Documents/debug.log (and print it): the Simulator's
    /// stdout is not reliably readable from the command line, a file is.
    static func log(_ line: String) {
        print(line)
        guard let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let url = dir.appendingPathComponent("debug.log")
        let stamp = String(format: "%.3f", Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 1000))
        let data = Data("\(stamp) \(line)\n".utf8)
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(data); try? h.close()
        } else {
            try? data.write(to: url)
        }
    }

    /// `-debugHangWatch 1`: log every main-thread stall over 80 ms, with the
    /// last `mark` reached, so "the button didn't respond" has a number.
    nonisolated(unsafe) static var lastMark = "launch"
    static func mark(_ name: String) {
        lastMark = name
        if UserDefaults.standard.bool(forKey: "debugHangWatch") { log("mark \(name)") }
    }
    static func startHangWatch() {
        guard UserDefaults.standard.bool(forKey: "debugHangWatch") else { return }
        Thread.detachNewThread {
            while true {
                let sent = CFAbsoluteTimeGetCurrent()
                let done = DispatchSemaphore(value: 0)
                DispatchQueue.main.async { done.signal() }
                done.wait()
                let waited = CFAbsoluteTimeGetCurrent() - sent
                if waited > 0.08 {
                    let line = String(format: "STALL %.0f ms after '%@'", waited * 1000, lastMark)
                    DispatchQueue.main.async { log(line) }
                }
                Thread.sleep(forTimeInterval: 0.02)
            }
        }
    }

    private static func string(_ key: String) -> String? {
        UserDefaults.standard.string(forKey: key)
    }

    static var forcePro: Bool { UserDefaults.standard.bool(forKey: "debugPro") }

    /// `-debugPaywall <context>`: the root shows the paywall, as that context.
    static var forcedPaywall: PaywallContext? {
        string("debugPaywall").map { PaywallContext(rawValue: $0) ?? .onboarding }
    }

    private static var realarmsLeft = 0
    private static var realarmWatch: Any?

    private static var remote: Timer?
    static let showScreen = Notification.Name("debug.showScreen")
    static let showOnboarding = Notification.Name("debug.showOnboarding")

    /// `-debugRemote 1`: do what a file `Documents/debug.cmd` says, one
    /// command a line, so that a walk through every screen needs one launch.
    @MainActor
    private static func startRemote(router: AppRouter, store: AlarmStore, stats: StatsStore, engine: AlarmEngine) {
        guard UserDefaults.standard.bool(forKey: "debugRemote"), remote == nil else { return }
        let file = URL.documentsDirectory.appending(path: "debug.cmd")
        try? FileManager.default.removeItem(at: file)
        remote = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { _ in
            MainActor.assumeIsolated {
                if small { squeeze() }
                if phone != nil { fitPhone() }
                guard let text = try? String(contentsOf: file, encoding: .utf8), text.hasSuffix("\n") else { return }
                try? FileManager.default.removeItem(at: file)
                for line in text.split(separator: "\n") {
                    let words = line.split(separator: " ").map(String.init), arg = words.count > 1 ? words[1] : ""
                    let defaults = UserDefaults.standard
                    switch words[0] {
                    case "tab":
                        NotificationCenter.default.post(name: showScreen, object: nil)
                        router.practice = nil
                        router.tab = ["exercises": .exercises, "coach": .coach, "stats": .stats, "settings": .settings][arg] ?? .alarms
                    case "screen":
                        if words.count > 2 { defaults.set(words[2], forKey: "debugExercise") }
                        NotificationCenter.default.post(name: showScreen, object: arg)
                    case "scroll":  scrollFront(by: Double(arg) ?? 0)
                    case "season":  defaults.set(arg, forKey: Season.overrideKey)
                    case "theme":   defaults.set(arg, forKey: AppSettings.appTheme)
                    case "lang":    if let l = AppLanguage(rawValue: arg) { L10n.shared.language = l }
                    case "seed":    seed(store: store, stats: stats)
                    case "pose":    defaults.set(arg, forKey: "simulatePose")
                    case "practice": router.practice = Exercise(rawValue: arg)
                    case "card":      // the picture Share sends, as Documents/card.png
                        try? ShareCardRenderer.uiImage(headline: L("%@ done", Exercise.pushup.amountText(12)), streak: 9, totalPushups: 1234)?
                            .pngData()?.write(to: URL.documentsDirectory.appendingPathComponent("card.png"))
                    case "celebrate":
                        // `celebrate squat 5`: with a wake-up check in 5 minutes.
                        if let e = Exercise(rawValue: arg) { engine.debugCelebrate(e, wakeCheck: Int(words.count > 2 ? words[2] : "") ?? 0) }
                    case "ring":
                        if let e = Exercise(rawValue: arg) {
                            var alarm = Alarm(hour: 7, minute: 0, difficulty: .beginner, exercise: e)
                            alarm.amount = Int(words.count > 2 ? words[2] : "") ?? e.defaultAmount(for: .beginner)
                            alarm.label = "A"
                            if let flag = words.last, flag.hasPrefix("song=") { alarm.song = song(from: flag) }
                            engine.debugRing(alarm)
                        }
                    case "quiet":
                        if let ringing = engine.ringingAlarm {
                            if engine.completion != nil { engine.finishCelebration() } else { engine.graceExit(for: ringing) }
                        }
                    case "onboard":
                        defaults.set(Int(arg) ?? 0, forKey: "debugOnboardingPage")
                        NotificationCenter.default.post(name: showScreen, object: nil)
                        defaults.set(false, forKey: AppSettings.onboarded)
                        NotificationCenter.default.post(name: showOnboarding, object: nil)
                    case "small":   small = arg == "1"; squeeze()
                    case "phone":   phone = words.count > 2 ? CGSize(width: Double(arg) ?? 393, height: Double(words[2]) ?? 852) : nil; fitPhone()
                    case "app":     defaults.set(true, forKey: AppSettings.onboarded)
                    // Alarms, for Tests/FlowTests. They are found again by name.
                    case "alarm":   addTestAlarm(words, to: store)
                    case "alarm-off", "alarm-on", "alarm-delete", "alarm-in":
                        guard var alarm = store.alarms.first(where: { $0.label == arg }) else {
                            log("🧪 no alarm called \(arg)"); break
                        }
                        switch words[0] {
                        case "alarm-delete": store.delete(alarm)
                        case "alarm-in":     // edited to ring that many minutes from now
                            setTime(of: &alarm, minutesFromNow: Int(words.count > 2 ? words[2] : "") ?? 1)
                            alarm.isEnabled = true
                            store.update(alarm)
                        default:
                            if alarm.isEnabled != (words[0] == "alarm-on") { store.toggle(alarm) }
                        }
                    case "alarms-clear": store.alarms.forEach { store.delete($0) }
                    case "awake":   engine.confirmAwake()
                    case "interrupt": RingtonePlayer.shared.debugInterrupt()
                    case "notify":  UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
                    case "state":   Task { @MainActor in await writeState(token: arg, store: store, stats: stats, engine: engine) }
                    default:        log("🧪 unknown command \(line)")
                    }
                }
            }
        }
    }

    /// `song=<track id>`, or `song=imported`: the first song of the user's own.
    private static func song(from flag: String) -> String {
        let song = String(flag.dropFirst(5))
        return song == "imported" ? (AlarmSound.custom.first?.id ?? "none imported") : song
    }

    private static func setTime(of alarm: inout Alarm, minutesFromNow minutes: Int) {
        let c = Calendar.current.dateComponents([.hour, .minute], from: Date().addingTimeInterval(TimeInterval(minutes * 60)))
        alarm.hour = c.hour ?? 7
        alarm.minute = c.minute ?? 0
    }

    /// `alarm <name> <exercise> <amount> <minutes from now> [check=<min>] [song=<id>] [daily]`
    @MainActor
    private static func addTestAlarm(_ words: [String], to store: AlarmStore) {
        guard words.count > 4, let exercise = Exercise(rawValue: words[2]) else { return log("🧪 bad alarm \(words)") }
        var alarm = Alarm(hour: 7, minute: 0, difficulty: .beginner, exercise: exercise)
        setTime(of: &alarm, minutesFromNow: Int(words[4]) ?? 1)
        alarm.label = words[1]
        alarm.amount = Int(words[3]) ?? exercise.defaultAmount(for: .beginner)
        for flag in words.dropFirst(5) {
            if flag == "daily" { alarm.repeatDays = Set(Weekday.allCases) }
            if flag == "surprise" { alarm.surprise = true }
            if flag.hasPrefix("check=") { alarm.wakeCheckMinutes = Int(flag.dropFirst(6)) ?? 0 }
            if flag.hasPrefix("song=") { alarm.song = song(from: flag) }
        }
        store.add(alarm)
    }

    /// `state <token>`: everything an alarm test has to know, as
    /// Documents/state.json — above all what the SYSTEM still has queued,
    /// which is what rings when the app is closed.
    @MainActor
    private static func writeState(token: String, store: AlarmStore, stats: StatsStore, engine: AlarmEngine) async {
        var daemon: [String] = []
        #if canImport(AlarmKit)
        if #available(iOS 26.0, *) { daemon = await AlarmKitScheduler.shared.debugRegistrations() }
        #endif
        let pending = await UNUserNotificationCenter.current().pendingNotificationRequests().map(\.identifier)
        let state: [String: Any] = [
            "token": token,
            "ringing": engine.challengeIsUp ? (engine.ringingAlarm?.label ?? "") : "",
            "exercise": engine.challengeIsUp ? (engine.ringingAlarm?.exercise.rawValue ?? "") : "",
            "success": engine.completion != nil && engine.ringingAlarm != nil,
            "sound": RingtonePlayer.shared.debugNowPlaying,
            "volumeHeld": SystemVolume.shared.isLocked,
            "owed": engine.unsatisfiedAlarmID?.uuidString ?? "",
            "wakeCheck": engine.wakeCheck.map { check in store.alarms.first { $0.id == check.alarmID }?.label ?? "gone" } ?? "",
            "daemon": daemon,
            "againNotifications": pending.filter { $0.hasPrefix("rering-") }.count,
            "wakeCheckNotification": pending.contains("wake-check"),
            "done": stats.events.filter(\.isCompleted).count,
            "alarms": store.alarms.map { ["id": $0.id.uuidString, "name": $0.label, "on": $0.isEnabled, "time": String(format: "%02d:%02d", $0.hour, $0.minute),
                                          "next": $0.nextFireDate()?.timeIntervalSince1970 ?? 0] as [String: Any] },
        ]
        if let data = try? JSONSerialization.data(withJSONObject: state, options: [.sortedKeys, .prettyPrinted]) {
            try? data.write(to: URL.documentsDirectory.appending(path: "state.json"), options: .atomic)
        }
    }

    /// `phone 440 956`: on an iPad, the app in a window the size of an iPhone
    /// and laid out as on one, its notch and home bar included. `phone` ends it.
    static var phone: CGSize?
    @MainActor
    private static func fitPhone() {
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            let all = scene.screen.bounds
            for window in scene.windows where !window.isHidden {
                let want = phone.map { CGRect(x: ((all.width - $0.width) / 2).rounded(), y: ((all.height - $0.height) / 2).rounded(), width: $0.width, height: $0.height) } ?? all
                if window.frame != want { window.frame = want; window.clipsToBounds = true }
                let notch = (phone?.height ?? 0) > 700
                var top = window.rootViewController
                while let v = top {
                    // What the system itself keeps free, without what is added here.
                    let all = v.view.safeAreaInsets, mine = v.additionalSafeAreaInsets
                    let inset = phone == nil ? UIEdgeInsets.zero
                        : UIEdgeInsets(top: (notch ? 59 : 20) - (all.top - mine.top), left: 0,
                                       bottom: (notch ? 34 : 0) - (all.bottom - mine.bottom), right: 0)
                    if v.additionalSafeAreaInsets != inset { v.additionalSafeAreaInsets = inset }
                    top = v.presentedViewController
                }
            }
        }
    }

    /// `small 1`: every screen gets only the room an iPhone SE has
    /// (375 × 647 below the clock), whatever phone this is.
    private static var small = false
    @MainActor
    private static func squeeze() {
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for window in scene.windows where !window.isHidden {
                let own = window.safeAreaInsets, all = window.bounds
                let side = max(0, (all.width - 375) / 2), low = max(0, all.height - own.top - own.bottom - 647)
                let want = small ? UIEdgeInsets(top: 0, left: side, bottom: low, right: side) : .zero
                var top = window.rootViewController
                while let v = top {
                    if v.additionalSafeAreaInsets != want { v.additionalSafeAreaInsets = want }
                    top = v.presentedViewController
                }
            }
        }
    }

    @MainActor
    private static func scrollFront(by points: CGFloat) {
        func tallest(in view: UIView) -> UIScrollView? {
            var best: UIScrollView?
            if let s = view as? UIScrollView, s.contentSize.height > s.bounds.height + 1 { best = s }
            for sub in view.subviews where !sub.isHidden && !(sub is UIPickerView) {
                if let s = tallest(in: sub), s.bounds.height > (best?.bounds.height ?? 0) { best = s }
            }
            return best
        }
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            guard let window = scene.windows.last(where: { !$0.isHidden }), var top = window.rootViewController else { continue }
            while let next = top.presentedViewController { top = next }
            guard let s = tallest(in: top.view) else { continue }
            let end = s.contentSize.height + s.adjustedContentInset.bottom - s.bounds.height
            s.setContentOffset(CGPoint(x: 0, y: min(points, max(0, end))), animated: false)
        }
    }

    /// A sheet to open at launch, if asked for.
    static var screen: String? { string("debugScreen") }

    @MainActor
    static func apply(router: AppRouter, store: AlarmStore, stats: StatsStore, engine: AlarmEngine) {
        startHangWatch()
        startRemote(router: router, store: store, stats: stats, engine: engine)
        // `-debugScroll N`: scroll whatever is in front down by N points.
        let scroll = UserDefaults.standard.double(forKey: "debugScroll")
        if scroll > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { scrollFront(by: scroll) }
        }
        // `-debugDoneAfter N`: tap the success screen's Done N seconds after it appears.
        if UserDefaults.standard.bool(forKey: "debugSeed") { seed(store: store, stats: stats) }
        if UserDefaults.standard.bool(forKey: "debugShowcase") { showcase(store: store, stats: stats) }
        if let raw = string("debugSeason"), Season(rawValue: raw) != nil,
           UserDefaults.standard.string(forKey: Season.overrideKey) != raw {
            UserDefaults.standard.set(raw, forKey: Season.overrideKey)
        }
        if let raw = string("debugLanguage"), let lang = AppLanguage(rawValue: raw),
           L10n.shared.language != lang {
            L10n.shared.language = lang
        }
        if let raw = string("debugSwitchLanguage"), let lang = AppLanguage(rawValue: raw),
           L10n.shared.language != lang {
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { L10n.shared.language = lang }
        }

        switch string("debugTab") {
        case "exercises": router.tab = .exercises
        case "coach":     router.tab = .coach
        case "stats":     router.tab = .stats
        case "settings":  router.tab = .settings
        default: break
        }
        if let raw = string("debugPractice"), let exercise = Exercise(rawValue: raw) {
            router.practice = exercise
        }
        if let path = string("debugImportSound") {
            do {
                let sound = try AlarmSound.importCustom(from: URL(fileURLWithPath: path))
                log("🎵 imported \(sound.id)")
            } catch {
                log("🎵 import REFUSED: \((error as? LocalizedError)?.errorDescription ?? "\(error)")")
            }
        }
        let ringSound: String? = string("debugRingSound").map { $0 == "imported" ? (AlarmSound.custom.first?.id ?? "custom:none") : $0 }
        let inMinutes = UserDefaults.standard.integer(forKey: "debugAlarmInMinutes")
        if inMinutes > 0 {
            let fire = Date().addingTimeInterval(TimeInterval(inMinutes * 60))
            let c = Calendar.current.dateComponents([.hour, .minute], from: fire)
            let exercise = Exercise(rawValue: string("debugAlarmExercise") ?? "") ?? .squat
            var alarm = Alarm(hour: c.hour ?? 7, minute: c.minute ?? 0, difficulty: .beginner, exercise: exercise)
            alarm.amount = exercise.kind == .hold ? 10 : 3
            alarm.label = "🧪 Debug alarm"
            if let ringSound { alarm.sound = ringSound }
            store.add(alarm)
            log("🧪 debug alarm \(alarm.id) added for \(c.hour ?? 0):\(String(format: "%02d", c.minute ?? 0))")
        }
        realarmsLeft = UserDefaults.standard.integer(forKey: "debugRealarm")
        if realarmsLeft > 0 {
            let delay = max(0.5, UserDefaults.standard.double(forKey: "debugRealarmDelay") == 0
                            ? 3 : UserDefaults.standard.double(forKey: "debugRealarmDelay"))
            var wasRinging = false
            realarmWatch = engine.$ringingAlarm.sink { ringing in
                defer { wasRinging = ringing != nil }
                guard wasRinging, ringing == nil, realarmsLeft > 0 else { return }
                realarmsLeft -= 1
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    guard var alarm = store.alarms.first(where: { $0.label == "🧪 Debug alarm" }) else {
                        log("🧪 re-alarm: the debug alarm is gone"); return
                    }
                    // The next minute — or the one after, if that is only moments away.
                    let fire = Date().addingTimeInterval(Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 60) > 50 ? 70 : 60)
                    let c = Calendar.current.dateComponents([.hour, .minute], from: fire)
                    alarm.hour = c.hour ?? 7
                    alarm.minute = c.minute ?? 0
                    alarm.isEnabled = true
                    store.update(alarm)
                    log("🧪 re-alarm: \(alarm.id) edited to \(alarm.hour):\(String(format: "%02d", alarm.minute)), switched on")
                }
            }
        }
        if let raw = string("debugCelebrate"), let exercise = Exercise(rawValue: raw) {
            // Straight to the success screen of an alarm that was just beaten.
            engine.debugCelebrate(exercise)
        }
        if let raw = string("debugRing"), let exercise = Exercise(rawValue: raw) {
            var alarm = Alarm(hour: 7, minute: 0, difficulty: .standard, exercise: exercise)
            alarm.amount = exercise.kind == .hold ? 20 : min(6, exercise.defaultAmount(for: .standard))
            alarm.wakeCheckMinutes = UserDefaults.standard.integer(forKey: "debugRingWakeCheck")
            if let ringSound { alarm.sound = ringSound }
            log("🎵 debug ring with sound \(alarm.sound) → \(AlarmSound.resolve(alarm.sound).fileName); pro=\(StoreManager.shared.isPro)")
            engine.debugRing(alarm)
        }
        // `-debugConfirmAwakeAfter N`: answer "I'm up" N seconds after launch.
        let confirm = UserDefaults.standard.double(forKey: "debugConfirmAwakeAfter")
        if confirm > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + confirm) { engine.confirmAwake() }
        }
        let wake = UserDefaults.standard.double(forKey: "debugWakeCheck")
        if wake > 0 { engine.debugStartWakeCheck(dueIn: wake) }
    }

    /// App Store screenshot data: an established user. Three alarms, a
    /// 23-day streak (best 23), two missed mornings six weeks back, and a
    /// coach review for each of the last twelve days. Only into an empty
    /// install.
    @MainActor
    private static func showcase(store: AlarmStore, stats: StatsStore) {
        if store.wakeAlarms.isEmpty {
            var weekday = Alarm(hour: 6, minute: 30,
                                repeatDays: [.monday, .tuesday, .wednesday, .thursday, .friday],
                                difficulty: .standard, pushupCount: 20, exercise: .pushup)
            weekday.label = "☀️ Up and at it"
            store.add(weekday)
            var weekend = Alarm(hour: 8, minute: 0, repeatDays: [.saturday, .sunday],
                                difficulty: .standard, pushupCount: 15, exercise: .squat)
            weekend.label = "🥞 Weekend"
            store.add(weekend)
            var late = Alarm(hour: 9, minute: 15, difficulty: .standard, exercise: .jumpingJack)
            late.surprise = true
            store.add(late)
        }
        guard stats.events.isEmpty else { return }
        let cal = Calendar.current
        let alarmID = store.wakeAlarms.first?.id ?? UUID()
        // (exercise, amount) by day, cycling; day 0 is today.
        let cycle: [(Exercise, Int)] = [
            (.pushup, 20), (.squat, 20), (.jumpingJack, 40), (.pushup, 22), (.lunge, 16),
            (.situp, 18), (.highKnees, 40), (.pushup, 18), (.squat, 24), (.plank, 45),
        ]
        func morning(_ daysAgo: Int) -> Date {
            let day = cal.date(byAdding: .day, value: -daysAgo, to: Date()) ?? Date()
            return cal.date(bySettingHour: 6, minute: 31, second: 0, of: day) ?? day
        }
        for daysAgo in stride(from: 40, through: 0, by: -1) {
            let at = morning(daysAgo)
            stats.logFire(alarmID: alarmID, at: at)
            if daysAgo == 23 || daysAgo == 34 {      // the two missed mornings
                stats.abandonOpenEvent()
                continue
            }
            let (exercise, base) = cycle[daysAgo % cycle.count]
            // Older weeks asked for a little less: the totals climb.
            let amount = max(8, base - daysAgo / 6)
            stats.logCompletion(reps: amount, exercise: exercise, at: at.addingTimeInterval(95))
            // Every third day an extra practice set in the evening.
            if daysAgo % 3 == 1 {
                stats.logFreeWorkout(reps: 15, exercise: .squat, at: at.addingTimeInterval(12 * 3600))
            }
        }
        let reviews: [(Int, Exercise, Int, FormTip, [FormWin], Int)] = [
            (11, .squat, 18, .goDeeper, [.controlled], 74),
            (10, .pushup, 18, .tooFast, [.fullLockout], 79),
            (9, .plank, 45, .hipsSagging, [], 71),
            (8, .squat, 22, .great, [.goodDepth, .controlled], 90),
            (7, .pushup, 18, .great, [.evenDepth, .fullLockout], 91),
            (6, .highKnees, 38, .great, [.steadyRhythm], 92),
            (5, .situp, 18, .lowerSlowly, [.fullRange], 82),
            (4, .lunge, 16, .great, [.goodDepth, .evenDepth], 94),
            (3, .pushup, 22, .great, [.evenDepth, .controlled, .fullLockout], 95),
            (2, .jumpingJack, 40, .great, [.fullReach, .wideJump, .steadyRhythm], 97),
            (1, .squat, 20, .fading, [.goodDepth, .controlled], 84),
            (0, .pushup, 20, .great, [.evenDepth, .controlled, .fullLockout], 96),
        ]
        for (daysAgo, exercise, amount, tip, wins, score) in reviews {
            let at = morning(daysAgo).addingTimeInterval(95)
            var reps: [RepForm] = []
            var hold: HoldForm?
            if exercise.kind == .hold {
                hold = HoldForm(total: Double(amount), segments: [20, 15, 10], sagSeconds: 14, pikeSeconds: 0)
            } else {
                reps = (0..<amount).map { i in
                    let fade = tip == .fading && i > amount * 2 / 3 ? 0.22 : 0
                    if exercise == .pushup {
                        return RepForm(index: i + 1, bottomAngle: 92 + Double((i * 7) % 5), lockoutAngle: 170,
                                       descent: tip == .tooFast ? 0.3 : 0.9, ascent: 0.7)
                    }
                    return RepForm(index: i + 1, descent: 0.7, ascent: 0.6,
                                   depth: (tip == .goDeeper ? 0.62 : 0.97) - fade + Double((i * 3) % 4) * 0.01,
                                   rest: 0.02, extra: nil)
                }
            }
            stats.saveFormReport(FormReport(date: at, exercise: exercise, reps: reps, hold: hold,
                                            score: score, tip: tip, wins: wins))
        }
    }

    /// A believable week: one alarm, sessions across several exercises, and
    /// a coach review for each. Only into an empty install.
    @MainActor
    private static func seed(store: AlarmStore, stats: StatsStore) {
        if store.wakeAlarms.isEmpty {
            var alarm = Alarm(hour: 6, minute: 45, repeatDays: [.monday, .tuesday, .wednesday, .thursday, .friday],
                              difficulty: .standard, exercise: .squat)
            alarm.label = "☀️ Up and at it"
            store.add(alarm)
        }
        guard stats.events.isEmpty else { return }
        let cal = Calendar.current
        let plan: [(Int, Exercise, Int, FormTip, [FormWin], Int)] = [
            (8, .pushup, 10, .tooFast, [.fullLockout], 78),
            (7, .pushup, 12, .great, [.evenDepth, .controlled, .fullLockout], 96),
            (6, .squat, 15, .goDeeper, [.controlled], 74),
            (5, .jumpingJack, 25, .great, [.fullReach, .wideJump, .steadyRhythm], 97),
            (4, .squat, 15, .great, [.goodDepth, .evenDepth], 93),
            (3, .plank, 45, .hipsSagging, [], 68),
            (2, .situp, 12, .lowerSlowly, [.fullRange], 80),
            (1, .squat, 18, .fading, [.goodDepth], 82),
            (0, .plank, 50, .great, [.straightLine], 94),
        ]
        for (daysAgo, exercise, amount, tip, wins, score) in plan {
            let day = cal.date(byAdding: .day, value: -daysAgo, to: Date()) ?? Date()
            let at = cal.date(bySettingHour: 6, minute: 47, second: 0, of: day) ?? day
            stats.logFreeWorkout(reps: amount, exercise: exercise, at: at)
            var reps: [RepForm] = []
            var hold: HoldForm?
            if exercise.kind == .hold {
                hold = tip == .hipsSagging
                    ? HoldForm(total: Double(amount), segments: [20, 15, 10], sagSeconds: 16, pikeSeconds: 0)
                    : HoldForm(total: Double(amount), segments: [Double(amount)], sagSeconds: 1, pikeSeconds: 0)
            } else {
                reps = (0..<amount).map { i in
                    let fade = tip == .fading && i > amount * 2 / 3 ? 0.25 : 0
                    if exercise == .pushup {
                        return RepForm(index: i + 1, bottomAngle: 96 + Double((i * 7) % 5), lockoutAngle: 168,
                                       descent: 0.9, ascent: 0.7)
                    }
                    return RepForm(index: i + 1, descent: 0.7, ascent: 0.6,
                                   depth: (tip == .goDeeper ? 0.62 : 0.98) - fade + Double((i * 3) % 4) * 0.02,
                                   rest: 0.02, extra: nil)
                }
            }
            stats.saveFormReport(FormReport(date: at, exercise: exercise, reps: reps, hold: hold,
                                            score: score, tip: tip, wins: wins))
        }
    }
}

/// Sheets that can only be reached by tapping, opened by `-debugScreen`.
struct DebugScreenHost: ViewModifier {
    @State private var showing = DebugHooks.screen
    @State private var soundID = AlarmSound.default.id
    @State private var exercise = Exercise.squat
    @State private var surprise = false

    func body(content: Content) -> some View {
        content
        .onReceive(NotificationCenter.default.publisher(for: DebugHooks.showScreen)) { note in
            let next = note.object as? String
            guard showing != nil, next != nil else { showing = next; return }
            showing = nil   // the sheet that is up goes first
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { showing = next }
        }
        .sheet(isPresented: Binding(get: { showing != nil }, set: { if !$0 { showing = nil } })) {
            switch showing {
            case "editor":   SetAlarmView(existing: nil).pageSheet()
            case "sounds":   NavigationStack { SoundPickerView(selectedID: $soundID) }.pageSheet()
            case "exercise": ExerciseDetailView(exercise: Exercise(rawValue: UserDefaults.standard.string(forKey: "debugExercise") ?? "") ?? .plank).pageSheet()
            case "quick":    QuickAlarmSheet().presentationDetents([.height(430)])
            case "picker":   NavigationStack { ExercisePickerView(exercise: $exercise, surprise: $surprise) }.pageSheet()
            case "songs":    NavigationStack { SongPickerView(selectedID: $soundID) }.pageSheet()
            case "chat":     NavigationStack { CoachChatScreen() }.pageSheet()
            case let name?:  DebugSettingsPages(name: name).pageSheet()
            case nil:        EmptyView()
            }
        }
    }
}
#endif
