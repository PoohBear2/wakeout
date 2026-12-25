import Foundation

#if canImport(AlarmKit)
import AlarmKit
import AppIntents
import SwiftUI
import UIKit
import UserNotifications

/// iOS 26+ AlarmKit integration — the app's ONE AND ONLY alarm system.
///
/// The system daemon owns alarm delivery, so an alarm rings in EVERY app state
/// (open, backgrounded, force-quit / swiped away, phone locked, silent switch,
/// Do Not Disturb / Focus) without any special entitlement. The app's job is
/// only to keep the daemon's registrations matching the alarm list, and to
/// take over with the pushup challenge once its own code is running.
///
/// ## Design: exactly ONE registration per enabled alarm
///
///   • One-off alarm      → one `.fixed(nextOccurrence)` registration.
///   • Repeating alarm    → one `.relative(weekly)` registration. The system
///     handles every future occurrence itself; the app does NOT need to run
///     between fires.
///
/// ## Design: diff-based, idempotent sync
///
/// `sync(alarms:)` compares a persisted fingerprint of what each alarm SHOULD
/// look like in the daemon against what is actually registered, and then:
///
///   • **Untouched alarms are left alone.** A routine sync (app open, toggle
///     of a different alarm, launch) performs ZERO daemon writes for alarms
///     whose schedule didn't change. This is the core reliability property:
///     the previous design cancelled and re-registered everything on every
///     change, and every unnecessary write was a chance to lose an alarm.
///   • **A changed alarm is re-registered add-first.** The new registration
///     (fresh UUID — never reuse a scheduling id) is scheduled and VERIFIED
///     against the daemon's own list before the old one is cancelled, so
///     there is never a moment where an edited alarm has no registration.
///   • **Orphans are cleaned up.** Registrations the app no longer wants
///     (deleted/disabled alarms, leftovers from older builds) are cancelled —
///     but an ALERTING registration is never touched by sync; stopping a ring
///     is exclusively `AlarmEngine`'s decision.
///
/// Syncs are strictly serialized and generation-tagged: a superseded sync
/// aborts before writing, so two rapid edits can never interleave writes.
@available(iOS 26.0, *)
@MainActor
final class AlarmKitScheduler {
    static let shared = AlarmKitScheduler()
    private init() { loadState() }

    /// `UserDefaults.standard` key the "Do workout" App Intent writes so the
    /// engine knows which alarm to challenge once the app is frontmost.
    static let pendingChallengeKey = AppSettings.pendingChallengeKey

    private let manager = AlarmManager.shared
    private var observationTask: Task<Void, Never>?

    /// Read the daemon's alarm list OFF the main thread. A synchronous
    /// `manager.alarms` read on the MainActor can stall for many SECONDS on a
    /// cold daemon connection (first launch), freezing the entire UI — iOS
    /// even logs "System gesture gate timed out" and replays the user's
    /// queued taps afterwards. Every main-thread path reads through this.
    private nonisolated static func daemonAlarms() async -> [AlarmKit.Alarm]? {
        await Task.detached(priority: .userInitiated) {
            try? AlarmManager.shared.alarms
        }.value
    }

    /// Cancel daemon registrations OFF the main thread. Each `cancel` is a
    /// synchronous round trip to the alarm daemon; finishing a challenge
    /// cancels a whole re-ring chain (21 registrations), and doing that on
    /// the main thread froze the success screen for as long as it took.
    private nonisolated static func daemonCancel(_ ids: [UUID]) async {
        guard !ids.isEmpty else { return }
        await Task.detached(priority: .userInitiated) {
            for id in ids { try? AlarmManager.shared.cancel(id: id) }
        }.value
    }

    /// Empty metadata — everything is keyed off the alarm id.
    struct Metadata: AlarmMetadata {}

    // MARK: - Persisted registration state

    /// What we believe the daemon holds for one app alarm.
    private struct Registration: Codable, Equatable {
        var kitID: UUID          // the daemon-side scheduling id (always fresh)
        var fingerprint: String  // encodes the schedule we registered
        /// Bedtime alarm → calm alert copy / calm re-ring sound. Optional so
        /// state saved by builds before it existed still decodes (nil = wake).
        var calm: Bool?
        /// The alarm's sound id, so re-arms (background launches, no alarm
        /// store) ring the user's pick on the lock screen and in the
        /// notification volley. nil = Classic (state from older builds).
        var sound: String?
    }

    /// Is this app alarm the calm bedtime one? Answered from persisted
    /// state, because re-arms run in an intent's background launch without
    /// the alarm store.
    private func isCalm(_ appID: UUID) -> Bool {
        registrations[appID]?.calm ?? false
    }

    /// The sound the user chose for this app alarm (persisted; see above).
    private func soundID(_ appID: UUID) -> String? {
        registrations[appID]?.sound
    }


    /// App alarm id → its single daemon registration. Persisted so an alerting
    /// alarm can be resolved right after a cold launch, before the first sync.
    private var registrations: [UUID: Registration] = [:]
    private let stateKey = "alarmKitRegistrations.v2"

    /// App alarm id → its pending "re-arm" CHAIN of one-shot registrations:
    /// the head is the near guard (~15 s out, refreshed by the engine while a
    /// challenge is alive) and the tail is `chainSize` further one-shots every
    /// `chainSpacing`, so the system keeps firing full-screen alarms with
    /// ZERO app involvement — even if the user never touches an alert again.
    /// Persisted, because `RearmOnStopIntent` usually runs in a fresh
    /// BACKGROUND launch of the app, and the map must survive into the next
    /// real launch so the engine can resolve/cancel these registrations.
    private var rearms: [UUID: [UUID]] = [:]
    private let rearmsKey = "alarmKitRearms.v2"
    /// Pre-chain persisted format: ONE re-arm registration per alarm.
    private let legacyRearmsKey = "alarmKitRearms.v1"

