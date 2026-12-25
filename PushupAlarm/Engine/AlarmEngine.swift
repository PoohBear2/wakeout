import Foundation
import AudioToolbox
import Combine
import UIKit
import UserNotifications

/// Central coordinator between the alarm list, the AlarmKit system scheduler,
/// and the "ringing" state that drives the full-screen pushup challenge.
///
/// ## Architecture: ONE alarm system, owned by the OS
///
/// **AlarmKit (iOS 26+) is the app's one and only alarm delivery mechanism.**
/// Every enabled alarm has exactly one registration with the system daemon
/// (see `AlarmKitScheduler`), so ringing is fully independent of the app's
/// process: open, backgrounded, force-quit / swiped away, locked, silent
/// switch, Focus — the system rings regardless. There is no in-app timer
/// pretending to be an alarm, and no background keep-alive audio hack.
///
/// The app's own audio (`RingtonePlayer`) exists for ONE reason: the moment
/// our code is actually running while an alarm is due, we take over — silence
/// the system alert, put up the challenge cover, and loop our own loud tone
/// that has no stop button. Takeover happens through three paths, all
/// idempotent, first one wins:
///
///   1. **The AlarmKit observer** — fires the instant a registration starts
///      alerting while the app is alive (this is also how an alarm "rings in
///      the foreground" at the exact second). Takeover only happens while the
///      app is actually frontmost: if the process is merely woken/resident in
///      the BACKGROUND (e.g. the phone was locked straight from the app), the
///      system alert is left ringing — iOS refuses to activate a playback
///      audio session from the background, so stopping the system alert there
///      would silence the alarm entirely.
///   2. **Cold-launch pickup** — opening the app while an alert rings is
///      caught by `currentlyAlertingID()` on activation. The alert carries
///      ONLY the system-required stop control, relabeled "Do workout" (see
///      `AlarmKitScheduler.configuration`); there is no snooze button. Using
///      it runs `RearmOnStopIntent`, which re-arms a one-shot ~1 minute out
///      as a safety net and then foregrounds the app STRAIGHT into the
///      challenge (via the pending-challenge key read below). The engine
///      cancels the re-arm the moment a challenge engages or resolves.
///   3. **Missed-fire enforcement** — every reschedule records each enabled
///      alarm's next fire time. If a fire time passes without the challenge
///      ever being engaged (app dead + user tapped Stop on the system alert),
///      the challenge rings the moment the app is next opened. Stop defers
///      the pushups; it never cancels them.
///
/// ## The contract: the alarm is ON until the pushups are done
///
///   • While the challenge is up the ring never stops: a 2-second watchdog
///     re-asserts the looping tone if anything (camera start, audio
///     interruption) silences it, and the cover has no close control.
///   • `unsatisfiedAlarmID` (persisted) — set when a challenge is engaged,
///     cleared only by finishing it. Killing the app mid-challenge means the
///     challenge re-rings on next launch — AND the system re-rings on its
///     own within seconds, because a daemon-owned GUARD registration is kept
///     ~15 s ahead for the whole time a challenge is up (the takeover stops
///     the system alert, so without the guard a force-quit would leave the
///     daemon with nothing to fire for this occurrence). Swiping the app
///     away also triggers a best-effort `applicationWillTerminate` hook that
///     pulls the guard in to ~3 s, so the system alarm is back almost
///     immediately.
@MainActor
final class AlarmEngine: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared = AlarmEngine()

    /// DEBUG trace of every alarm decision (Documents/debug.log).
    static func trace(_ line: @autoclosure () -> String) {
        #if DEBUG
        DebugHooks.log("⏰ " + line())
        #endif
    }

    /// The alarm currently ringing (drives the full-screen challenge cover).
    @Published var ringingAlarm: Alarm?

    /// Changes every time a ring begins, so the challenge window is rebuilt
    /// for each one — a new ring of the SAME alarm included (it may have
    /// been edited in between; see `ContentView.syncAlarmWindow`).
    @Published private(set) var ringToken = UUID()

    /// A challenge is on screen and unanswered. (After the last rep the
    /// cover stays up for the celebration with `ringingAlarm` still set;
    /// that is not a ring, and must never hold a real one back.)
    var challengeIsUp: Bool { ringingAlarm != nil && completion == nil }

    /// Set when the pushups are completed — RingingView swaps to the celebration
    /// screen while this is non-nil, then `finishCelebration()` closes the cover.
    @Published var completion: CelebrationInfo?

    /// The alarm the user must beat with pushups, if any. Persisted.
    @Published private(set) var unsatisfiedAlarmID: UUID?

    /// A pending wake-up check, if any (see "Wake-up check" below). Persisted.
    @Published private(set) var wakeCheck: WakeCheck?

    weak var store: AlarmStore?
    weak var stats: StatsStore?

    private let defaults = UserDefaults.standard
    private let unsatisfiedKey = AlarmEngine.unsatisfiedStorageKey
    private let expectedFiresKey = AlarmEngine.expectedFiresStorageKey
    private var configured = false

    /// Evening hour (24h) for the streak-protection nudge.
    private let streakNudgeHour = 20
    private let streakNudgeID = "streak-nudge"
    /// Identifier of the pre-1.7 bedtime NOTIFICATION. Bedtime is a real
    /// (calm) alarm now — see `syncBedtimeAlarm` — so any leftover request
    /// with this id is removed once and never re-added.
    private let legacyBedtimeID = "bedtime-reminder"

    /// Standalone reminders that behave as normal notifications. Static so the
    /// nonisolated delegate can read it.
    static let reminderIDs: Set<String> = ["streak-nudge", "wake-check"]
    private let wakeCheckNotificationID = "wake-check"
    private let wakeCheckKey = AlarmEngine.wakeCheckStorageKey
    /// Seconds the user has to answer "Still up?" before the alarm re-rings.
    static let wakeCheckAnswerWindow: TimeInterval = 100

    /// True on iOS 26+ once AlarmKit is authorized and observing.
    private(set) var alarmKitActive = false

    /// `UserDefaults.standard` key the "Do workout" App Intent writes when the
    /// user uses the system alarm alert, so we know which alarm to challenge on
    /// activation (shared with `AlarmKitScheduler` via `AppSettings`).
    private let pendingChallengeKey = AppSettings.pendingChallengeKey

    /// Re-asserts the looping ringtone (and a vibration pulse) every 2s for
    /// the whole time a challenge is up, even while the app is backgrounded
    /// mid-ring. This is the ONE ring watchdog — the cover view has none.
    private var ringWatchdog: Timer?

    /// Foreground poll of AlarmKit's alerting state — a cheap, read-only
    /// safety net under the observer stream (the primary signal) while the
    /// app is frontmost. Every 5 s is plenty for a backstop.
    private var alertPoll: Timer?

    /// True while an async daemon alerting-check is in flight, so the poll
    /// can't stack checks up behind one slow daemon read.
    private var alertCheckInFlight = false

    private override init() {
        super.init()
        if let raw = defaults.string(forKey: unsatisfiedKey) {
            unsatisfiedAlarmID = UUID(uuidString: raw)
        }
        if let data = defaults.data(forKey: wakeCheckKey),
           let saved = try? JSONDecoder().decode(WakeCheck.self, from: data) {
            // One that expired long ago (the app was dead through it) is
            // retired by `expireStaleWakeCheck` once the store is attached.
            wakeCheck = saved
        }
    }

    // MARK: - Configuration

    /// Wire the engine to its stores. Synchronous and UI-free on purpose:
    /// the app delegate calls it at process launch, so a launch that never
    /// builds a scene (the stop intent of a lock-screen alert, with the app
    /// not running) can still resolve an alarm and ring it. Idempotent.
    func attach(store: AlarmStore, stats: StatsStore) {
        self.store = store
        self.stats = stats
        AppSettings.registerDefaults(defaults)
        UNUserNotificationCenter.current().delegate = self

        if !configured {
            store.onAlarmsChanged = { [weak self] alarms in
                self?.rescheduleAll(alarms)
            }
            // Swiping the app away while pushups are owed: iOS grants a few
            // seconds of `applicationWillTerminate` grace to a process that
            // is still running (mid-challenge it always is — the ring keeps
            // it alive in the background). Use them to pull the daemon's
            // guard in close, so the system alarm fires again almost the
            // moment the app is gone.
            NotificationCenter.default.addObserver(
                forName: UIApplication.willTerminateNotification,
                object: nil, queue: .main
            ) { _ in
                MainActor.assumeIsolated {
                    AlarmEngine.shared.armTerminationGuard()
                }
            }
            // The clock moved under us (time zone, DST, a manual change):
            // one-off registrations are absolute instants and the
            // missed-fire records are too, so both are recomputed at once
            // instead of waiting for the next alarm edit.
            for name in [UIApplication.significantTimeChangeNotification,
                         .NSSystemTimeZoneDidChange, .NSSystemClockDidChange] {
                NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                    MainActor.assumeIsolated { AlarmEngine.shared.clockChanged() }
                }
            }
            configured = true
        }
    }

    func configure(store: AlarmStore, stats: StatsStore) async {
        attach(store: store, stats: stats)
        AppLanguage.syncAppGroupIfNeeded()   // widget language, pre-App-Group installs

        // Post-onboarding: bring up AlarmKit. Notification permission is NOT
        // requested here — notifications are optional (streak/bedtime
        // reminders only; alarm delivery does not depend on them) and are
        // asked for once in onboarding and again in context if the user
        // enables a reminder in Settings.
        if defaults.bool(forKey: AppSettings.onboarded) {
            await setupAlarmKitIfAvailable()
        }

        // Bedtime pushups: make sure the store's bedtime alarm matches the
        // settings (this also migrates a pre-1.7 "bedtime reminder").
        syncBedtimeAlarm()

        // Enforce the contract BEFORE rescheduling (which refreshes the
        // missed-fire records): first any challenge that was engaged but never
        // finished, then any fire that passed without ever being engaged.
        resumeUnsatisfiedChallenge()
        checkAlarmKitAlerting()
        enforceMissedFires()
        expireStaleWakeCheck()

        rescheduleAll(store.alarms)

        // The clock watch must not depend on a scene-phase CHANGE being
        // delivered: a launch that is already active when the first view
        // appears reports none.
        if UIApplication.shared.applicationState == .active, alertPoll == nil { startAlertPoll() }
    }

    /// A challenge that was engaged but never finished (the app was killed
    /// mid-workout) comes back — while its ring window lasts.
    ///
    /// Only ever with the app in FRONT. Taking a ring over from a background
    /// launch stops the system alert and then cannot start our own tone
    /// (iOS refuses a playback session from the background): the alarm would
    /// go quiet at the very moment it is due. In the background the system
    /// alert is left ringing and this runs on the next activation.
    private func resumeUnsatisfiedChallenge() {
        guard isFrontmost, !challengeIsUp, let store, let id = unsatisfiedAlarmID else { return }
        guard let alarm = store.alarms.first(where: { $0.id == id }) else {
            clearUnsatisfied()
            return
        }
        // Still inside its ring window → the challenge comes back.
        // Long past it → that ring is over (see `owedWindow`).
        let since = defaults.object(forKey: unsatisfiedSinceKey) as? TimeInterval
        if let since, Date().timeIntervalSince1970 - since > Self.owedWindow {
            retireStaleRing(alarm)
        } else {
            beginRinging(for: alarm)
        }
    }

    private var isFrontmost: Bool { UIApplication.shared.applicationState != .background }

    /// See `configure`. Future records are recomputed for the new clock;
    /// past-due ones (a ring still owed) are kept as they are.
    private func clockChanged() {
        guard let store else { return }
        var dict = (defaults.dictionary(forKey: expectedFiresKey) as? [String: TimeInterval]) ?? [:]
        let now = Date().timeIntervalSince1970
        dict = dict.filter { $0.value <= now }
        defaults.set(dict, forKey: expectedFiresKey)
        rescheduleAll(store.alarms)
    }

    /// Called right after onboarding finishes (and by the permissions gate) —
    /// bring up AlarmKit and push the current alarms into it.
    func refreshPermission() async {
        await setupAlarmKitIfAvailable()
        if let store { rescheduleAll(store.alarms) }
    }

    // MARK: - Scheduling

    /// Runs on EVERY alarm change (add / edit / delete / toggle), at launch,
    /// and after every resolved challenge.
    func rescheduleAll(_ alarms: [Alarm]) {
        // The entitlement is deliberately NOT consulted anywhere in here:
        // the paywall gates the app's UI (`ContentView`), never an alarm.
        // One that is set rings and can be beaten even if the plan lapsed.

        // Which alarms did the user just (re)set, or take away? First: it
        // decides what is still outstanding, which the sync goes by.
        noteScheduleChanges(alarms)

        // Mirror the store into the system daemon (diff-based — untouched
        // alarms are left alone; see AlarmKitScheduler).
        alarmKitSync(alarms)

        // Contract bookkeeping: when is each enabled alarm SUPPOSED to fire?
        recordExpectedFires(alarms)

        // Notifications carry no alarms. The two reminders are replaced in
        // place (each is removed by id and re-added inside applyReminders);
        // the rering-* volley notifications are owned by AlarmKitScheduler
        // and must NOT be swept here.
        applyReminders()

        // Mirror the next fire + streak into the shared App Group so the
        // lock-screen / home-screen widget stays current. Safe no-op until
        // the App Group capability is added (see WIDGET_SETUP.md).
        WidgetBridge.save(alarms: alarms,
                          streak: stats?.currentStreak ?? 0,
                          totalPushups: stats?.totalPushups ?? 0)
    }

    // MARK: - Missed-fire enforcement ("until the pushups are done")

    /// Persist each enabled alarm's next fire time. Refreshed on every
    /// reschedule — i.e. on launch, on any alarm change, and after every
    /// completed or grace-exited challenge. A record that is still in the past
    /// when the app comes to the front means that fire was never answered.
    ///
    /// A PAST-DUE record is never overwritten here: an unanswered fire of
    /// alarm B must survive alarm A being edited, completed, or toggled
    /// (all of which run a full reschedule). Only engaging or resolving B's
    /// own challenge moves B's record forward — see `refreshExpectedFire`.
    private func recordExpectedFires(_ alarms: [Alarm]) {
        let existing = (defaults.dictionary(forKey: expectedFiresKey) as? [String: TimeInterval]) ?? [:]
        let now = Date().timeIntervalSince1970
        var dict: [String: TimeInterval] = [:]
        for alarm in alarms where alarm.isEnabled {
            let key = alarm.id.uuidString
            if let due = existing[key], due <= now {
                dict[key] = due          // still owed — keep it
            } else if let date = alarm.nextFireDate() {
                dict[key] = date.timeIntervalSince1970
            }
        }
        defaults.set(dict, forKey: expectedFiresKey)
    }

    /// If an alarm's fire time passed and the pushups were never done (any
    /// engagement would have refreshed the records via a reschedule), ring the
    /// challenge NOW. Tapping Stop on the system alert only silences that
    /// sound — the pushups are still owed the moment the app is opened.
    private func enforceMissedFires() {
        // Front only — see `resumeUnsatisfiedChallenge`.
        guard !challengeIsUp, isFrontmost, let store else { return }
        let dict = (defaults.dictionary(forKey: expectedFiresKey) as? [String: TimeInterval]) ?? [:]

        let now = Date().timeIntervalSince1970
        var owed: [(alarm: Alarm, due: TimeInterval)] = []
        // Every enabled alarm is asked, not just the ones with a record on
        // file: the record is a convenience that several paths rewrite (a
        // reschedule, a clock change), and an owed ring must not become
        // invisible because its record is gone. What is owed is decided
        // from the alarm's own schedule (see `scheduleOwes`).
        for alarm in store.alarms where alarm.isEnabled {
            let record = dict[alarm.id.uuidString].flatMap { $0 <= now ? $0 : nil }
            if scheduleOwes(alarm, now: now) || (record != nil && isOwed(alarm)) {
                owed.append((alarm, arrivedOccurrences(of: alarm, now: now).filter { $0 <= now }.last ?? record ?? now))
            } else if record != nil {
                // Its ring window is long gone: that occurrence is over. An
                // alarm rings at its time, not hours later when the app is
                // next opened.
                retireStaleRing(alarm)
            }
        }
        // If several fires were missed, enforce the most recent one.
        guard let missed = owed.max(by: { $0.due < $1.due }) else { return }
        Self.trace("missed fire of \(missed.alarm.id) due \(Date(timeIntervalSince1970: missed.due)) — ringing now")
        beginRinging(for: missed.alarm)
    }

    // MARK: - What is owed, and for how long

    /// How long after its set time an unanswered alarm can still ring. It
    /// covers the whole system re-ring chain (~10 min) and notification
    /// volley (~19 min) with room to spare; past it, the occurrence is over
    /// and nothing rings until the alarm's next scheduled time.
    static let owedWindow: TimeInterval = 30 * 60

    /// Is a ring for this alarm legitimate RIGHT NOW? True only when an
    /// occurrence is actually outstanding: a challenge that was engaged and
    /// never finished, a pending wake-up check, or a scheduled time that
    /// has arrived within `owedWindow` and has not been answered.
    ///
    /// "Answered" is tracked per OCCURRENCE — the scheduled instant itself
    /// (see `markResolved`) — never by comparing wall-clock times with some
    /// slack. That is what makes both halves hold exactly:
    ///   • a FINISHED alarm stays quiet: a registration still left in the
    ///     daemon for the occurrence that was just beaten resolves to the
    ///     same instant, and is silenced instead of starting over;
    ///   • the NEXT ring of the same alarm is a different instant and always
    ///     rings — even seconds later, when the user finishes an alarm,
    ///     edits it to the next minute and switches it back on. (It used to
    ///     be judged "resolved less than a minute before it was due", which
    ///     silenced that ring and switched the alarm off.)
    private func isOwed(_ alarm: Alarm) -> Bool {
        if unsatisfiedAlarmID == alarm.id || wakeCheck?.alarmID == alarm.id { return true }
        return scheduleOwes(alarm, now: Date().timeIntervalSince1970, allowEarly: true)
    }

    /// The schedule half of `isOwed`: a scheduled instant of this alarm has
    /// arrived, is inside its ring window, and has not been answered.
    /// (An alarm cannot owe an occurrence older than its own schedule:
    /// one saved at 10:00:30 for "10:00" means tomorrow, not 30 s ago.)
    ///
    /// `allowEarly`: a SYSTEM alert may land a moment before its instant and
    /// is still that occurrence; the app's own clock watch never rings early.
    private func scheduleOwes(_ alarm: Alarm, now: TimeInterval, allowEarly: Bool = false) -> Bool {
        RingLedger.isOwed(arrived: arrivedOccurrences(of: alarm, now: now).filter { allowEarly || $0 <= now },
                          answered: resolvedOccurrence(alarm.id), armedAt: armedAt(alarm.id),
                          now: now, window: Self.owedWindow)
    }

    /// The scheduled instants of `alarm` that the clock has reached (give or
    /// take a minute: a system alert can land a moment early), newest last:
    ///   • the missed-fire record, when it has come due;
    ///   • the occurrence computed from the alarm itself, so the answer
    ///     holds even when the record was written under another clock (a
    ///     flight east: the record still says "three hours from now"), or
    ///     is an OLD unanswered fire with a newer occurrence ringing now.
    private func arrivedOccurrences(of alarm: Alarm, now: TimeInterval) -> [TimeInterval] {
        let records = (defaults.dictionary(forKey: expectedFiresKey) as? [String: TimeInterval]) ?? [:]
        let computed = alarm.isEnabled
            ? alarm.nextFireDate(after: Date(timeIntervalSince1970: now - Self.owedWindow))?.timeIntervalSince1970
            : nil
        return RingLedger.arrived(record: records[alarm.id.uuidString], computed: computed, now: now)
    }

    // MARK: - Schedules as the user last set them (persisted)

    /// Each enabled alarm's schedule and when it took that shape — created,
    /// edited to a new time or new days, or switched back on. Lets the
    /// engine tell "the user just re-armed this alarm" (start clean) from
    /// "nothing about it changed" (keep what is owed).
    private let schedulesKey = "alarmSchedules.v1"

    private func armedAt(_ id: UUID) -> TimeInterval? {
        ((defaults.dictionary(forKey: schedulesKey) as? [String: [String: Any]])?[id.uuidString]?["at"]) as? TimeInterval
    }

    private static func scheduleSignature(_ alarm: Alarm) -> String {
        "\(alarm.hour):\(alarm.minute):" + alarm.repeatDays.map(\.rawValue).sorted().map(String.init).joined(separator: ",")
    }

    /// Note every schedule the user has changed since the last pass, and
    /// give each changed alarm a clean slate: whatever its OLD schedule
    /// still had on record (an unanswered fire, a "Do workout" handoff) is
    /// about a time that no longer exists. Must run before
    /// `recordExpectedFires`, which would otherwise carry the stale record
    /// forward and ring — or retire and switch off — the alarm the user has
    /// just set. An alarm whose challenge is up right now is left alone.
    ///
    /// A pending wake-up check goes the same way: it asks about a ring of
    /// the alarm as it was. Once that alarm is deleted, switched off or set
    /// to another time, the check is over — or it would ring for an alarm
    /// that is gone, or switch the new time off when it is answered.
    private func noteScheduleChanges(_ alarms: [Alarm]) {
        if let check = wakeCheck, !alarms.contains(where: { $0.id == check.alarmID && $0.isEnabled }) {
            Self.trace("wake-up check dropped: its alarm is gone or switched off")
            clearWakeCheck(cancelGuard: true)
        }
        let stored = defaults.dictionary(forKey: schedulesKey) as? [String: [String: Any]]
        let now = Date().timeIntervalSince1970
        var next: [String: [String: Any]] = [:]
        var records = (defaults.dictionary(forKey: expectedFiresKey) as? [String: TimeInterval]) ?? [:]
        var recordsChanged = false
        for alarm in alarms where alarm.isEnabled {
            let key = alarm.id.uuidString
            let signature = Self.scheduleSignature(alarm)
            if let old = stored?[key], old["sig"] as? String == signature {
                next[key] = old
                continue
            }
            // First pass ever (an update from a build without this map):
            // nothing is known to have changed, so nothing is reset.
            guard stored != nil else { next[key] = ["sig": signature]; continue }
            next[key] = ["sig": signature, "at": now]
            guard ringingAlarm?.id != alarm.id, unsatisfiedAlarmID != alarm.id else { continue }
            if wakeCheck?.alarmID == alarm.id {
                Self.trace("wake-up check dropped: its alarm was set to another time")
                clearWakeCheck(cancelGuard: true)
            }
            Self.trace("schedule of \(alarm.id) changed → \(signature): clean slate")
            if records.removeValue(forKey: key) != nil { recordsChanged = true }
            if defaults.string(forKey: pendingChallengeKey) == key {
                defaults.removeObject(forKey: pendingChallengeKey)
            }
        }
        if recordsChanged { defaults.set(records, forKey: expectedFiresKey) }
        defaults.set(next, forKey: schedulesKey)
    }

    // MARK: - Resolved rings (persisted)

    /// WHICH ring of each alarm was last answered — workout done, skipped,
    /// or expired: the scheduled instant of that occurrence, not the time
    /// the answer happened (see `isOwed`). Persisted and readable without
    /// the engine (`ringIsFinished`),
    /// because the lock-screen stop intent runs in a background launch and
    /// must be able to tell "this alarm is finished" from "this alarm is
    /// still owed" before it re-arms anything.
    nonisolated static let resolvedRingsKey = "resolvedRings.v1"
    nonisolated static let expectedFiresStorageKey = "expectedFires.v1"
    nonisolated static let unsatisfiedStorageKey = "unsatisfiedAlarmID.v1"
    nonisolated static let wakeCheckStorageKey = "wakeCheck.v1"

    private func resolvedOccurrence(_ id: UUID) -> TimeInterval? {
        (defaults.dictionary(forKey: Self.resolvedRingsKey) as? [String: TimeInterval])?[id.uuidString]
    }

    /// The ring of `alarm` that is up (or due) right now has been answered.
    /// Call BEFORE moving the alarm's missed-fire record on: the record is
    /// one of the two places the occurrence is read from. A ring that
    /// belongs to no scheduled instant (a wake-up check long after the
    /// alarm, a debug ring) is filed under the present moment — every
    /// later occurrence is newer than that.
    private func markResolved(_ alarm: Alarm) {
        var dict = (defaults.dictionary(forKey: Self.resolvedRingsKey) as? [String: TimeInterval]) ?? [:]
        let now = Date().timeIntervalSince1970
        dict = dict.filter { now - $0.value < 86_400 }
        dict[alarm.id.uuidString] = RingLedger.answeredValue(
            arrived: arrivedOccurrences(of: alarm, now: now), existing: dict[alarm.id.uuidString], now: now)
        defaults.set(dict, forKey: Self.resolvedRingsKey)
    }

    /// True only when the persisted state says, affirmatively, that this
    /// alarm's latest ring (a scheduled instant in the last few minutes —
    /// see `markResolved`) was answered and nothing newer has come
    /// due: the one case in which a "ring again" must NOT be scheduled.
    /// Anything unclear answers false — a spare ring beats a missing one.
    nonisolated static func ringIsFinished(_ id: UUID, defaults: UserDefaults = .standard) -> Bool {
        let key = id.uuidString
        let now = Date().timeIntervalSince1970
        var outstanding = defaults.string(forKey: unsatisfiedStorageKey) == key
        if let data = defaults.data(forKey: wakeCheckStorageKey),
           let check = try? JSONDecoder().decode(WakeCheck.self, from: data), check.alarmID == id {
            outstanding = true
        }
        return RingLedger.isFinished(
            answered: (defaults.dictionary(forKey: resolvedRingsKey) as? [String: TimeInterval])?[key],
            due: (defaults.dictionary(forKey: expectedFiresStorageKey) as? [String: TimeInterval])?[key],
            outstanding: outstanding, now: now)
    }

    /// An occurrence that can no longer ring (see `owedWindow`): clear every
    /// trace of it — the daemon's re-ring chain, the unsatisfied flag, the
    /// missed-fire record — and switch a one-off alarm off, exactly as if it
    /// had rung and been missed.
    private func retireStaleRing(_ alarm: Alarm) {
        alarmKitCancelRearm(alarm.id)
        if unsatisfiedAlarmID == alarm.id {
            stats?.abandonOpenEvent()
            clearUnsatisfied()
        }
        if defaults.string(forKey: pendingChallengeKey) == alarm.id.uuidString {
            defaults.removeObject(forKey: pendingChallengeKey)
        }
        defaults.removeObject(forKey: surpriseChoiceKey(alarm.id))
        markResolved(alarm)
        refreshExpectedFire(for: alarm)
        disableIfOneOff(alarm)
    }

    // MARK: - Reminders: streak nudge (M7) + bedtime (M8)

    /// Settings changed: sync the bedtime alarm and re-schedule the streak
    /// reminder from the current settings.
    func applySettings() {
        syncBedtimeAlarm()
        applyReminders()
    }

    private func applyReminders() {
        scheduleStreakNudge()
        UNUserNotificationCenter.current()
            .removePendingNotificationRequests(withIdentifiers: [legacyBedtimeID])
        // Top up the AI affirmation pool for future notifications.
        AffirmationProvider.shared.replenish()
    }

    // MARK: - Bedtime pushups (a calm alarm managed from Settings)

    /// Make the store's single bedtime alarm match Settings: create it when
    /// bedtime pushups are switched on, update it when the time or reps
    /// change, delete it when switched off. It is an ordinary `Alarm` to the
    /// rest of the engine (same daemon registration, same challenge, same
    /// stats) — only its `kind` changes the mood: calm tone, no vibration,
    /// "Time to wind down" on the lock screen.
    private func syncBedtimeAlarm() {
        guard let store else { return }
        let enabled = defaults.bool(forKey: AppSettings.bedtimeEnabled)
        let existing = store.bedtimeAlarm

        guard enabled else {
            if let existing { store.delete(existing) }
            return
        }

        let hour = defaults.integer(forKey: AppSettings.bedtimeHour)
        let minute = defaults.integer(forKey: AppSettings.bedtimeMinute)
        let exercise = Exercise(rawValue: defaults.string(forKey: AppSettings.bedtimeExercise) ?? "") ?? .pushup
        // One setting for both kinds: reps, or (×5) seconds for a hold, so
        // switching to the plank doesn't ask for a 5-second hold.
        let stored = max(1, defaults.integer(forKey: AppSettings.bedtimeReps))
        let reps = exercise.kind == .hold ? max(exercise.amountRange.lowerBound, stored * 5) : stored

        if var alarm = existing {
            guard alarm.hour != hour || alarm.minute != minute
                || alarm.pushupCount != reps || !alarm.isEnabled
                || alarm.exercise != exercise
                || alarm.repeatDays.count != 7 else { return }
            alarm.hour = hour
            alarm.minute = minute
            alarm.pushupCount = reps
            alarm.exercise = exercise
            alarm.repeatDays = Set(Weekday.allCases)
            alarm.isEnabled = true
            store.update(alarm)
        } else {
            store.add(Alarm(hour: hour, minute: minute,
                            repeatDays: Set(Weekday.allCases),
                            difficulty: .beginner,
                            pushupCount: reps,
                            exercise: exercise,
                            sound: AlarmSound.bedtime.id,
                            kind: .bedtime))
        }
    }

    /// The moment an alarm starts ringing, drop one encouraging
    /// notification (lock screen / notification list) so the first thing
    /// the user reads is a push toward their pushups. The line comes from
    /// the on-device model when it's available — asked LIVE, with a short
    /// deadline so the notification never waits on it — and otherwise from
    /// the AI-pooled / curated affirmations. Requires notification
    /// permission; silently does nothing without it (the alarm itself is
    /// unaffected). No sound — the alarm is already ringing.
    private func postEncouragement(for alarm: Alarm) {
        let center = UNUserNotificationCenter.current()
        Task { @MainActor in
            let settings = await center.notificationSettings()
            guard settings.authorizationStatus == .authorized
                || settings.authorizationStatus == .provisional else { return }

            // Ask the on-device model for a fresh line, but give it a hard
            // 3-second budget — an alarm-time notification must land NOW.
            // (Bedtime uses its own calm copy — no morning affirmation.)
            var line: String?
            if Intelligence.isAvailable, !alarm.isBedtime {
                line = await withTaskGroup(of: String?.self) { group in
                    group.addTask {
                        (await Intelligence.affirmations(count: 1)).first
                    }
                    group.addTask {
                        try? await Task.sleep(nanoseconds: 3_000_000_000)
                        return nil
                    }
                    let first = await group.next() ?? nil
                    group.cancelAll()
                    return first
                }
            }

            let content = UNMutableNotificationContent()
            if alarm.isBedtime {
                content.title = L("Wind down 🌙")
                content.body = L("A few easy reps, then lights out. Sleep well.")
            } else {
                content.title = L("You’ve got this 💪")
                content.body = line ?? AffirmationProvider.shared.next()
            }
            content.interruptionLevel = .timeSensitive
            // In an async context `add` resolves to the async throwing
            // overload — a failed post is fine to ignore (best-effort).
            try? await center.add(UNNotificationRequest(
                identifier: "encouragement.\(alarm.id.uuidString)",
                content: content, trigger: nil))
        }
    }

    private func scheduleStreakNudge() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [streakNudgeID])
        guard defaults.bool(forKey: AppSettings.streakNudgeEnabled) else { return }

        let content = UNMutableNotificationContent()
        content.title = L("Keep your streak alive 🔥")
        content.body = AffirmationProvider.shared.next()
        content.interruptionLevel = .active

        var comps = DateComponents()
        comps.hour = streakNudgeHour
        comps.minute = 0
        let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: true)
        center.add(UNNotificationRequest(identifier: streakNudgeID, content: content, trigger: trigger))
    }

    // MARK: - App lifecycle

    func appMovedToBackground() {
        stopAlertPoll()
        // Nothing else to do: the system owns alarm delivery. (If a challenge
        // is up, the loud ring keeps playing — the `audio` background mode
        // covers actively-audible playback — and the watchdog keeps it loud.)
    }

    func appBecameActive() {
        // A ring that began behind the lock screen: the game is on screen
        // now, so its music takes over from the alarm tone.
        if challengeIsUp, let ringing = ringingAlarm {
            RingtonePlayer.shared.setRingMusic(ChallengeMusic.file(for: ringing.exercise, song: ringing.song))
        }
        // Takeover, in priority order: a live system alert (or one recorded by
        // the "Do pushups" intent) first, then any fire that passed while we
        // were dead with the pushups never done.
        resumeUnsatisfiedChallenge()
        checkAlarmKitAlerting()
        enforceMissedFires()
        expireStaleWakeCheck()

        startAlertPoll()

        // Keep a healthy pool of fresh AI affirmations ready for notifications.
        AffirmationProvider.shared.replenish()

        // Health check: refresh the authorization state (keeps the permission
        // gate honest) and confirm the daemon still holds every enabled
        // alarm's registration. The sync is diff-based, so even when it runs
        // it only touches what's actually wrong.
        if defaults.bool(forKey: AppSettings.onboarded) {
            Task { @MainActor in
                await self.setupAlarmKitIfAvailable()
                // (Re)start the poll now that `alarmKitActive` is current —
                // on the first activation it may not have been set yet when
                // the synchronous startAlertPoll() above ran.
                self.startAlertPoll()
                if let store = self.store {
                    let alarms = store.alarms
                    if !(await self.alarmKitVerify(alarms)) {
                        self.alarmKitSync(alarms)
                    }
                }
            }
        }
    }

    /// While the app is in FRONT, two things are watched every second:
    ///
    ///   • the wall clock — the moment an enabled alarm's time arrives the
    ///     challenge comes up right here, right now, without waiting for
    ///     the system alert to be noticed. An alarm that fires while the
    ///     user is looking at the app must simply open the exercise page;
    ///     the system alert (if it shows at all) is silenced by the pickup
    ///     below. Front only: our own tone can't start from the background,
    ///     where the system alert is the one that rings;
    ///   • every fifth tick, the daemon's alerting state — the backstop
    ///     under the observer stream and the stop-button intent.
    private func startAlertPoll() {
        stopAlertPoll()
        var tick = 0
        let timer = Timer(timeInterval: 1, repeats: true) { _ in
            Task { @MainActor in
                tick += 1
                let engine = AlarmEngine.shared
                engine.enforceMissedFires()
                if tick % 5 == 0 || engine.defaults.string(forKey: engine.pendingChallengeKey) != nil {
                    engine.checkAlarmKitAlerting()
                }
                #if DEBUG
                if tick % 5 == 0 { await engine.traceDaemonSnapshot() }
                #endif
            }
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        alertPoll = timer
    }

    #if DEBUG
    private var lastSnapshot = ""
    /// Trace the daemon's registrations whenever they change.
    private func traceDaemonSnapshot() async {
#if canImport(AlarmKit)
        if alarmKitActive, #available(iOS 26.0, *) {
            let snapshot = await AlarmKitScheduler.shared.debugSnapshot()
            if snapshot != lastSnapshot {
                lastSnapshot = snapshot
                Self.trace(snapshot)
            }
        }
#endif
    }
    #endif

    /// The alert's stop control was used ("Do workout", or a hardware
    /// button that dismissed the alert) and the intent is running in THIS
    /// process — in front, or in a background launch behind the lock screen.
    /// Ring the challenge now, wherever the app is: the system has already
    /// silenced its own sound, so every second until the app is in front
    /// would otherwise be a silent alarm. Returns whether the challenge is
    /// up for that alarm; when it is not (iOS refused audio from the
    /// background) the handoff note stays and the caller arms the system's
    /// own re-ring as the net.
    func ringRequested(for id: UUID) async -> Bool {
        Self.trace("ring requested for \(id) state=\(UIApplication.shared.applicationState.rawValue)")
        if store == nil { attach(store: .shared, stats: .shared) }
        // A background launch has not brought AlarmKit up yet; without it
        // the guard behind a ring that starts here could not be armed.
        if !alarmKitActive, defaults.bool(forKey: AppSettings.onboarded) {
            await setupAlarmKitIfAvailable()
        }
        let outcome = handleAlarmKitAlerting(id, userRequested: true)
        Self.trace("ring requested for \(id): \(outcome)")
        if outcome.settlesHandoff, defaults.string(forKey: pendingChallengeKey) == id.uuidString {
            defaults.removeObject(forKey: pendingChallengeKey)
        }
        return challengeIsUp && ringingAlarm?.id == id
    }

    /// A notification of ours was tapped (the "alarm still on" volley, the
    /// encouragement line): the user is on their way in. Run the pickup
    /// now rather than waiting for the activation that follows.
    private func notificationOpened() {
        Self.trace("notification opened")
        resumeUnsatisfiedChallenge()
        checkAlarmKitAlerting()
        enforceMissedFires()
    }

    private func stopAlertPoll() {
        alertPoll?.invalidate()
        alertPoll = nil
    }

    // MARK: - AlarmKit bridge (iOS 26+)

    /// Request AlarmKit authorization and start observing alarm state. Sets
    /// `alarmKitActive`. Safe to call more than once. Compiled out entirely on
    /// SDKs without AlarmKit, so the project still builds on older Xcode.
    private func setupAlarmKitIfAvailable() async {
        #if DEBUG
        // `-debugNoAlarmKit 1`: never raise the system permission prompt
        // (it can't be answered when the app is driven from the command line).
        if UserDefaults.standard.bool(forKey: "debugNoAlarmKit") { return }
        #endif
#if canImport(AlarmKit)
        if #available(iOS 26.0, *) {
            let authorized = await AlarmKitScheduler.shared.requestAuthorizationIfNeeded()
            if authorized != alarmKitActive { Self.trace("AlarmKit active: \(authorized)") }
            alarmKitActive = authorized
            if authorized {
                AlarmKitScheduler.shared.startObserving { [weak self] alarmID in
                    self?.handleAlarmKitAlerting(alarmID)
                }
            }
        }
