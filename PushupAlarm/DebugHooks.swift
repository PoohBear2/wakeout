#if DEBUG
import SwiftUI

/// Launch-argument hooks for driving the app without touching it — used to
/// screenshot and smoke-test every screen from the command line (and handy
/// in Xcode's scheme arguments). DEBUG builds only; none of this ships.
///
///     xcrun simctl launch booted com.jerryzhou.PushupAlarm \
///         -onboarded.v1 YES -debugSeed 1 -debugTab coach
///
///   -onboarded.v1 YES          skip onboarding (it's an @AppStorage key)
///   -debugSeed 1               add an alarm, a week of sessions and reviews
///   -debugPro 1                behave as a Pro subscriber
///   -debugTab <name>           alarms | exercises | coach | stats | settings
///   -debugPaywall <context>    open the paywall (a `PaywallContext` raw value)
///   -debugPractice <exercise>  start a practice session
///   -debugRing <exercise>      ring an alarm with that exercise right now
///   -debugRingWakeCheck <min>  …with a wake-up check that many minutes out
///   -debugRingGentle <sec>     …with gentle wake-up over that many seconds
///   -debugTraceVolume 1        print the ring volume every 0.5 s
///   -debugScreen <name>        editor | sounds | exercise | quick | picker
///   -debugWakeCheck <seconds>  start a wake-up check due in that many seconds
///   -debugLanguage <code>      pick a language exactly as the Settings
///                              picker does (en es fr de pt zh ja hi)
///   -debugSwitchLanguage <code> switch to it 4 s after launch, live
///   -simulatePose <mode>       good | sloppy | idle (see ExerciseDetector)
///
/// NEVER pass the app's own storage keys (e.g. -appLanguage.v1) as launch
/// arguments: an argument outranks the saved value on every read, so the
/// in-app setting would appear stuck for as long as that process lives.
enum DebugHooks {
    /// Append a line to Documents/debug.log (and print it): the Simulator's
    /// stdout is not reliably readable from the command line, a file is.
    static func log(_ line: String) {
        print(line)
        guard let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let url = dir.appendingPathComponent("debug.log")
        let stamp = Date().formatted(.dateTime.hour().minute().second())
        let data = Data("\(stamp) \(line)\n".utf8)
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(data); try? h.close()
        } else {
            try? data.write(to: url)
        }
    }

    private static func string(_ key: String) -> String? {
        UserDefaults.standard.string(forKey: key)
    }

    static var forcePro: Bool { UserDefaults.standard.bool(forKey: "debugPro") }

    /// A sheet to open at launch, if asked for.
    static var screen: String? { string("debugScreen") }

    @MainActor
    static func apply(router: AppRouter, store: AlarmStore, stats: StatsStore, engine: AlarmEngine) {
        if UserDefaults.standard.bool(forKey: "debugSeed") { seed(store: store, stats: stats) }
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
        if let raw = string("debugPaywall"), let context = PaywallContext(rawValue: raw) {
            router.paywall = context
        }
        if let raw = string("debugPractice"), let exercise = Exercise(rawValue: raw) {
            router.practice = exercise
        }
        if let raw = string("debugRing"), let exercise = Exercise(rawValue: raw) {
            var alarm = Alarm(hour: 7, minute: 0, difficulty: .standard, exercise: exercise)
            alarm.amount = exercise.kind == .hold ? 20 : min(6, exercise.defaultAmount(for: .standard))
            alarm.wakeCheckMinutes = UserDefaults.standard.integer(forKey: "debugRingWakeCheck")
            alarm.gentleWakeSeconds = UserDefaults.standard.integer(forKey: "debugRingGentle")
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
            case "editor":   SetAlarmView(existing: nil)
            case "sounds":   NavigationStack { SoundPickerView(selectedID: $soundID) }
            case "exercise": ExerciseDetailView(exercise: Exercise(rawValue: UserDefaults.standard.string(forKey: "debugExercise") ?? "") ?? .plank)
            case "quick":    QuickAlarmSheet().presentationDetents([.height(430)])
            case "picker":   NavigationStack { ExercisePickerView(exercise: $exercise, surprise: $surprise) }
            default:         EmptyView()
            }
        }
    }
}
#endif