    private func loadState() {
        if let data = UserDefaults.standard.data(forKey: stateKey),
           let decoded = try? JSONDecoder().decode([UUID: Registration].self, from: data) {
            registrations = decoded
        }
        if let data = UserDefaults.standard.data(forKey: rearmsKey),
           let decoded = try? JSONDecoder().decode([UUID: [UUID]].self, from: data) {
            rearms = decoded
        } else if let data = UserDefaults.standard.data(forKey: legacyRearmsKey),
                  let decoded = try? JSONDecoder().decode([UUID: UUID].self, from: data) {
            rearms = decoded.mapValues { [$0] }   // migrate: single re-arm → chain of one
        }
    }

    private func saveState() {
        if let data = try? JSONEncoder().encode(registrations) {
            UserDefaults.standard.set(data, forKey: stateKey)
        }
        if let data = try? JSONEncoder().encode(rearms) {
            UserDefaults.standard.set(data, forKey: rearmsKey)
            UserDefaults.standard.removeObject(forKey: legacyRearmsKey)
        }
    }

    /// Resolve a daemon scheduling id back to the app's alarm id.
    ///
    /// Reloads persisted state first: `RearmOnStopIntent` runs in a SEPARATE
    /// background launch of the app, so a re-arm it registered while this
    /// process was suspended only exists on disk. The maps are tiny, so the
    /// re-decode is negligible.
    private func appAlarmID(for kitID: UUID) -> UUID {
        loadState()
        if let match = registrations.first(where: { $0.value.kitID == kitID }) {
            return match.key
        }
        if let match = rearms.first(where: { $0.value.contains(kitID) }) {
            return match.key
        }
        // Fallback for registrations made by older builds, where the
        // scheduling id WAS the app alarm id.
        return kitID
    }

    // MARK: - Authorization

    var isAuthorized: Bool { manager.authorizationState == .authorized }

    /// The system hasn't asked yet — its own prompt is still available.
    var isUndetermined: Bool { manager.authorizationState == .notDetermined }

    /// Ask for permission if we haven't yet. Returns whether we're authorized.
    @discardableResult
    func requestAuthorizationIfNeeded() async -> Bool {
        switch manager.authorizationState {
        case .authorized:
            return true
        case .denied:
            return false
        case .notDetermined:
            do { return try await manager.requestAuthorization() == .authorized }
            catch { return false }
        @unknown default:
            return false
        }
    }

    // MARK: - Sync (diff-based, serialized, generation-tagged)

    private var syncTask: Task<Void, Never>?
    private var generation = 0

    /// Make the daemon's registrations match the app's enabled alarms.
    /// Idempotent: calling it with an unchanged alarm list performs no daemon
    /// writes at all. Serialized: syncs run one at a time, and a sync that has
    /// been superseded by a newer one aborts without touching the daemon.
    ///
    /// `outstanding`: alarms whose latest ring is not over (challenge owed,
    /// or a wake-up check pending). A ONE-OFF among them has no next ring of
    /// its own, only its "ring again" chain — its time of day comes round
    /// again tomorrow, and it used to be registered for that.
    func sync(alarms: [Alarm], outstanding: Set<UUID> = []) {
        guard isAuthorized else {
            // Loud on purpose: without authorization the app has NO alarm
            // system and nothing will ring.
            return
        }
        generation += 1
        let gen = generation
        let enabled = alarms.filter(\.isEnabled)
        let previous = syncTask

        syncTask = Task { @MainActor in
            await previous?.value
            guard gen == self.generation else { return }   // superseded — skip
            await self.performSync(enabled, outstanding: outstanding, generation: gen)
        }
    }

    private func performSync(_ enabled: [Alarm], outstanding: Set<UUID>, generation gen: Int) async {
        // Pick up state written by an intent's background launch while this
        // process was suspended (see `appAlarmID`); without this, the sync
        // below could treat a fresh re-arm as an orphan or overwrite it.
        loadState()

        // Desired daemon state: one (schedule, fingerprint) per enabled alarm.
        var desired: [UUID: (schedule: AlarmKit.Alarm.Schedule, fingerprint: String, alarm: Alarm)] = [:]
        let waiting = Set(enabled.filter { $0.repeatDays.isEmpty && outstanding.contains($0.id) }.map(\.id))
        for alarm in enabled where !waiting.contains(alarm.id) {
            if let plan = desiredRegistration(for: alarm) {
                desired[alarm.id] = (plan.schedule, plan.fingerprint, alarm)
            }
        }

        // What the daemon actually holds right now (read off-main; a cold
        // daemon connection can stall for seconds).
        guard let daemonAlarms = await Self.daemonAlarms() else {
            return
        }
        let daemonIDs = Set(daemonAlarms.map(\.id))
        let alertingIDs = Set(daemonAlarms.filter { $0.state == .alerting }.map(\.id))

        // Prune chain members no longer in the daemon (fired, or an earlier
        // cancel got them). An alerting member stays mapped so the engine can
        // resolve it to its app alarm.
        for (appID, chain) in rearms {
            let live = chain.filter { daemonIDs.contains($0) }
            if live.isEmpty { rearms.removeValue(forKey: appID) }
            else if live.count != chain.count { rearms[appID] = live }
        }

        // Pass 1 — ensure every enabled alarm has a live, correct registration.
        for (appID, plan) in desired {
            guard gen == self.generation else { return }   // superseded mid-flight

            let current = registrations[appID]
            let currentIsLive = current.map { daemonIDs.contains($0.kitID) } ?? false
            let currentIsAlerting = current.map { alertingIDs.contains($0.kitID) } ?? false

            // Never touch an alarm that is ringing RIGHT NOW — the engine owns
            // stopping it, and the post-ring reschedule will fix it up.
            if currentIsAlerting { continue }

            // Registration exists in the daemon with the exact schedule we
            // want → leave it completely alone.
            if currentIsLive, current?.fingerprint == plan.fingerprint { continue }

            // Something is off (edited schedule, registration lost, one-off
            // date rolled over) → register the NEW one first, verify it
            // landed, and only then cancel the old one.
            let reason: String
            if current == nil { reason = "new alarm" }
            else if !currentIsLive { reason = "registration MISSING from daemon" }
            else { reason = "schedule changed" }
            if let newKitID = await scheduleVerified(plan.alarm, schedule: plan.schedule) {
                AlarmEngine.trace("registered \(appID) (\(reason)) → \(newKitID.uuidString.prefix(8)) \(plan.fingerprint)")
                let old = current?.kitID
                registrations[appID] = Registration(kitID: newKitID, fingerprint: plan.fingerprint,
                                                    calm: plan.alarm.isBedtime, sound: plan.alarm.sound)
                saveState()
                if let old, old != newKitID, daemonIDs.contains(old) {
                    await Self.daemonCancel([old])
                }
            }
            // On total failure the old registration (if any) is deliberately
            // left in place — a stale ring beats no ring.
        }

        guard gen == self.generation else { return }

        // Pass 2 — cancel daemon registrations we no longer want: deleted or
        // disabled alarms, superseded ids, and leftovers from older builds.
        // A pending re-arm for a still-enabled alarm is WANTED — the whole
        // point is that it fires with no app involvement — so it is spared
        // here; the engine cancels re-arms explicitly once a challenge is
        // engaged or resolved.
        // (A one-off being answered keeps its own registration only until
        // its chain is standing by, so there is always something to ring.)
        let unguarded = waiting.filter { (rearms[$0] ?? []).isEmpty }
        let wantedKitIDs = Set((Array(desired.keys) + unguarded).compactMap { registrations[$0]?.kitID })
        let wantedRearmIDs = Set((Array(desired.keys) + waiting).flatMap { rearms[$0] ?? [] })
        let unwanted = daemonAlarms.filter {
            !wantedKitIDs.contains($0.id) && !wantedRearmIDs.contains($0.id)
                && $0.state != .alerting   // a live ring is the engine's job
        }.map(\.id)
        if !unwanted.isEmpty { AlarmEngine.trace("sync cancels \(unwanted.count) unwanted registrations") }
        await Self.daemonCancel(unwanted)
        guard gen == self.generation else { return }

        // Drop mapping entries for alarms that are gone or disabled.
        for appID in registrations.keys where desired[appID] == nil && !waiting.contains(appID) {
            registrations.removeValue(forKey: appID)
        }
        for appID in rearms.keys where desired[appID] == nil && !waiting.contains(appID) {
            rearms.removeValue(forKey: appID)
            cancelVolley(appID: appID)   // …and the banners that go with the chain
        }
        saveState()
    }