#endif
    }

    /// Alarms whose latest ring is not over yet: the challenge is owed, or a
    /// wake-up check is waiting for its answer.
    private var outstanding: Set<UUID> { Set([unsatisfiedAlarmID, wakeCheck?.alarmID].compactMap { $0 }) }

    private func alarmKitSync(_ alarms: [Alarm]) {
#if canImport(AlarmKit)
        if alarmKitActive, #available(iOS 26.0, *) {
            AlarmKitScheduler.shared.sync(alarms: alarms, outstanding: outstanding)
        }
#endif
    }

    private func alarmKitStop(_ id: UUID) {
#if canImport(AlarmKit)
        if alarmKitActive, #available(iOS 26.0, *) {
            AlarmKitScheduler.shared.stop(alarmID: id)
        }
#endif
    }

    /// Cancel THIS alarm's pending "ring again after Stop" / guard
    /// registration. Called the moment its challenge engages (the in-app
    /// unstoppable ringer owns the situation now) and when it resolves
    /// (pushups done / grace exit) — a leftover re-arm would otherwise fire
    /// spuriously a minute later. Scoped to the one alarm: resolving this
    /// alarm never cancels a re-ring another alarm is still owed.
    private func alarmKitCancelRearm(_ id: UUID) {
#if canImport(AlarmKit)
        if alarmKitActive, #available(iOS 26.0, *) {
            AlarmKitScheduler.shared.cancelRearm(for: id)
        }
