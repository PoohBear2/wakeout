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

    /// The alarm currently ringing (drives the full-screen challenge cover).
    @Published var ringingAlarm: Alarm?

    /// Set when the pushups are completed — RingingView swaps to the celebration
    /// screen while this is non-nil, then `finishCelebration()` closes the cover.
    @Published var completion: CelebrationInfo?

    /// Set by `finishCelebration` when the alarm that just ended was the
    /// FREE alarm (the tier locked the moment it rang): the alarm list
    /// opens the post-alarm paywall once the cover is down, then clears it.
    @Published var postAlarmUpsellDue = false

    /// The alarm the user must beat with pushups, if any. Persisted.
    @Published private(set) var unsatisfiedAlarmID: UUID?

    /// A pending wake-up check, if any (see "Wake-up check" below). Persisted.
    @Published private(set) var wakeCheck: WakeCheck?

    weak var store: AlarmStore?
    weak var stats: StatsStore?

    private let defaults = UserDefaults.standard
    private let unsatisfiedKey = "unsatisfiedAlarmID.v1"
    private let expectedFiresKey = "expectedFires.v1"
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
    private let wakeCheckKey = "wakeCheck.v1"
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

    /// Watches the Pro entitlement: the moment it changes, the alarms are
    /// re-synced with the daemon — a purchase re-registers alarms that the
    /// free-tier lock had cancelled; a refund/lapse cancels them again.
    private var entitlementWatcher: AnyCancellable?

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

    func configure(store: AlarmStore, stats: StatsStore) async {
        self.store = store
        self.stats = stats
        AppSettings.registerDefaults(defaults)
        // The free-alarm counter can never exceed the alarms actually on
        // record (free workouts don't ring, so they're left out).
        StoreManager.shared.reconcileFreeAlarms(
            ringsOnRecord: stats.events.filter { $0.alarmID != StatsStore.freeWorkoutID }.count)
        AppLanguage.syncAppGroupIfNeeded()   // widget language, pre-App-Group installs
        UNUserNotificationCenter.current().delegate = self

        if !configured {
            store.onAlarmsChanged = { [weak self] alarms in
                self?.rescheduleAll(alarms)
            }
            entitlementWatcher = StoreManager.shared.$isPro
                .removeDuplicates()
                .dropFirst()
                .sink { [weak self] _ in
                    guard let self, let store = self.store else { return }
                    self.rescheduleAll(store.alarms)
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
            configured = true
        }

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
        if let id = unsatisfiedAlarmID {
            if let alarm = store.alarms.first(where: { $0.id == id }) {
                // Still inside its ring window → the challenge comes back.
                // Long past it → that ring is over (see `owedWindow`).
                let since = defaults.object(forKey: unsatisfiedSinceKey) as? TimeInterval
                if let since, Date().timeIntervalSince1970 - since > Self.owedWindow {
                    retireStaleRing(alarm)
                } else {
                    beginRinging(for: alarm)
                }
            } else {
                clearUnsatisfied()
            }
        }
        checkAlarmKitAlerting()
        enforceMissedFires()
        expireStaleWakeCheck()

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
    /// and after every resolved challenge. Order matters: the daemon sync is
    /// first so an edited alarm is re-registered immediately.
    func rescheduleAll(_ alarms: [Alarm]) {
        // Free alarms used up and not Pro: NOTHING may ring. The daemon is
        // synced to an empty list (cancelling every registration it holds),
        // the missed-fire records are dropped, and the widget shows no next
        // alarm. The store itself is untouched — subscribing runs this again
        // (see `entitlementWatcher`) with the real list.
        let alarms = schedulable(alarms)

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

    /// The alarms that may actually be registered and rung right now: all of
    /// them, or none once the free tier is locked (`StoreManager.isLocked`).
    /// Every path that pushes alarms into the daemon goes through this.
    ///
    /// NOT while a challenge is up: the free alarm's own ring is what locks
    /// the tier, and completing it kicks off async daemon work (stop the
    /// alert, cancel the guard chain) that looks alarms up by their daemon
    /// mapping. Syncing to an empty list in the same breath would drop those
    /// mappings before that work lands, leaving a live guard registration
    /// nobody can cancel — which then fires as a system alarm over the app.
    /// So the empty sync waits for `finishCelebration` (ringingAlarm = nil),
    /// by which point everything from completion has settled.
    ///
    /// In the default (freemium) model nothing is ever withheld except the
    /// Pro-only bedtime alarm; alarms are passed through
    /// `StoreManager.effective` so a free user's registration carries a
    /// sound they actually have.
    private func schedulable(_ alarms: [Alarm]) -> [Alarm] {
        let manager = StoreManager.shared
        if manager.isLocked && ringingAlarm == nil { return [] }
        return alarms
            .filter { !($0.isBedtime && manager.isBedtimeLocked) || $0.id == ringingAlarm?.id }
            .map { manager.effective($0) }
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
        guard ringingAlarm == nil, let store else { return }
        guard let dict = defaults.dictionary(forKey: expectedFiresKey) as? [String: TimeInterval]
        else { return }

        let now = Date().timeIntervalSince1970
        var owed: [(alarm: Alarm, due: TimeInterval)] = []
        for (key, due) in dict where due <= now {
            guard let id = UUID(uuidString: key),
                  let alarm = store.alarms.first(where: { $0.id == id }), alarm.isEnabled
            else { continue }
            if isOwed(alarm) {
                owed.append((alarm, due))
            } else {
                // Its ring window is long gone: that occurrence is over. An
                // alarm rings at its time, not hours later when the app is
                // next opened.
                retireStaleRing(alarm)
            }
        }
        // If several fires were missed, enforce the most recent one.
        guard let missed = owed.max(by: { $0.due < $1.due }) else { return }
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
    /// passed within `owedWindow` and was never answered.
    ///
    /// This is what keeps a FINISHED alarm quiet: completing the challenge
    /// moves the alarm's record on to its next occurrence (or removes it,
    /// for a one-off), so any registration still left in the daemon for the
    /// finished occurrence is recognised as stale and silenced instead of
    /// starting the challenge again.
    private func isOwed(_ alarm: Alarm) -> Bool {
        if unsatisfiedAlarmID == alarm.id || wakeCheck?.alarmID == alarm.id { return true }
        let records = (defaults.dictionary(forKey: expectedFiresKey) as? [String: TimeInterval]) ?? [:]
        let now = Date().timeIntervalSince1970
        // No record, or one that points at a future occurrence: nothing is
        // outstanding. (A minute of slack for a fire that lands early.)
        guard let due = records[alarm.id.uuidString], due <= now + 60 else { return false }
        if now - due <= Self.owedWindow { return true }
        // The record is an OLD unanswered fire — but a newer occurrence of a
        // repeating alarm may be the one ringing now.
        if let recent = alarm.nextFireDate(after: Date(timeIntervalSince1970: now - Self.owedWindow)),
           recent.timeIntervalSince1970 <= now + 60 {
            return true
        }
        return false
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
        // Takeover, in priority order: a live system alert (or one recorded by
        // the "Do pushups" intent) first, then any fire that passed while we
        // were dead with the pushups never done.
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
                    let alarms = self.schedulable(store.alarms)
                    if !(await self.alarmKitVerify(alarms)) {
                        self.alarmKitSync(alarms)
                    }
                }
            }
        }
    }

    private func startAlertPoll() {
        stopAlertPoll()
        guard alarmKitActive else { return }
        let timer = Timer(timeInterval: 5, repeats: true) { _ in
            Task { @MainActor in AlarmEngine.shared.checkAlarmKitAlerting() }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        alertPoll = timer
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
            alarmKitActive = authorized
            if authorized {
                AlarmKitScheduler.shared.startObserving { [weak self] alarmID in
                    self?.handleAlarmKitAlerting(alarmID)
                }
            }
        }
#endif
    }

    private func alarmKitSync(_ alarms: [Alarm]) {
#if canImport(AlarmKit)
        if alarmKitActive, #available(iOS 26.0, *) {
            AlarmKitScheduler.shared.sync(alarms: alarms)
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
            guard let id = ringingAlarm?.id ?? unsatisfiedAlarmID else { return }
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
            return await AlarmKitScheduler.shared.verify(alarms: alarms)
        }
#endif
        return true
    }

    /// If an AlarmKit alarm is ringing right now (or the "Do pushups" intent
    /// recorded one), take it over. Called on launch, on activation, and by
    /// the foreground poll; cheap and idempotent.
    private func checkAlarmKitAlerting() {
#if canImport(AlarmKit)
        if alarmKitActive, #available(iOS 26.0, *) {
            if let raw = defaults.string(forKey: pendingChallengeKey),
               let id = UUID(uuidString: raw) {
                // Consume the key only if the takeover actually happened —
                // when this runs during a background launch the challenge
                // must survive for the real foreground activation.
                if handleAlarmKitAlerting(id) {
                    defaults.removeObject(forKey: pendingChallengeKey)
                }
            } else if ringingAlarm == nil, !alertCheckInFlight {
                // Daemon read OFF the main thread: a cold daemon connection
                // can stall for seconds, and doing this read synchronously
                // here is what used to freeze the whole UI at launch.
                alertCheckInFlight = true
                Task { @MainActor in
                    defer { self.alertCheckInFlight = false }
                    guard self.ringingAlarm == nil,
                          let id = await AlarmKitScheduler.shared.currentlyAlertingID() else { return }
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
    /// pickup. Returns whether the takeover happened.
    @discardableResult
    private func handleAlarmKitAlerting(_ id: UUID) -> Bool {
        guard UIApplication.shared.applicationState != .background else {
            return false
        }
        alarmKitStop(id)
        guard ringingAlarm == nil else { return true }
        guard let alarm = store?.alarms.first(where: { $0.id == id }) else {
            // The system alert was just silenced for an id we can't resolve —
            // log it loudly, because to the user this looks like an alarm that
            // "never went off". Missed-fire enforcement remains the backstop.
            return true
        }
        guard isOwed(alarm) else {
            // A registration left over from an occurrence that is already
            // finished (or long expired). It was silenced above; clear out
            // whatever else is queued behind it and do NOT ring.
            alarmKitCancelRearm(id)
            return true
        }
        beginRinging(for: alarm)
        return true
    }

    // MARK: - Ringing / completion

    private func beginRinging(for stored: Alarm) {
        // De-dupe: the observer, the launch/activation pickup, and the
        // foreground poll can all notice the same ring. First one wins.
        if ringingAlarm?.id == stored.id { return }

        // What actually rings: the user's alarm with anything Pro swapped
        // for its free equivalent if they aren't Pro, and — for a "Surprise
        // me" alarm — today's exercise drawn now. A re-ring of the same
        // occurrence (app killed mid-challenge) keeps the exercise it drew.
        let alarm = prepared(stored, sameOccurrence: unsatisfiedAlarmID == stored.id)

        // A wake-up check for this alarm that went unanswered is what just
        // rang; it is over (finishing the challenge starts a fresh one).
        if wakeCheck?.alarmID == alarm.id { clearWakeCheck(cancelGuard: false) }

        // Free tier: every ring spends one free alarm. A re-ring of an
        // occurrence that was already engaged (app killed mid-challenge —
        // `unsatisfiedAlarmID` still points at it) was counted the first
        // time, and the pushups are still owed even if the trial has since
        // run out.
        let alreadyEngaged = unsatisfiedAlarmID == alarm.id
        if !alreadyEngaged, StoreManager.shared.isLocked {
            // The daemon should hold nothing while locked (see
            // `rescheduleAll`), but a stale registration or missed-fire
            // record must never ring a challenge the user hasn't paid for:
            // silence it and clear the bookkeeping instead.
            alarmKitStop(alarm.id)
            alarmKitCancelRearm(alarm.id)
            if let store { rescheduleAll(store.alarms) }
            return
        }

        completion = nil

        // If the system alert is also sounding for this alarm, silence it —
        // our unstoppable ringer owns the audio now. Then immediately arm the
        // guard: from this moment the ring lives in THIS process, so the
        // daemon must hold a backup in case the process is killed.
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
        let fileName = AlarmSound.resolve(alarm.sound).fileName
        let fadeIn = TimeInterval(alarm.gentleWakeSeconds)

        RingtonePlayer.shared.startRinging(fileName: fileName, calm: alarm.isBedtime, fadeIn: fadeIn)
        markUnsatisfied(alarm.id)
        // This occurrence is now ENGAGED (the unsatisfied flag owns it from
        // here), so its missed-fire record moves on to the next occurrence.
        refreshExpectedFire(for: alarm)
        ringingAlarm = alarm
        startRingWatchdog(fileName: fileName, calm: alarm.isBedtime, fadeIn: fadeIn)
        postEncouragement(for: alarm)
    }

    /// Keep the ring loud for the ENTIRE challenge, even while backgrounded
    /// mid-ring (audio interruptions, the camera starting, etc. can silence the
    /// player; `startRinging` is a no-op while it's genuinely still playing).
    /// Also pulses the vibration motor each tick while the challenge is up
    /// (wake-up alarms only — the bedtime alarm is deliberately gentle).
    private func startRingWatchdog(fileName: String, calm: Bool, fadeIn: TimeInterval = 0) {
        stopRingWatchdog()
        let timer = Timer(timeInterval: 2, repeats: true) { _ in
            Task { @MainActor in
                let engine = AlarmEngine.shared
                guard let ringing = engine.ringingAlarm, engine.completion == nil else { return }
                RingtonePlayer.shared.startRinging(fileName: fileName, calm: calm, fadeIn: fadeIn)
                if !calm { AudioServicesPlaySystemSound(kSystemSoundID_Vibrate) }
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
        #if DEBUG
        DebugHooks.mark("completeChallenge begin")
        defer { DebugHooks.mark("completeChallenge end") }
        #endif
        stopRingWatchdog()
        #if DEBUG
        DebugHooks.mark("T watchdog")
        #endif
        RingtonePlayer.shared.stopRinging()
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
        }
        #if DEBUG
        DebugHooks.mark("T reminders")
        #endif

        let completed = stats?.events.filter { $0.isCompleted && $0.alarmID != StatsStore.freeWorkoutID }.count ?? 0
        // The offer and the rating ask never share a celebration: two asks
        // in a row at the best moment in the app cannibalise each other.
        let offer = !alarm.isBedtime && StoreManager.shared.shouldOfferAfterAlarm(completedAlarms: completed)
        offerAfterCelebration = offer
        #if DEBUG
        DebugHooks.mark("T offer")
        #endif
        completion = CelebrationInfo(
            pushups: alarm.amount,
            streak: stats?.currentStreak ?? 0,
            totalPushups: stats?.totalPushups ?? 0,
            exercise: alarm.exercise,
            completedAt: Date(),
            isBedtime: alarm.isBedtime,
            report: latestReport(for: alarm.exercise),
            wakeCheckMinutes: checking ? alarm.wakeCheckMinutes : 0,
            askForRating: !alarm.isBedtime && !offer && RatingPrompt.shouldAsk(completedAlarms: completed))
        // ringingAlarm stays set so the cover remains and shows the celebration.
    }

    /// Whether the post-alarm offer follows the celebration now on screen.
    private var offerAfterCelebration = false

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
        let manager = StoreManager.shared
        let wantsSurprise = stored.surprise && !manager.isSurpriseLocked
        var alarm = manager.effective(stored)
        guard wantsSurprise else { return alarm }
        alarm.surprise = true
        let pool = manager.surprisePool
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
        let id = check.alarmID
        #if DEBUG
        DebugHooks.log("👀 wake-up check answered: re-ring cancelled")
        #endif
        clearWakeCheck(cancelGuard: true)
        if let alarm = store?.alarms.first(where: { $0.id == id }) {
            disableIfOneOff(alarm)
        }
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
        guard let check = wakeCheck, ringingAlarm == nil, let store,
              Date().timeIntervalSince(check.deadline) > 15 * 60 else { return }
        clearWakeCheck(cancelGuard: true)
        // A one-off was kept switched on only for the check; it is over now,
        // and must not come back tomorrow.
        if let alarm = store.alarms.first(where: { $0.id == check.alarmID }) {
            disableIfOneOff(alarm)
        }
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
        #if DEBUG
        DebugHooks.mark("finishCelebration begin")
        defer { DebugHooks.mark("finishCelebration end") }
        #endif
        // Decide BEFORE the cover drops: locked now + not Pro = that was
        // the free alarm, and the offer should follow immediately.
        postAlarmUpsellDue = offerAfterCelebration
        offerAfterCelebration = false
        ringingAlarm = nil
        // Full re-sync: fresh missed-fire records, one-off alarms re-registered
        // for their next occurrence if re-enabled — or, if this was the free
        // alarm, everything de-registered now that the tier is locked (see
        // `schedulable`).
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
        if wakeCheck?.alarmID == alarm.id { clearWakeCheck(cancelGuard: false) }
        defaults.removeObject(forKey: surpriseChoiceKey(alarm.id))
        offerAfterCelebration = false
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
        if current.isEnabled, let date = current.nextFireDate() {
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