    /// READ-ONLY health check: does the daemon hold the expected registration
    /// for every enabled alarm? Used on app activation; a `false` answer makes
    /// the engine run a real sync (which is itself minimal-touch).
    func verify(alarms: [Alarm], outstanding: Set<UUID> = []) async -> Bool {
        guard isAuthorized else { return false }
        guard let daemonIDs = (await Self.daemonAlarms()).map({ Set($0.map(\.id)) }) else { return false }
        return alarms.filter(\.isEnabled).allSatisfy { alarm in
            if alarm.repeatDays.isEmpty, outstanding.contains(alarm.id) { return true }   // see `sync`
            guard let plan = desiredRegistration(for: alarm) else { return true }
            guard let reg = registrations[alarm.id], daemonIDs.contains(reg.kitID) else { return false }
            return reg.fingerprint == plan.fingerprint
        }
    }

    // MARK: - Stopping / cancelling

    /// Stop a ringing alarm, addressed by the APP's alarm id. Only alarms that
    /// are currently ALERTING are touched — a scheduled future occurrence can
    /// never be cancelled by this call. Safe to call any time.
    ///
    /// Note for repeating alarms: `stop` ends this occurrence only; the weekly
    /// relative registration stays scheduled for the next occurrence.
    func stop(alarmID appID: UUID) {
        Task { @MainActor in
            guard let daemonAlarms = await Self.daemonAlarms() else { return }
            let ids = daemonAlarms
                .filter { $0.state == .alerting && self.appAlarmID(for: $0.id) == appID }
                .map(\.id)
            guard !ids.isEmpty else { return }
            // Off the main thread, like every other daemon write.
            await Task.detached(priority: .userInitiated) {
                for id in ids { try? AlarmManager.shared.stop(id: id) }
            }.value
        }
    }

    // MARK: - Observing