#endif
    }

    /// Keep a system-owned GUARD registration ~15 s out for the whole time a
    /// challenge is ringing. The takeover stops the system alert, which means
    /// the ring is owned by THIS process — and a force-quit would silence it
    /// with nothing left in the daemon for this occurrence. The guard closes
    /// that hole: swipe the app away mid-challenge and the system still
    /// fires within ~15 s. Refreshed by the ring watchdog every ~5 s so it
    /// never actually fires while the app is alive (a spurious fire is
    /// self-healing anyway — the alerting pickup silences it instantly while
    /// the challenge is up); cancelled (via `alarmKitCancelRearm`) when the
    /// pushups are done or grace-exited.
    private func alarmKitArmGuard(_ id: UUID) {
#if canImport(AlarmKit)
        if alarmKitActive, #available(iOS 26.0, *) {
            // One refresh at a time: they are serialized in the scheduler,
            // so stacking them up behind a slow one only builds a backlog.
            guard !guardRefreshInFlight else { return }
            guardRefreshInFlight = true
            lastGuardRefresh = Date()
            Task { @MainActor in
                await AlarmKitScheduler.shared.armGuard(for: id)
                self.guardRefreshInFlight = false
            }
        }
#endif
    }

    private var guardRefreshInFlight = false

    /// When the challenge guard was last (re)armed — drives the ~5 s refresh.
    private var lastGuardRefresh = Date.distantPast

    /// Best effort, on `applicationWillTerminate`: the app is being killed
    /// (swiped away) while pushups are still owed — use the termination grace
    /// period to pull the daemon's guard registration in to ~3 s, so the
    /// system alarm is ringing again almost immediately after the kill. If
    /// this doesn't finish in time, the standing ~15 s guard fires instead.
    private func armTerminationGuard() {
#if canImport(AlarmKit)
        if alarmKitActive, #available(iOS 26.0, *) {
            // Only while a challenge is really unanswered. `ringingAlarm`
            // stays set through the success screen, and swiping the app
            // away from THERE used to arm the alarm that had just been
            // beaten: it rang again 3 seconds later, for ten minutes.
            guard let id = challengeIsUp ? ringingAlarm?.id : unsatisfiedAlarmID else { return }
            // `willTerminate` is the LAST code this process runs: the moment
            // it returns, the process exits and any Tasks still queued are
            // simply thrown away — a fire-and-forget `Task { … }` here would
            // NEVER reach the daemon. So the async schedule call is driven to
            // completion NOW: spin the main run loop (which drains the main
            // queue, and with it MainActor tasks) until the guard has landed
            // or the termination grace period is nearly up. If the deadline
            // passes, that's still safe — the standing ~15 s guard is already
            // in the daemon and fires instead; this pull-in only makes the
            // re-ring near-immediate, it is never the only net.
            let landedGate = DispatchGroup()
            landedGate.enter()
            Task { @MainActor in
                await AlarmKitScheduler.shared.armGuard(for: id, after: 3)
                landedGate.leave()
            }
            let deadline = Date().addingTimeInterval(2.5)
            while landedGate.wait(timeout: .now()) != .success && Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            }
        }
