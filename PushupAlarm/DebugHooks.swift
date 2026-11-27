#if DEBUG
import SwiftUI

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
///   -simulatePose <mode>       good | sloppy | idle (see ExerciseDetector)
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

    /// A sheet to open at launch, if asked for.
    static var screen: String? { string("debugScreen") }

    @MainActor
    static func apply(router: AppRouter, store: AlarmStore, stats: StatsStore, engine: AlarmEngine) {
        startHangWatch()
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
        content.sheet(isPresented: Binding(get: { showing != nil }, set: { if !$0 { showing = nil } })) {
            switch showing {
            case "editor":   SetAlarmView(existing: nil).pageSheet()
            case "sounds":   NavigationStack { SoundPickerView(selectedID: $soundID) }.pageSheet()
            case "exercise": ExerciseDetailView(exercise: Exercise(rawValue: UserDefaults.standard.string(forKey: "debugExercise") ?? "") ?? .plank).pageSheet()
            case "quick":    QuickAlarmSheet().presentationDetents([.height(430)])
            case "picker":   NavigationStack { ExercisePickerView(exercise: $exercise, surprise: $surprise) }.pageSheet()
            default:         EmptyView()
            }
        }
    }
}
#endif