    /// Observe alarm state and call `onAlerting(appAlarmID)` the instant one
    /// starts ringing, so the engine can present the challenge + loud in-app
    /// audio. Self-healing: if the update stream ever ends, it is re-opened.
    func startObserving(onAlerting: @escaping (UUID) -> Void) {
        observationTask?.cancel()
        AlarmEngine.trace("observing AlarmKit updates")
        observationTask = Task { @MainActor in
            while !Task.isCancelled {
                for await alarms in self.manager.alarmUpdates {
                    AlarmEngine.trace("update: \(alarms.map { "\($0.id.uuidString.prefix(8)) \($0.state)" })")
                    for alarm in alarms where alarm.state == .alerting {
                        onAlerting(self.appAlarmID(for: alarm.id))
                    }
                }
                AlarmEngine.trace("AlarmKit update stream ended — reopening")
                // The stream ended (it normally never should). Back off a beat
                // and re-open it so foreground alerting never goes unwatched.
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    /// The APP alarm id of any alarm ringing right now.
    func currentlyAlertingID() async -> UUID? {
        guard let kitID = (await Self.daemonAlarms())?.first(where: { $0.state == .alerting })?.id
        else { return nil }
        return appAlarmID(for: kitID)
    }

    // MARK: - Desired schedule per alarm

    /// The single registration an enabled alarm should have, plus a stable
    /// fingerprint used to detect when it needs re-registering.
    ///
    ///   • Repeating: a weekly relative schedule. Fingerprint is time+days, so
    ///     it stays valid forever until the user edits the alarm.
    ///   • One-off: a fixed date at the next occurrence. Fingerprint embeds
    ///     that exact date; once the date has passed (fired, or missed), the
    ///     recomputed fingerprint differs and the next sync re-registers the
    ///     following occurrence.
    /// The fingerprint embeds the iOS version the registration was made on:
    /// there are known AlarmKit regressions where registrations made on an
    /// older iOS go silent after an OS update (e.g. FB21273655 — alarms set
    /// on 26.1 never fire after updating to 26.2). Baking the version in
    /// means the first sync after ANY OS update re-registers every alarm
    /// fresh (add-first + verified, as always), so that whole class of bug
    /// cannot silently eat an alarm.
    private static let osTag: String = {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "os\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }()

    /// The sound part of a fingerprint. Imported songs carry a marker so
    /// registrations made before their lock-screen copy existed are
    /// re-registered once (bundled sounds are untouched). ls2: the copy is
    /// now loudness-normalised (and a copy that would be silent is refused
    /// in favour of the Classic tone), so alarms registered against the old
    /// quiet copy pick up the new one. short: a bundled song over the 30 s
    /// iOS allows, registered with its short copy.
    private static func soundTag(_ sound: String) -> String {
        if sound.hasPrefix(AlarmSound.customPrefix) { return sound + ":ls2" }
        return NotificationSoundExporter.needsCopy(AlarmSound.resolve(sound)) ? sound + ":short" : sound
    }

    private func desiredRegistration(for alarm: Alarm) -> (schedule: AlarmKit.Alarm.Schedule, fingerprint: String)? {
        if alarm.repeatDays.isEmpty {
            guard let fire = alarm.nextFireDate() else { return nil }
            let schedule = AlarmKit.Alarm.Schedule.fixed(fire)
            // ":c9" = config generation 9 (seasonal TINT on the lock-screen
            // alert, so it re-registers when the season rolls over; c8 =
            // per-alarm SOUND; c7 = alarm KIND, so the bedtime
            // alarm gets its calm alert copy; c6 = language tag; c5 = OS tag;
            // c4 = "Do workout" stop control that opens the challenge; c3 =
            // honest white Stop; c2 = no-snooze + re-arm). Bumping it makes the
            // next sync re-register every alarm scheduled with an older config.
            let fingerprint = "once:\(Int(fire.timeIntervalSince1970)):c9:\(alarm.kind.rawValue):\(Self.soundTag(alarm.sound)):\(Season.current.rawValue):\(AppLanguage.current.rawValue):\(Self.osTag)"
            return (schedule, fingerprint)
        } else {
            let time = AlarmKit.Alarm.Schedule.Relative.Time(hour: alarm.hour, minute: alarm.minute)
            let weekdays = alarm.repeatDays.sorted().map(Self.localeWeekday(_:))
            let schedule = AlarmKit.Alarm.Schedule.relative(
                AlarmKit.Alarm.Schedule.Relative(time: time, repeats: .weekly(weekdays))
            )
            let days = alarm.repeatDays.sorted().map { String($0.rawValue) }.joined(separator: ",")
            let fingerprint = "weekly:\(alarm.hour):\(alarm.minute):\(days):c9:\(alarm.kind.rawValue):\(Self.soundTag(alarm.sound)):\(Season.current.rawValue):\(AppLanguage.current.rawValue):\(Self.osTag)"
            return (schedule, fingerprint)
        }
    }

    // MARK: - Scheduling one registration (verified)

    /// Schedule ONE registration with a FRESH scheduling id, awaited, then
    /// VERIFIED against the daemon's own list. A registration that silently
    /// didn't land is cleaned up and retried — a transient daemon error can't
    /// eat an alarm. Returns the scheduling id on success, nil on exhaustion.
    private func scheduleVerified(
        _ alarm: Alarm,
        schedule alarmSchedule: AlarmKit.Alarm.Schedule,
        attempts: Int = 3
    ) async -> UUID? {
        await scheduleVerified(
            appID: alarm.id,
            label: "\(alarm.id) (\(alarm.hour):\(String(format: "%02d", alarm.minute)))",
            schedule: alarmSchedule,
            calm: alarm.isBedtime,
            sound: alarm.sound,
            attempts: attempts)
    }

    /// Core of `scheduleVerified`, keyed only on the app alarm id so re-arms
    /// (which run in an intent's background launch, without loading the alarm
    /// store) can use the same land-verified retry loop.
    private func scheduleVerified(
        appID: UUID,
        label: String,
        schedule alarmSchedule: AlarmKit.Alarm.Schedule,
        calm: Bool? = nil,
        sound: String? = nil,
        attempts: Int = 3
    ) async -> UUID? {
        let configuration = configuration(stopID: appID, schedule: alarmSchedule,
                                          calm: calm ?? isCalm(appID),
                                          sound: sound ?? soundID(appID))

        for attempt in 1...attempts {
            let kitID = UUID()   // fresh id every attempt — never collides
            do {
                _ = try await manager.schedule(id: kitID, configuration: configuration)

                // Read back from the daemon: did the registration actually land?
                //
                // CRITICAL: only distrust the schedule() call when the daemon
                // list was READ SUCCESSFULLY and definitively lacks the id. If
                // the read itself fails (or lags), TRUST the successful
                // schedule() — cancelling a possibly-live registration on the
                // strength of a failed read is the one way this code can eat
                // an alarm.
                guard let daemonList = await Self.daemonAlarms() else {
                    return kitID
                }
                if daemonList.contains(where: { $0.id == kitID }) {
                    return kitID
                }
                // Definitively absent after a "successful" call. On the FINAL
                // attempt, keep the unverified registration anyway — the read
                // may be stale, and a possibly-live registration beats none.
                if attempt == attempts {
                    return kitID
                }
                await Self.daemonCancel([kitID])
            } catch {
            }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        return nil
    }

    // MARK: - Configuration builder

    private func configuration(
        stopID appID: UUID,
        schedule alarmSchedule: AlarmKit.Alarm.Schedule,
        calm: Bool = false,
        sound: String? = nil
    ) -> AlarmManager.AlarmConfiguration<Metadata> {
        // The alert has exactly ONE button:
        //   • The system-REQUIRED stop control (Apple platform rule:
        //     `AlarmPresentation.Alert` won't build without a stopButton) —
        //     relabeled "Do workout": its `stopIntent` opens the app STRAIGHT
        //     into the pushup challenge, so on the lock screen the slide
        //     gesture is effectively "slide to do your workout", not an exit.
        //     (The "slide to …" chrome itself is system-drawn; the label text
        //     is ours, but any fixed system wording on a given surface is not
        //     changeable.) A daemon re-arm is scheduled as a safety net in
        //     case the foreground hop is abandoned at the unlock prompt.
        //   • There is deliberately NO secondary (snooze) button.
        // Bedtime: same one-button alert, calmer words and a night tint.
        let alert = AlarmPresentation.Alert(
            title: LocalizedStringResource(stringLiteral: calm ? L("Time to wind down 🌙") : L("Time to move 💪")),
            stopButton: AlarmButton(
                text: LocalizedStringResource(stringLiteral: L("Do workout")),
                textColor: .white,
                systemImageName: calm ? "moon.stars.fill" : "figure.strengthtraining.traditional"
            )
        )

        let attributes = AlarmAttributes<Metadata>(
            presentation: AlarmPresentation(alert: alert),
            metadata: Metadata(),
            // The system draws the lock-screen alert itself (no custom
            // background is possible); the one thing we control is its tint,
            // so it wears the season's accent like the rest of the app.
            tintColor: calm ? Color(red: 0.30, green: 0.24, blue: 0.66)
                            : Season.current.accent
        )

        // `stopIntent` is the teeth: when the user taps Stop, the system stops
        // that occurrence AND runs `RearmOnStopIntent` in a background launch
        // of the app — which immediately schedules a fresh one-shot
        // registration `rearmDelay` seconds out, carrying the same stop
        // intent. Stopping the re-arm re-arms again; the loop only ends when
        // the app comes to the front and the challenge takes over.
        // NOTE on ordering: this SDK's AlarmConfiguration initializer wants
        // `stopIntent` and `secondaryIntent` BEFORE `sound`.
        // NOTE on sound: AlarmKit custom sounds must be an mp3/caf in the app
        // bundle (it does not accept .aiff; .wav is unreliable) or in
        // Library/Sounds. Every library sound ships as an IMA4 .caf, so the
        // lock-screen alert plays the user's pick and loops it like any
        // system alarm. An imported song, or one too long for iOS, plays from
        // a CAF copy in Library/Sounds (the notification volley uses the same).
        let chosen = AlarmSound.resolve(sound)
        let soundFile = NotificationSoundExporter.notificationSoundName(for: chosen)
        return AlarmManager.AlarmConfiguration(
            countdownDuration: nil,
            schedule: alarmSchedule,
            attributes: attributes,
            stopIntent: RearmOnStopIntent(alarmID: appID.uuidString),
            secondaryIntent: nil,
            sound: soundFile.map { .named($0) } ?? .default
        )
    }

    // MARK: - Re-arm on Stop ("X buys one minute")

    /// How long after a Stop (X) tap the alarm rings again. Kept short:
    /// stopping the system alert defers the pushups by seconds, not minutes.
    private let rearmDelay: TimeInterval = 15

    /// Called by `RearmOnStopIntent` right after the user stopped the alert.
    /// Schedules a fresh re-arm CHAIN starting `rearmDelay` out. Runs in
    /// whatever process the intent got (usually a background launch), so it
    /// relies only on persisted state — never on the alarm store being loaded.
    func rearmAfterStop(alarmID appID: UUID) async {
        AlarmEngine.trace("rearmAfterStop \(appID)")
        loadState()   // the intent may resume a suspended process with stale maps
        // Only re-arm alarms this app still tracks — a stale intent from a
        // deleted alarm must not resurrect it. (`registrations` keeps its
        // entry for an enabled alarm even after a one-off fires; `rearms`
        // covers stopping a re-arm whose original entry has since rolled.)
        guard registrations[appID] != nil || rearms[appID] != nil else {
            return
        }
        // …and never one whose ring is already finished. A leftover alert
        // for an alarm the user has just beaten (or skipped) must not be
        // able to start a fresh ten-minute chain when it is slid away: off
        // stays off. Decided from persisted state only — see the engine.
        guard !AlarmEngine.ringIsFinished(appID) else {
            cancelRearm(for: appID)
            return
        }
        await rearm(appID: appID, after: rearmDelay, label: "re-arm")
    }

    /// GUARD registration: the engine calls this the moment it takes over a
    /// ring (it stops the system alert and plays its own tone — which dies
    /// with the process), and again every few seconds while the challenge is
    /// up. The daemon therefore ALWAYS holds a live registration ~`after`
    /// seconds out while pushups are owed: swiping the app away mid-challenge
    /// just means the system rings again within seconds. Finishing the
    /// pushups (or the grace exit) cancels it via `cancelRearm(for:)`.
    func armGuard(for appID: UUID, after seconds: TimeInterval = 15) async {
        await rearm(appID: appID, after: seconds, label: "guard")
    }

    // MARK: - Re-ring chain

    /// Behind the near guard, `chainSize` further one-shot registrations
    /// spaced `chainSpacing` apart. 20 × 30 s ≈ 10 minutes of full-screen
    /// SYSTEM ALARMS that fire with zero app involvement — total inaction
    /// (alert never touched, app force-quit) still rings every 30 s until the
    /// chain runs out. The chain is the LOCKED-screen channel: a locked or
    /// screen-off phone gets the full loud alert. On an UNLOCKED, screen-on
    /// phone an AlarmKit fire is one short vibration with no sound (AlarmKit
    /// limitation, developer forums thread 808260) — the notification volley
    /// below is the audible channel for that state. Neither channel can be
    /// conditioned on lock state, so both always fire; the volley is offset
    /// to land BETWEEN chain members so a locked phone hears one coherent
    /// alarm rather than a pile-up.
    private static let chainSize = 20
    private static let chainSpacing: TimeInterval = 30

    /// How often the tail is re-based. The engine refreshes the guard every
    /// ~5 s while a challenge is alive; rewriting all 20 tail members each
    /// time would hammer the daemon, so the tail is only rewritten once this
    /// stale. Kept well under the tail's head start (guard delay +
    /// `chainSpacing`), so a live, refreshing app never lets a member fire.
    private static let tailRefreshInterval: TimeInterval = 20

    /// When each alarm's tail was last (re)scheduled. In-memory only: a fresh
    /// process (intent background launch, next real launch) re-bases the tail
    /// on its first re-arm, which is exactly right.
    private var lastTailRefresh: [UUID: Date] = [:]

    /// How often the notification BURST is re-based. It is a dead-man's
    /// switch, so it must be re-written before its first banner lands — but
    /// re-writing all 24 requests on EVERY ~5 s guard refresh was the single
    /// biggest source of daemon traffic during a challenge. With the first
    /// banner at guard + 14 s (≈ 29 s out) and a re-base every ~12 s (10 s
    /// interval on a 6 s tick grid), a main-thread stall of up to ~17 s
    /// still can't let a banner fire while the app is alive — at half the
    /// writes.
    private static let burstRefreshInterval: TimeInterval = 10
    private var lastBurstRefresh: [UUID: Date] = [:]

    /// Shared core of `rearmAfterStop` / `armGuard`: replace this alarm's
    /// pending re-arm chain with a fresh one — a land-VERIFIED near guard
    /// `seconds` out (the critical member), plus a tail of `chainSize`
    /// one-shots every `chainSpacing` behind it (redundancy in depth: a lost
    /// tail member widens one gap, it never silences the alarm).
    ///
    /// ORDER IS LIFE-CRITICAL: NEW registrations are scheduled FIRST, and old
    /// ones are cancelled only after the new guard has verifiably landed in
    /// the daemon. The reverse order (cancel, then schedule) had a fatal
    /// race: killing the app between the two steps left the daemon holding
    /// NOTHING to fire — and cancelling a guard at the exact moment it had
    /// started ALERTING silenced it outright (one quiet vibration, then
    /// nothing). With schedule-first, a process death at any instant leaves
    /// at least one live registration; the worst case is extra rings, never
    /// zero.
    private func rearm(appID: UUID, after seconds: TimeInterval, label: String) async {
        guard isAuthorized else { return }
        // Re-arms run ONE AT A TIME, and each belongs to the epoch it was
        // requested in. `cancelRearm` (challenge finished) starts a new
        // epoch, which voids every re-arm requested before it — including
        // one that is half-way through its awaits. Without this, a guard
        // refresh that was in flight when the workout ended carried on
        // AFTER the cancel and registered a fresh 10-minute chain nobody
        // owned: the finished alarm rang again 15 seconds later, and then
        // every 30 seconds.
        let epoch = rearmEpoch[appID, default: 0]
        let previous = rearmQueue
        let task = Task { @MainActor in
            await previous?.value
            await self.performRearm(appID: appID, after: seconds, label: label, epoch: epoch)
        }
        rearmQueue = task
        await task.value
    }

    /// Bumped by `cancelRearm`; see `rearm`.
    private var rearmEpoch: [UUID: Int] = [:]
    private var rearmQueue: Task<Void, Never>?

    private func performRearm(appID: UUID, after seconds: TimeInterval, label: String, epoch: Int) async {
        AlarmEngine.trace("\(label) for \(appID) in \(Int(seconds)) s")
        // Still wanted? Checked after EVERY await below.
        func live() -> Bool { rearmEpoch[appID, default: 0] == epoch }
        // Cancelled mid-flight: take back whatever this call registered.
        func abandon(_ ids: [UUID]) async {
            cancelVolley(appID: appID)
            await Self.daemonCancel(ids)
        }
        guard live() else { return }

        // Snapshot the existing chain — do NOT cancel anything yet.
        let old = rearms[appID] ?? []

        // 1. The near guard (chain head), land-verified `seconds` out.
        let fire = Date().addingTimeInterval(seconds)
        guard let guardID = await scheduleVerified(
            appID: appID,
            label: "\(label) \(appID)",
            schedule: .fixed(fire)
        ) else {
            // The new guard never landed — keep the old chain untouched.
            return
        }
        guard live() else { await abandon([guardID]); return }

        // Track the new guard immediately, carrying the WHOLE old chain
        // forward (the old guard included), so a process death during the
        // tail work below loses nothing — and so an old member that fires
        // before step 3 retires it still resolves to this alarm. (It used
        // to drop the old guard from the map here, a good ten seconds
        // before cancelling it from the daemon; when the daemon was slow
        // the old guard fired in that window and the engine could not tell
        // whose alarm it was.)
        var tail = Array(old.dropFirst())
        rearms[appID] = [guardID] + old
        saveState()

        // Audible half for an UNLOCKED phone: refreshed while this process
        // is alive so the burst only ever fires once it is dead.
        if Date().timeIntervalSince(lastBurstRefresh[appID] ?? .distantPast) > Self.burstRefreshInterval {
            await scheduleVolleyBurst(appID: appID, firstAt: seconds, isLive: live)
            guard live() else { await abandon([guardID]); return }
            lastBurstRefresh[appID] = Date()
        }

        // 2. The tail — re-based only when stale (or absent), so the ~5 s
        //    guard refresh stays a single daemon write.
        let stale = Date().timeIntervalSince(lastTailRefresh[appID] ?? .distantPast) > Self.tailRefreshInterval
        if tail.isEmpty || stale {
            // Each new member is written down the moment it exists (behind
            // the old tail, which stays until step 3): if the app is killed
            // half-way through, nothing is left in the daemon that the next
            // `cancelRearm` doesn't know about.
            tail = await scheduleChainTail(appID: appID, guardDelay: seconds, label: label, isLive: live) { made in
                self.rearms[appID] = [guardID] + old + made
                self.saveState()
            }
            guard live() else { await abandon([guardID] + tail); return }
            lastTailRefresh[appID] = Date()
            rearms[appID] = [guardID] + old + tail.filter { !old.contains($0) }
            saveState()
            scheduleVolleyTail(appID: appID, guardDelay: seconds)
        }

        // 3. Only now retire replaced registrations — and leave any that are
        //    currently ALERTING alone (cancelling an alerting alarm silences
        //    it; a live ring belongs to the engine's takeover / the stop
        //    intent, never to this cleanup).
        let keep = Set([guardID] + tail)
        let toRetire = old.filter { !keep.contains($0) }
        var stillRinging: [UUID] = []
        if !toRetire.isEmpty {
            let alerting = Set(((await Self.daemonAlarms()) ?? [])
                .filter { $0.state == .alerting }.map(\.id))
            stillRinging = toRetire.filter { alerting.contains($0) }
            await Self.daemonCancel(toRetire.filter { !alerting.contains($0) })
        }
        guard live() else { return }
        // The map now holds exactly the live chain — plus any retired
        // member still ringing, which stays resolvable until the daemon
        // drops it (the next sync prunes it).
        rearms[appID] = [guardID] + tail + stillRinging
        saveState()
    }

    /// Schedule the chain tail: `chainSize` fresh one-shots at `guardDelay +
    /// chainSpacing`, `+ 2×chainSpacing`, … Each carries the same stop intent
    /// as the guard, so sliding "Do workout" on ANY member opens the
    /// challenge (and re-bases the whole chain via `rearmAfterStop`). Plain,
    /// non-retried schedule calls — the guard is the verified critical
    /// member — with one read-back to log how many landed.
    private func scheduleChainTail(appID: UUID, guardDelay: TimeInterval, label: String,
                                   isLive: () -> Bool,
                                   recorded: ([UUID]) -> Void = { _ in }) async -> [UUID] {
        let base = Date().addingTimeInterval(guardDelay)
        var ids: [UUID] = []
        for i in 1...Self.chainSize {
            guard isLive() else { break }   // cancelled: the caller cleans up `ids`
            let kitID = UUID()
            let config = configuration(
                stopID: appID,
                schedule: .fixed(base.addingTimeInterval(Double(i) * Self.chainSpacing)),
                calm: isCalm(appID),
                sound: soundID(appID))
            do {
                _ = try await manager.schedule(id: kitID, configuration: config)
                ids.append(kitID)
                // Cancelled while that call was in flight: the caller takes
                // `ids` back, and the map must not be written again.
                if isLive() { recorded(ids) }
            } catch {
            }
        }
        return ids
    }

    // MARK: - Notification volley (unlocked-screen sound)

    /// Time-sensitive local notifications DO play their sound on an unlocked
    /// phone — the one state where AlarmKit is vibration-only — so the chain
    /// is paired with a notification VOLLEY:
    ///
    ///   • BURST — `burstCount` one-shots every `burstSpacing` (11 s: a
    ///     banner naturally shows for ~5–6 s before sliding away on its own,
    ///     so each banner fully expires, with a beat of quiet, before the
    ///     next lands — a steady relay, never an overlapping pile).
    ///     Re-scheduled every `burstRefreshInterval` while the process is
    ///     alive (same identifiers replace in place), so it only ever fires
    ///     once the process is DEAD — a dead-man's switch.
    ///     Swiping a banner away is undetectable to the app, so the relay
    ///     simply continues on schedule: dismissal buys seconds, not
    ///     silence.
    ///   • TAIL — `tailCount` one-shots at `tailSpacing` (25 s) after the
    ///     burst, phase-offset so the 25 s grid never lands on the exact
    ///     same instant as a 30 s chain member. Re-based with the chain
    ///     tail.
    ///
    /// Budget: 24 + 36 = 60 pending, inside iOS's 64-per-app cap alongside
    /// the two reminder notifications. (If two alarms are owed at once the
    /// system keeps the 64 soonest — the right ones.) Completing the pushups
    /// cancels the whole volley via `cancelRearm`.
    private static let burstCount = 24
    private static let burstSpacing: TimeInterval = 11
    private static let tailCount = 36
    private static let tailSpacing: TimeInterval = 25

    private func volleyIDs(for appID: UUID) -> [String] {
        (0..<Self.burstCount).map { "rering-\(appID.uuidString)-b\($0)" }
            + (0..<Self.tailCount).map { "rering-\(appID.uuidString)-t\($0)" }
    }

    private func volleyContent(appID: UUID) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        let calm = isCalm(appID)
        if calm {
            content.title = L("Bedtime wind-down still on 🌙")
            content.body = L("A few easy reps and you're done for the day.")
        } else {
            content.title = L("Alarm still on 💪")
            content.body = L("Your exercise isn't done. Get back in there.")
        }
        // The user's sound, as a ≤ 30 s CAF in Library/Sounds (exported on
        // first use — see NotificationSoundExporter). Loud on an unlocked
        // phone, which is the whole point — soft for bedtime. Falls back to
        // the bundled Classic/Dusk tone if the export isn't possible.
        let chosen = calm ? AlarmSound.bedtime : AlarmSound.resolve(soundID(appID))
        let soundFile = NotificationSoundExporter.notificationSoundName(for: chosen)
            ?? (calm ? AlarmSound.bedtime.fileName : AlarmSound.default.fileName)
        content.sound = UNNotificationSound(named: UNNotificationSoundName(soundFile))
        content.interruptionLevel = .timeSensitive
        return content
    }

    /// Burst half — re-based every `burstRefreshInterval`. Offsets +14, +25,
    /// +36 … (11 s steps from +14: residues 14, 25, 6, 17, 28, 9, 20, 1, 12,
    /// 23, 4, 15, 26, 7, 18, 29, 10, 21, 2, 13, 24, 5, 16, 27 mod 30) never
    /// land on the 30 s chain grid within the 24 scheduled, so no
    /// same-instant collision with a chain alarm. The +14 (one burst
    /// spacing later than the guard + 3 s it used to be) is what buys the
    /// re-base its stall tolerance.
    private func scheduleVolleyBurst(appID: UUID, firstAt seconds: TimeInterval,
                                     isLive: () -> Bool) async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized else {
            return
        }
        let content = volleyContent(appID: appID)
        for i in 0..<Self.burstCount {
            guard isLive() else { return }   // cancelled: the caller clears the volley
            let t = max(seconds + 3 + Self.burstSpacing + Double(i) * Self.burstSpacing, 1)
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: t, repeats: false)
            // Async context: `add` resolves to the async throwing overload;
            // a failed post is best-effort and fine to ignore.
            try? await center.add(UNNotificationRequest(
                identifier: "rering-\(appID.uuidString)-b\(i)", content: content, trigger: trigger))
        }
    }

    /// Tail half — 25 s spacing after the burst ends at +267. The first is
    /// at +274: 274 mod 30 = 4, not a multiple of 5, and the 25 s steps only
    /// ever add multiples of 5 (mod 30), so no tail banner ever fires at the
    /// same instant as a 30 s-grid chain alarm. Stretches coverage to ~19
    /// minutes. Re-based with the chain tail.
    private func scheduleVolleyTail(appID: UUID, guardDelay seconds: TimeInterval) {
        let center = UNUserNotificationCenter.current()
        let content = volleyContent(appID: appID)
        let first = seconds + 274   // residue 4 (mod 30), never on the chain grid
        for i in 0..<Self.tailCount {
            let t = max(first + Double(i) * Self.tailSpacing, 1)
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: t, repeats: false)
            center.add(UNNotificationRequest(
                identifier: "rering-\(appID.uuidString)-t\(i)", content: content, trigger: trigger))
        }
    }

    private func cancelVolley(appID: UUID) {
        let ids = volleyIDs(for: appID)
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ids)
        center.removeDeliveredNotifications(withIdentifiers: ids)
    }