#endif
    }

    /// READ-ONLY health check: true when the daemon holds the expected
    /// registration for every enabled alarm (or AlarmKit is unavailable, in
    /// which case there is nothing to verify).
    private func alarmKitVerify(_ alarms: [Alarm]) async -> Bool {
#if canImport(AlarmKit)
        if alarmKitActive, #available(iOS 26.0, *) {
            return await AlarmKitScheduler.shared.verify(alarms: alarms, outstanding: outstanding)
        }
#endif
        return true
    }

    /// If an AlarmKit alarm is ringing right now (or the "Do pushups" intent
    /// recorded one), take it over. Called on launch, on activation, and by
    /// the foreground poll; cheap and idempotent.
    private func checkAlarmKitAlerting() {
#if canImport(AlarmKit)
        if #available(iOS 26.0, *) {
            // The stop-button handoff is honoured whether or not the
            // observer is up yet (on a cold launch from the lock screen it
            // isn't for the first second or two).
            if let raw = defaults.string(forKey: pendingChallengeKey),
               let id = UUID(uuidString: raw) {
                Self.trace("pending challenge key for \(id)")
                // Consume the key only if the takeover actually happened —
                // when this runs during a background launch the challenge
                // must survive for the real foreground activation.
                let outcome = handleAlarmKitAlerting(id)
                Self.trace("handoff for \(id): \(outcome)")
                if outcome.settlesHandoff {
                    defaults.removeObject(forKey: pendingChallengeKey)
                }
            } else if alarmKitActive, !alertCheckInFlight {
                // Daemon read OFF the main thread: a cold daemon connection
                // can stall for seconds, and doing this read synchronously
                // here is what used to freeze the whole UI at launch.
                // Also while a challenge is already up: a system alert
                // that lands for the SAME occurrence (the wall clock got
                // there first) or for a second alarm is silenced — the
                // challenge on screen is the alarm now.
                alertCheckInFlight = true
                Task { @MainActor in
                    defer { self.alertCheckInFlight = false }
                    guard let id = await AlarmKitScheduler.shared.currentlyAlertingID() else { return }
                    self.handleAlarmKitAlerting(id)
                }
            }
        }