    /// Cancel THIS alarm's pending re-arm/guard chain, if any. The
    /// engine calls this the moment the alarm's challenge is engaged or
    /// resolved: once the app's own unstoppable ringer (or a completed set of
    /// pushups) owns the situation, a scheduled re-ring would only fire
    /// spuriously later.
    ///
    /// Strictly scoped to the given alarm — another alarm's pending re-arm
    /// (its pushups are still owed) is never touched by resolving this one.
    func cancelRearm(for appID: UUID) {
        AlarmEngine.trace("cancelRearm \(appID) chain=\(rearms[appID]?.count ?? 0)")
        rearmEpoch[appID, default: 0] += 1   // void any re-arm still in flight
        loadState()   // pick up re-arms registered by an intent's background launch
        lastTailRefresh.removeValue(forKey: appID)
        lastBurstRefresh.removeValue(forKey: appID)
        cancelVolley(appID: appID)
        guard let chain = rearms.removeValue(forKey: appID), !chain.isEmpty else { return }
        saveState()
        Task { await Self.daemonCancel(chain) }
    }

    #if DEBUG
    /// Every registration the daemon holds: "<app alarm id> alarm|again <state>".
    func debugRegistrations() async -> [String] {
        (await Self.daemonAlarms() ?? []).map { alarm in
            let app = appAlarmID(for: alarm.id)
            let main = registrations[app]?.kitID == alarm.id
            return "\(app.uuidString) \(main ? "alarm" : "again") \(alarm.state)"
        }
    }