#endif
    }

    /// An AlarmKit alarm is alerting while our code is running. Take over —
    /// silence the system alert and ring our own unstoppable challenge tone —
    /// but ONLY while the app is actually frontmost (active or launching to
    /// the front). If this process was merely woken or left resident in the
    /// BACKGROUND (phone locked straight from the app, alarm fired later),
    /// stopping the system alert would silence the alarm outright: iOS will
    /// not let a backgrounded app activate its playback session, so our own
    /// tone never starts and the lock screen goes quiet. In that case the
    /// daemon's alert is left ringing — the "Do workout" slide (or unlocking
    /// into the app) hands the ring to the challenge via the activation
    /// pickup. Returns what came of it (see `RingTakeover`).
    ///
    /// `userRequested` is the alert's own stop control ("Do workout", or a
    /// hardware button that dismissed the alert): the system has ALREADY
    /// silenced its sound, so nothing is lost by trying to ring from the
    /// background — and `beginRinging` only stands the system down once our
    /// own tone is confirmed playing.
    @discardableResult
    private func handleAlarmKitAlerting(_ id: UUID, userRequested: Bool = false) -> RingTakeover {
        Self.trace("alerting \(id) frontmost=\(isFrontmost) requested=\(userRequested) state=\(UIApplication.shared.applicationState.rawValue) ringing=\(ringingAlarm?.id.uuidString ?? "nil")")
        // No alarm list yet: nothing can be judged, so nothing is touched —
        // not the system alert, not the handoff note. (The app delegate
        // attaches the stores at launch, so this is a belt-and-braces case.)
        guard let store else {
            Self.trace("alerting \(id): no store attached yet — left alone")
            return .notReady
        }
        let alarm = store.alarms.first(where: { $0.id == id })
        guard isFrontmost || userRequested else {
            // …with one exception: a ring for an alarm that is already
            // FINISHED (a registration left over from an occurrence the
            // user has answered). Nobody is going to do a workout for it,
            // so it is silenced here rather than left ringing on the lock
            // screen. An alarm that is owed, or one we can't identify, is
            // never touched from the background.
            if let alarm, !isOwed(alarm) {
                alarmKitStop(id)
                alarmKitCancelRearm(id)
                return .notOwed
            }
            #if DEBUG
            DebugHooks.alertLeftRinging(id)
            #endif
            return .deferred
        }
        if challengeIsUp {
            // The challenge is the alarm now — as long as it can be HEARD.
            // If our tone has been silenced and cannot be restarted (the
            // app is in the background and iOS will not give the session
            // back), this system alert is the only thing ringing: leave it.
            if RingtonePlayer.shared.isAudible || isFrontmost {
                alarmKitStop(id)
            }
            return .alreadyRinging
        }
        guard let alarm else {
            // Not one of our alarms (deleted since it was registered). Log
            // it loudly, because to the user this looks like an alarm that
            // "never went off". Missed-fire enforcement remains the backstop.
            Self.trace("alerting id \(id) is not one of our alarms — silenced, not rung")
            alarmKitStop(id)
            return .notOwed
        }
        guard isOwed(alarm) else {
            // A registration left over from an occurrence that is already
            // finished (or long expired): silence it, clear out whatever
            // else is queued behind it, and do NOT ring.
            Self.trace("alerting \(id) is NOT owed (finished occurrence) — silenced")
            alarmKitStop(id)
            alarmKitCancelRearm(id)
            return .notOwed
        }
        return beginRinging(for: alarm) ? .rang : .deferred
    }

    // MARK: - Ringing / completion

    /// Start the challenge's ring. Returns whether it is up.
    ///
    /// ORDER MATTERS: our own tone is started FIRST, and only once it is
    /// confirmed playing is the system stood down (its alert stopped, its
    /// re-ring replaced by the guard). From the foreground the tone always
    /// starts. From the background iOS may refuse the playback session; in
    /// that case NOTHING is changed — the system alert / re-ring chain is
    /// still the alarm, and this returns false so the caller keeps it armed.
    /// The alarm can never end up silenced by a takeover that did not ring.
    @discardableResult
    private func beginRinging(for stored: Alarm) -> Bool {
        // De-dupe: the observer, the launch/activation pickup, and the
        // foreground poll can all notice the same ring. First one wins.
        if challengeIsUp, ringingAlarm?.id == stored.id { return true }
        let inBackground = !isFrontmost

        // What actually rings: the user's alarm with anything Pro swapped
        // for its free equivalent if they aren't Pro, and — for a "Surprise
        // me" alarm — today's exercise drawn now. A re-ring of the same
        // occurrence (app killed mid-challenge) keeps the exercise it drew.
        var alarm = prepared(stored, sameOccurrence: unsatisfiedAlarmID == stored.id)
        let fileName = AlarmSound.resolve(alarm.sound).fileName
        // "Mix it up" is settled here, once: the screen shows, and dances
        // to, the very track that is playing.
        if alarm.exercise == .dance { alarm.song = DanceTrack.pick(alarm.song).id }
        // Dance and the flying game are played to their own music, from the
        // ring's first note. Only on screen, though: while the phone is
        // still locked the alarm sounds like the alarm that was set
        // (`appBecameActive` brings the music in).
        if !inBackground { RingtonePlayer.shared.setRingMusic(ChallengeMusic.file(for: alarm.exercise, song: alarm.song)) }

        let audible = RingtonePlayer.shared.startRinging(fileName: fileName, calm: alarm.isBedtime)
        if inBackground, !audible {
            Self.trace("beginRinging \(stored.id): no audio from the background — the system keeps this ring")
            return false
        }

        // A celebration from the previous ring is still on screen (Done was
        // never tapped): the new ring takes the screen. Close that one out
        // exactly as Done would have.
        if ringingAlarm != nil, completion != nil {
            Self.trace("a new ring replaces the celebration still on screen")
            ringingAlarm = nil
            if let store { rescheduleAll(store.alarms) }
        }
        Self.trace("beginRinging \(stored.id) \(stored.exercise.rawValue) x\(stored.amount) background=\(inBackground) audible=\(audible)")

        // A wake-up check for this alarm that went unanswered is what just
        // rang; it is over (finishing the challenge starts a fresh one).
        if wakeCheck?.alarmID == alarm.id { clearWakeCheck(cancelGuard: false) }

        // A re-ring of an occurrence that was already engaged (app killed
        // mid-challenge — `unsatisfiedAlarmID` still points at it) was
        // counted the first time.
        let alreadyEngaged = unsatisfiedAlarmID == alarm.id

        completion = nil

        // Our ringer is playing: silence the system alert if it is also
        // sounding for this alarm. Then immediately arm the guard: from
        // this moment the ring lives in THIS process, so the daemon must
        // hold a backup in case the process is killed.
        //
        // NOTE: a pending post-Stop re-arm is deliberately NOT cancelled here.
        // `armGuard` REPLACES it schedule-first (the new guard is verified in
        // the daemon before the old registration is cancelled — see
        // AlarmKitScheduler.rearm). Cancelling it up front would open a
        // kill window between the cancel and the guard landing in which the
        // daemon holds NOTHING — swipe the app away in that instant and no
        // alarm ever fires again for this occurrence. And if the guard failed
        // to land at all, the old re-arm must still be there as the net.
        alarmKitStop(alarm.id)
        alarmKitArmGuard(alarm.id)

        stats?.logFire(alarmID: alarm.id)
        if !alreadyEngaged { StoreManager.shared.registerAlarmRing() }

        markUnsatisfied(alarm.id)
        // This occurrence is now ENGAGED (the unsatisfied flag owns it from
        // here), so its missed-fire record moves on to the next occurrence.
        refreshExpectedFire(for: alarm)
        ringToken = UUID()
        ringingAlarm = alarm
        startRingWatchdog(fileName: fileName, calm: alarm.isBedtime)
        postEncouragement(for: alarm)
        return true
    }

    /// Keep the ring loud for the ENTIRE challenge, even while backgrounded
    /// mid-ring (audio interruptions, the camera starting, etc. can silence the
    /// player; `startRinging` is a no-op while it's genuinely still playing).
    /// Also pulses the vibration motor each tick while the challenge is up
    /// (wake-up alarms only — the bedtime alarm is deliberately gentle).
    private func startRingWatchdog(fileName: String, calm: Bool) {
        stopRingWatchdog()
        let timer = Timer(timeInterval: 2, repeats: true) { _ in
            Task { @MainActor in
                let engine = AlarmEngine.shared
                guard let ringing = engine.ringingAlarm, engine.completion == nil else { return }
                let audible = RingtonePlayer.shared.startRinging(fileName: fileName, calm: calm)
                // Not over a game's music: the buzzing of a phone propped on
                // a table is loud, and shakes the camera the game sees with.
                if !calm, !RingtonePlayer.shared.isPlayingMusic { AudioServicesPlaySystemSound(kSystemSoundID_Vibrate) }
                // The guard is the system's own alarm, held just out of
                // reach while OUR tone is ringing. If our tone has gone
                // quiet and will not restart, stop holding it back: within
                // seconds the system rings in our place.
                guard audible || engine.isFrontmost else {
                    AlarmEngine.trace("watchdog: ring is NOT audible — letting the system guard fire")
                    return
                }
                // Keep the daemon's guard registration ~15 s ahead of "now"
                // for as long as the challenge is up (see alarmKitArmGuard):
                // refreshed every ~5 s, so at any instant the system holds a
                // fire 10–15 s out, ready for a swipe-away.
                if Date().timeIntervalSince(engine.lastGuardRefresh) > 5 {
                    engine.alarmKitArmGuard(ringing.id)
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        ringWatchdog = timer
    }

    private func stopRingWatchdog() {
        ringWatchdog?.invalidate()
        ringWatchdog = nil
    }

    /// The challenge produced a form report (M12) — on completion, or on an
    /// emergency exit after enough reps. Stored for the alarm list's Form card.
    func recordFormReport(_ report: FormReport) {
        stats?.saveFormReport(report)
    }

    /// The user finished the pushups. Stops the alarm and hands off to the
    /// celebration screen (the cover stays up until `finishCelebration()`).
    func completeChallenge(for alarm: Alarm) {
        Self.trace("completeChallenge \(alarm.id)")
        #if DEBUG
        DebugHooks.mark("completeChallenge begin")
        defer { DebugHooks.mark("completeChallenge end") }
        #endif
        stopRingWatchdog()
        #if DEBUG
        DebugHooks.mark("T watchdog")
        #endif
        RingtonePlayer.shared.stopRinging(victoryNext: true)
        #if DEBUG
        DebugHooks.mark("T stopRinging")
        #endif
        alarmKitStop(alarm.id)        // end the alerting system alarm, if any.
        alarmKitCancelRearm(alarm.id) // pushups done — no re-ring owed FOR THIS ALARM.
        #if DEBUG
        DebugHooks.mark("T alarmkit")
        #endif
        // NOTE: a repeating alarm's weekly registration is deliberately NOT
        // cancelled — it already covers the next occurrence by itself. Other
        // alarms' registrations and re-arms are never touched here.
        stats?.logCompletion(reps: alarm.amount, exercise: alarm.exercise)
        #if DEBUG
        DebugHooks.mark("T logCompletion")
        #endif
        Analytics.log(.alarmDone, ["reps": alarm.amount, "exercise": alarm.exercise.rawValue,
                                   "bedtime": alarm.isBedtime])
        Analytics.logOnce(.firstAlarmDone, ["reps": alarm.amount, "exercise": alarm.exercise.rawValue])
        #if DEBUG
        DebugHooks.mark("T analytics")
        #endif
        clearUnsatisfied()
        markResolved(alarm)
        defaults.removeObject(forKey: surpriseChoiceKey(alarm.id))
        // Wake-up check (wake alarms only): started before the one-off
        // bookkeeping below, which must leave the alarm enabled while a
        // check is pending — the daemon only keeps re-ring registrations
        // for alarms that are still on.
        let checking = startWakeCheckIfNeeded(for: alarm)
        #if DEBUG
        DebugHooks.mark("T wakecheck")
        #endif
        // Retire THIS alarm's missed-fire record NOW, not at celebration
        // dismissal — if the app dies during the celebration, a stale record
        // would re-ring an already-satisfied alarm on the next launch.
        refreshExpectedFire(for: alarm)
        #if DEBUG
        DebugHooks.mark("T expected")
        #endif
        // A one-off is switched off through the store, which already runs a
        // full reschedule (daemon sync + reminders + widget) — don't apply
        // the reminders a second time in that case.
        if checking || !disableIfOneOff(alarm) {
            applyReminders()   // refresh streak-nudge copy with the new streak
            // …and sweep the daemon: anything it still holds for this
            // occurrence that the cancel above could not see (a re-ring
            // registered by a process that was killed before it could write
            // it down) goes now, not when the celebration is dismissed.
            if let store { alarmKitSync(store.alarms) }
        }
        absorbRings(answeredBy: alarm)
        #if DEBUG
        DebugHooks.mark("T reminders")
        #endif

        let completed = stats?.events.filter { $0.isCompleted && $0.alarmID != StatsStore.freeWorkoutID }.count ?? 0
        completion = CelebrationInfo(
            pushups: alarm.amount,
            streak: stats?.currentStreak ?? 0,
            totalPushups: stats?.totalPushups ?? 0,
            exercise: alarm.exercise,
            completedAt: Date(),
            isBedtime: alarm.isBedtime,
            report: latestReport(for: alarm.exercise),
            wakeCheckMinutes: checking ? alarm.wakeCheckMinutes : 0,
            askForRating: !alarm.isBedtime && RatingPrompt.shouldAsk(completedAlarms: completed))
        // ringingAlarm stays set so the cover remains and shows the celebration.
    }

    /// One workout answers every alarm that has already come due. People set
    /// a second and third alarm a few minutes after the first as a backup:
    /// they go off during the workout, or were slept through before it —
    /// and each used to ring a whole new challenge the instant the last one
    /// was finished. The user is demonstrably up and has just exercised:
    /// those rings are answered too. (Alarms still to come are not touched.)
    private func absorbRings(answeredBy finished: Alarm) {
        guard let store else { return }
        let now = Date().timeIntervalSince1970
        for other in store.alarms where other.id != finished.id && other.isEnabled && !other.isBedtime {
            guard scheduleOwes(other, now: now) else { continue }
            Self.trace("\(other.id) had come due too: answered by the same workout")
            alarmKitStop(other.id)
            alarmKitCancelRearm(other.id)
            if defaults.string(forKey: pendingChallengeKey) == other.id.uuidString {
                defaults.removeObject(forKey: pendingChallengeKey)
            }
            markResolved(other)
            refreshExpectedFire(for: other)
            disableIfOneOff(other)
        }
        // "Still up?" about an earlier alarm, asked while this one was being
        // beaten: the workout is the answer.
        if let check = wakeCheck, check.alarmID != finished.id, check.isDue { endWakeCheck() }
    }

    /// The coach's report for the session that just ended, if it produced
    /// one (it is recorded a moment before completion).
    private func latestReport(for exercise: Exercise) -> FormReport? {
        guard let report = stats?.lastFormReport, report.exercise == exercise,
              Date().timeIntervalSince(report.date) < 30 else { return nil }
        return report
    }

    // MARK: - Surprise me

    private func surpriseChoiceKey(_ id: UUID) -> String { "surprise.choice." + id.uuidString }
    private let surpriseLastKey = "surprise.last"

    /// See `beginRinging`.
    private func prepared(_ stored: Alarm, sameOccurrence: Bool) -> Alarm {
        var alarm = stored
        guard stored.surprise else { return alarm }
        let pool = Exercise.allCases
        if sameOccurrence,
           let raw = defaults.string(forKey: surpriseChoiceKey(stored.id)),
           let kept = Exercise(rawValue: raw), pool.contains(kept) {
            alarm.exercise = kept
            alarm.amount = kept.defaultAmount(for: alarm.difficulty)
        } else {
            let last = defaults.string(forKey: surpriseLastKey).flatMap(Exercise.init(rawValue:))
            alarm = alarm.resolvedForRing(pool: pool, avoiding: last)
            defaults.set(alarm.exercise.rawValue, forKey: surpriseChoiceKey(stored.id))
            defaults.set(alarm.exercise.rawValue, forKey: surpriseLastKey)
        }
        alarm.surprise = false   // resolved: from here on it is a plain alarm
        return alarm
    }

    // MARK: - Wake-up check
    //
    // "Did you actually get up?" A few minutes after the challenge is done,
    // the app asks. The user has `wakeCheckAnswerWindow` seconds to tap
    // "I'm up"; otherwise the alarm rings again and the challenge is owed
    // again. Mechanically it is the SAME system re-ring registration that
    // guards a live challenge (`AlarmKitScheduler.armGuard`), parked at the
    // check's deadline — so it fires even if the app is closed or killed —
    // and answering simply cancels it.

    /// Start a check for this alarm if it asks for one. Returns true when a
    /// check is now pending.
    private func startWakeCheckIfNeeded(for alarm: Alarm) -> Bool {
        guard alarm.wakeCheckMinutes > 0, !alarm.isBedtime else { return false }
        // The re-ring is a system alarm; without AlarmKit there is nothing to
        // ring, so no check. (DEBUG builds may run the rest of the flow in
        // the Simulator with `-debugWakeCheckWithoutAlarmKit 1`.)
        #if DEBUG
        let canRering = alarmKitActive || UserDefaults.standard.bool(forKey: "debugWakeCheckWithoutAlarmKit")
        #else
        let canRering = alarmKitActive
        #endif
        guard canRering else { return false }
        // One question at a time. An older alarm's check is replaced by this
        // one — re-ring and all: left in the system it rang for a check
        // that was no longer on screen and could not be answered.
        if let older = wakeCheck, older.alarmID != alarm.id { endWakeCheck() }
        let due = Date().addingTimeInterval(TimeInterval(alarm.wakeCheckMinutes * 60))
        let check = WakeCheck(alarmID: alarm.id, dueAt: due,
                              deadline: due.addingTimeInterval(Self.wakeCheckAnswerWindow))
        wakeCheck = check
        if let data = try? JSONEncoder().encode(check) { defaults.set(data, forKey: wakeCheckKey) }
        #if DEBUG
        DebugHooks.log("👀 wake-up check armed: asks at \(due), re-rings at \(check.deadline)")
        #endif

#if canImport(AlarmKit)
        if #available(iOS 26.0, *) {
            Task { @MainActor in
                // Let any guard refresh that was in flight when the challenge
                // ended land first; this registration must be the last word.
                try? await Task.sleep(for: .seconds(2))
                guard self.wakeCheck == check else { return }
                await AlarmKitScheduler.shared.armGuard(
                    for: alarm.id, after: max(5, check.deadline.timeIntervalSinceNow))
            }
        }
#endif
        // The question itself. (If notifications are off the in-app card is
        // the only prompt; the re-ring happens either way.)
        let content = UNMutableNotificationContent()
        content.title = L("Still up?")
        content.body = L("Tap “I’m up” within %d seconds or your alarm rings again.",
                         Int(Self.wakeCheckAnswerWindow))
        content.sound = .default
        content.interruptionLevel = .timeSensitive
        let trigger = UNTimeIntervalNotificationTrigger(
            timeInterval: max(1, due.timeIntervalSinceNow), repeats: false)
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: wakeCheckNotificationID, content: content, trigger: trigger)) { error in
            #if DEBUG
            DebugHooks.log("👀 wake-up check notification scheduled" + (error.map { ": FAILED \($0)" } ?? ""))
            #endif
        }
        return true
    }

    /// The user answered "I'm up" in time. The re-ring is cancelled and the
    /// alarm's occurrence is finally over.
    func confirmAwake() {
        guard let check = wakeCheck, check.isDue else { return }
        #if DEBUG
        DebugHooks.log("👀 wake-up check answered: re-ring cancelled")
        #endif
        endWakeCheck()
    }

    /// The pending check is over for good: no re-ring, and a one-off that
    /// was kept switched on only for the check goes off — it must not come
    /// back tomorrow.
    private func endWakeCheck() {
        guard let check = wakeCheck else { return }
        clearWakeCheck(cancelGuard: true)
        if let alarm = store?.alarms.first(where: { $0.id == check.alarmID }) { disableIfOneOff(alarm) }
    }

    private func clearWakeCheck(cancelGuard: Bool) {
        guard let check = wakeCheck else { return }
        wakeCheck = nil
        defaults.removeObject(forKey: wakeCheckKey)
        UNUserNotificationCenter.current()
            .removePendingNotificationRequests(withIdentifiers: [wakeCheckNotificationID])
        UNUserNotificationCenter.current()
            .removeDeliveredNotifications(withIdentifiers: [wakeCheckNotificationID])
        if cancelGuard { alarmKitCancelRearm(check.alarmID) }
    }

    #if DEBUG
    /// Ring `alarm` right now, as if the system had fired it (see `DebugHooks`).
    func debugRing(_ alarm: Alarm) { beginRinging(for: alarm) }
    /// The success screen, as if that exercise had just turned an alarm off.
    func debugCelebrate(_ exercise: Exercise, wakeCheck: Int = 0) {
        let amount = exercise.kind == .hold ? 30 : (exercise == .hunt ? 1 : 10)
        ringingAlarm = Alarm(hour: 7, minute: 0, exercise: exercise)
        completion = CelebrationInfo(pushups: amount, streak: stats?.currentStreak ?? 0, totalPushups: stats?.totalPushups ?? 0,
                                     exercise: exercise, isBedtime: UserDefaults.standard.bool(forKey: "debugBedtime"),
                                     report: latestReport(for: exercise),
                                     wakeCheckMinutes: max(wakeCheck, UserDefaults.standard.integer(forKey: "debugRingWakeCheck")))
    }

    /// Put a wake-up check on the table without ringing anything.
    func debugStartWakeCheck(dueIn seconds: TimeInterval) {
        let due = Date().addingTimeInterval(seconds)
        wakeCheck = WakeCheck(alarmID: UUID(), dueAt: due,
                              deadline: due.addingTimeInterval(Self.wakeCheckAnswerWindow))
    }
    #endif

    /// Housekeeping on activation: a check whose deadline passed while the
    /// app wasn't running has already rung through the system; if the alarm
    /// isn't ringing now, forget it.
    private func expireStaleWakeCheck() {
        guard let check = wakeCheck, ringingAlarm == nil, store != nil,
              Date().timeIntervalSince(check.deadline) > 15 * 60 else { return }
        endWakeCheck()
    }

    /// A free workout (the alarm list's workout button — no alarm ringing)
    /// ended with `reps` counted. Logged as a completed session so it adds
    /// to today's total and the streak exactly like an alarm or bedtime
    /// session; the widget and streak-nudge copy are refreshed to match.
    /// Returns the celebration to show, or nil if no reps were done.
    func completeFreeWorkout(reps: Int, exercise: Exercise = .pushup) -> CelebrationInfo? {
        guard reps > 0 else { return nil }
        stats?.logFreeWorkout(reps: reps, exercise: exercise)
        applyReminders()
        WidgetBridge.save(alarms: store?.alarms ?? [],
                          streak: stats?.currentStreak ?? 0,
                          totalPushups: stats?.totalPushups ?? 0)
        return CelebrationInfo(
            pushups: reps,
            streak: stats?.currentStreak ?? 0,
            totalPushups: stats?.totalPushups ?? 0,
            exercise: exercise,
            completedAt: Date(),
            report: latestReport(for: exercise))
    }

    /// Dismiss the celebration and close the alarm cover. We clear only
    /// `ringingAlarm` (which drives the cover); `completion` is reset on the next
    /// `beginRinging`. Toggling `completion` here would briefly re-render the
    /// challenge view — restarting the camera — while the cover is dismissing,
    /// which could hang the UI.
    func finishCelebration() {
        Self.trace("finishCelebration")
        #if DEBUG
        DebugHooks.mark("finishCelebration begin")
        defer { DebugHooks.mark("finishCelebration end") }
        #endif
        RingtonePlayer.shared.stopVictory()
        ringingAlarm = nil
        // Full re-sync: fresh missed-fire records, one-off alarms re-registered
        // for their next occurrence if re-enabled.
        if let store { rescheduleAll(store.alarms) }
        // A DIFFERENT alarm's fire may have been owed while this one rang
        // (its past-due record survives every reschedule) — ring it now
        // rather than on the next activation.
        enforceMissedFires()
    }

    /// Emergency exit for a genuinely stuck user. Turns the alarm off WITHOUT
    /// logging a completion — so it counts as missed and breaks the streak.
    func graceExit(for alarm: Alarm) {
        stopRingWatchdog()
        RingtonePlayer.shared.stopRinging()
        alarmKitStop(alarm.id)
        alarmKitCancelRearm(alarm.id)
        stats?.abandonOpenEvent()   // stays a missed fire; next ring starts fresh
        clearUnsatisfied()
        markResolved(alarm)
        if wakeCheck?.alarmID == alarm.id { clearWakeCheck(cancelGuard: false) }
        defaults.removeObject(forKey: surpriseChoiceKey(alarm.id))
        refreshExpectedFire(for: alarm)
        disableIfOneOff(alarm)
        completion = nil
        ringingAlarm = nil
        if let store { rescheduleAll(store.alarms) }
    }

    /// Scoped refresh of ONE alarm's missed-fire record: the occurrence that
    /// just resolved is answered, so the record must point at the alarm's
    /// NEXT occurrence (or disappear if the alarm is now disabled). Other
    /// alarms' records are left exactly as they are — an unanswered fire of a
    /// DIFFERENT alarm must survive this alarm being satisfied.
    private func refreshExpectedFire(for alarm: Alarm) {
        var dict = (defaults.dictionary(forKey: expectedFiresKey) as? [String: TimeInterval]) ?? [:]
        let current = store?.alarms.first(where: { $0.id == alarm.id }) ?? alarm
        // "Next" is taken from 90 s ahead: a ring that lands a moment EARLY
        // must not find its own occurrence still in the future, record it
        // as the next one, and then ring again when that second arrives.
        if current.isEnabled, let date = current.nextFireDate(after: Date().addingTimeInterval(90)) {
            dict[alarm.id.uuidString] = date.timeIntervalSince1970
        } else {
            dict.removeValue(forKey: alarm.id.uuidString)
        }
        defaults.set(dict, forKey: expectedFiresKey)
    }

    /// Switch a one-off alarm off after it resolves. Returns true when the
    /// store was updated (which itself triggers a full `rescheduleAll`).
    @discardableResult
    private func disableIfOneOff(_ alarm: Alarm) -> Bool {
        guard alarm.repeatDays.isEmpty,
              var stored = store?.alarms.first(where: { $0.id == alarm.id }),
              stored.isEnabled else { return false }
        if stored.isQuick {
            store?.delete(stored)   // a quick alarm is gone once it has rung
            return true
        }
        stored.isEnabled = false
        store?.update(stored)   // triggers rescheduleAll → daemon cleanup
        return true
    }

    // MARK: - Unsatisfied flag (persisted)

    /// When the unsatisfied challenge was first engaged — a re-ring of the
    /// same occurrence keeps the original time (see `owedWindow`).
    private let unsatisfiedSinceKey = "unsatisfiedSince.v1"

    private func markUnsatisfied(_ alarmID: UUID) {
        if unsatisfiedAlarmID != alarmID || defaults.object(forKey: unsatisfiedSinceKey) == nil {
            defaults.set(Date().timeIntervalSince1970, forKey: unsatisfiedSinceKey)
        }
        unsatisfiedAlarmID = alarmID
        defaults.set(alarmID.uuidString, forKey: unsatisfiedKey)
    }

    private func clearUnsatisfied() {
        unsatisfiedAlarmID = nil
        defaults.removeObject(forKey: unsatisfiedKey)
        defaults.removeObject(forKey: unsatisfiedSinceKey)
    }

    // MARK: - UNUserNotificationCenterDelegate (reminders only)

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        // Streak / bedtime reminders show as normal banners. Anything else is a
        // relic from an older build's alarm notifications — suppress it; alarms
        // ring exclusively through AlarmKit + the engine now.
        if Self.reminderIDs.contains(notification.request.identifier) {
            return [.banner, .sound, .list]
        }
        return []
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        await MainActor.run { AlarmEngine.shared.notificationOpened() }
    }
}

/// A pending "Still up?" check (see `AlarmEngine` ▸ Wake-up check).
struct WakeCheck: Codable, Equatable {
    var alarmID: UUID
    /// When the question is asked.
    var dueAt: Date
    /// When the alarm re-rings if it hasn't been answered.
    var deadline: Date

    /// The question is on the table right now.
    var isDue: Bool { Date() >= dueAt }
}