    /// What the daemon holds right now, plus the pending local
    /// notifications: one line for the trace log.
    func debugSnapshot() async -> String {
        let alarms = await Self.daemonAlarms() ?? []
        let parts = alarms.map { "\($0.id.uuidString.prefix(8)) \($0.state)" }
        let pending = await UNUserNotificationCenter.current().pendingNotificationRequests()
        let rering = pending.filter { $0.identifier.hasPrefix("rering-") }.count
        return "daemon \(alarms.count) [\(parts.joined(separator: ", "))] notifications pending \(pending.count) (rering \(rering))"
    }
    #endif

    // MARK: - Helpers

    private static func localeWeekday(_ day: Weekday) -> Locale.Weekday {
        switch day {
        case .sunday:    return .sunday
        case .monday:    return .monday
        case .tuesday:   return .tuesday
        case .wednesday: return .wednesday
        case .thursday:  return .thursday
        case .friday:    return .friday
        case .saturday:  return .saturday
        }
    }
}

// MARK: - Stop-button intent

/// Runs when the user uses the alert's stop control (labeled "Do workout" —
/// on the lock screen that's the slide gesture). `.foreground(.immediate)`
/// brings the app to the front and straight INTO the pushup challenge: the
/// slide is "slide to do your workout", not an exit.
///
/// Defense in depth, in order:
///   1. A daemon re-arm is scheduled FIRST — if the foreground hop is
///      abandoned (e.g. Face ID prompt ignored, phone put back down), the
///      system still rings again ~a minute later.
///   2. The pending-challenge key is recorded — the engine reads it on
///      activation and rings the challenge immediately (same handoff as the
///      original "Do pushups" intent), then cancels the re-arm.
@available(iOS 26.0, *)
struct RearmOnStopIntent: LiveActivityIntent, AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Do Workout"
    static var isDiscoverable: Bool { false }   // keep out of Shortcuts/Spotlight

    /// Bring the app to the foreground immediately when invoked.
    static var supportedModes: IntentModes { .foreground(.immediate) }

    @Parameter(title: "Alarm ID")
    var alarmID: String

    init() {}
    init(alarmID: String) { self.alarmID = alarmID }

    @MainActor
    func perform() async throws -> some IntentResult {
        await Self.alertStopped(alarmID: alarmID)
        return .result()
    }

    /// The system alert for `alarmID` has just been dismissed by the user —
    /// the "Do workout" control, or a hardware button. Its sound is already
    /// off, so the alarm is OURS to keep alive from this instant:
    ///
    ///   1. the handoff note is written first, so whatever happens next the
    ///      app knows on its next activation that this alarm is waiting;
    ///   2. the engine rings the challenge right here — in front that opens
    ///      the exercise screen this instant; behind the lock screen it
    ///      starts our own tone at its fixed level (this intent is an
    ///      `AudioPlaybackIntent`, which is what permits audio to start
    ///      from the background) and the screen appears as the app does;
    ///   3. only if that could not ring is the daemon re-arm scheduled, so
    ///      the system itself rings again in seconds.
    @MainActor
    static func alertStopped(alarmID: String) async {
        AlarmEngine.trace("stop intent for \(alarmID) state=\(UIApplication.shared.applicationState.rawValue)")
        guard let id = UUID(uuidString: alarmID) else { return }
        UserDefaults.standard.set(alarmID, forKey: AlarmKitScheduler.pendingChallengeKey)
        let tookOver = await AlarmEngine.shared.ringRequested(for: id)
        if !tookOver {
            await AlarmKitScheduler.shared.rearmAfterStop(alarmID: id)
        }
    }
}
#endif
