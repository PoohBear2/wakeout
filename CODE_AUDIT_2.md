# Wakeout (PushupAlarm) — Code Audit #2

Scope: every Swift file in `PushupAlarm/` and `PushupWidget/` (~11.7k lines incl. the 2k‑line localization table), `Info.plist`, both entitlements files, the privacy manifest, `project.pbxproj`, `gmail-contact/Code.gs`, `Scripts/check_localization.py`, and `site/`. Audit date: 2026‑09‑06 (second pass; the first is in `CODE_AUDIT.md`).

## Status of the first audit

Almost everything from `CODE_AUDIT.md` has been fixed in the current tree, and fixed well: the Time‑Sensitive entitlement is in `PushupAlarm.entitlements`; the project is under git with a proper Xcode `.gitignore` and `build/` is gone; `Code.gs` now has size caps, a honeypot, per‑sender + global throttles and a quota reserve, mirrored in `ContactView`; `Difficulty` drives real detector thresholds; the volume boost happens once per ring start; the permissions banner clears `notificationsUndetermined` on refresh; the widget builds a real timeline and rolls its own schedule; `StatsStore` memoizes derived stats; the orb runs at 12 fps when small; form thresholds have one home in `FormReport`; `BrandHeader`/`BigMetric`/`storeErrorAlert` de‑duplicate the views; `print()` is gated; English follows the device region; the burst re‑base is throttled. `check_localization.py` passes clean (287 keys, 7 languages, 0 missing/orphan/dup/format‑mismatch).

Still open from that list, all minor: no git remote (one disk failure still loses the app); `site/` is a nested repo (ignored, so harmless until you want it in); `Exercise` is a one‑case enum; several legacy‑migration branches (`legacyBedtimeID`, `legacyRearmsKey`, `stats.lastForm.v1`, the widget's `keyNextAlarm` fallback, `appAlarmID`'s "kitID was the app id" fallback) that can be retired once every install has run 1.6+; and a completed challenge still runs two full `rescheduleAll` passes instead of one.

---

## 1. High

### 1.1 Race: the guard re‑arm can outlive `cancelRearm`, so a finished alarm rings again
`Engine/AlarmKitScheduler.swift:622‑676` (`rearm`) is an `async` MainActor function with three suspension points (`scheduleVerified`, `scheduleVolleyBurst`, `scheduleChainTail`). It is fired every ~5 s by the ring watchdog (`AlarmEngine.swift:689‑691` → `alarmKitArmGuard` → `Task { await armGuard }`), and `lastGuardRefresh` is stamped when the Task is *created*, not when it finishes. Nothing serializes or generation‑tags these calls the way `sync` is (`:190‑199`, `:236`, `:271`, `:282`).

`completeChallenge` (`AlarmEngine.swift:712‑742`) and `graceExit` (`:762‑775`) do `stopRingWatchdog()` then `alarmKitCancelRearm(id)`. `cancelRearm` (`AlarmKitScheduler.swift:819‑830`) runs synchronously: it clears `lastTailRefresh`/`lastBurstRefresh`, removes the volley, removes `rearms[appID]`, cancels the chain. If a watchdog `rearm` is suspended inside `scheduleVerified` at that moment (a daemon round‑trip — "can stall for seconds" per your own comments), it resumes afterwards and:

1. writes `rearms[appID] = [guardID] + tail` — a live 15 s guard is now tracked again (`:643‑644`);
2. sees `lastBurstRefresh == .distantPast` → re‑schedules all 24 burst notifications that `cancelVolley` just removed (`:648‑651`);
3. sees `lastTailRefresh == .distantPast` → schedules a fresh **20‑member, 10‑minute chain of system alarms** plus the 36 tail notifications (`:655‑662`).

For a **repeating** alarm the next `sync` then *spares* that chain on purpose (`:279‑284`, "a pending re‑arm for a still‑enabled alarm is WANTED"), so nothing ever cleans it up. Observable result: the guard fires 15 s after the pushups are done (silenced while the celebration is up because `ringingAlarm` is still set), then the first chain member fires ~30 s after `finishCelebration` and `beginRinging` puts the challenge back up — or, if the user has already locked the phone, a full‑screen "Time to move" alarm every 30 s for ten minutes plus "Alarm still on 💪" banners. For a one‑off alarm the `disableIfOneOff` sync cancels the chain only if it runs *after* the stray `rearm` finished; otherwise the same thing happens.

The window is the duration of one `rearm` (typically 0.2–2 s, longer on a cold daemon) out of every ~6 s, on every completion — so it will be hit by real users.

Fix (small): give re‑arms the same treatment `sync` has. Keep a per‑alarm generation (`rearmGeneration[appID]`), bump it in `cancelRearm`, capture it at the top of `rearm`, and after **every** `await` check `guard gen == rearmGeneration[appID] else { try? manager.cancel(id: guardID); return }`. Optionally also chain per‑alarm `rearm` Tasks (`previous?.value`) so two guards can never be in flight together — today a slow first `rearm` at `beginRinging` plus the 5 s watchdog refresh can overlap, leaving an untracked guard in the daemon that fires as a spurious alert (self‑healing via the `appAlarmID` fallback, but noisy).

---

## 2. Medium

### 2.1 Every alarm toggle burns an AI affirmation and may spin up the on‑device LLM
`AlarmStore.save()` → `onAlarmsChanged` → `rescheduleAll` → `applyReminders` (`AlarmEngine.swift:208`, `:274‑280`) → `scheduleStreakNudge` rebakes the 8 pm reminder body with `AffirmationProvider.shared.next()` (`:383`), which **pops** one line from the persisted pool, then `replenish()` (`:279`) sees the pool below 20 and starts a `LanguageModelSession` to generate the missing line(s). `appBecameActive` calls `replenish()` again (`:413`). So a toggle, an edit, a delete, a launch, a language change, and each completed challenge (twice — see 2.3) each consume a pooled affirmation and, on an Apple‑Intelligence device, kick off a Foundation Models inference for one sentence. It works, but it is a Neural‑Engine/battery cost on the hottest UI path and it slowly rotates the streak reminder's text for no reason the user can see. Rebake the nudge only when its content should change (once per day, or when `streakNudgeEnabled` flips) and leave the pool alone otherwise.

### 2.2 Two `rearm`s can overlap (see 1.1) — and `rearm` trusts in‑memory maps another process may have changed
`rearmAfterStop` runs in the intent's background launch and `loadState()`s first (`AlarmKitScheduler.swift:544`), but `armGuard` (`:563‑565`) does not — the app process's `rearms` snapshot may be stale relative to what the intent wrote seconds earlier, so the "retire old" step (`:668‑675`) can leave an extra live registration. Same shape as 1.1; the generation guard plus a `loadState()` at the top of `rearm` covers both.

### 2.3 Completion still runs two full re‑syncs and two reminder rewrites
`completeChallenge` → `disableIfOneOff` → `store.update` → `rescheduleAll` (or, for repeating alarms, `applyReminders()` directly at `:731`), then `finishCelebration` → `rescheduleAll` again (`:753`). Each pass is a daemon read, `recordExpectedFires`, a streak‑nudge remove/add (and a pool pop, 2.1) and a widget compare. Harmless, but the second one is redundant: drop the `applyReminders()`/`disableIfOneOff` work from `completeChallenge` and let `finishCelebration` own the single re‑sync, or vice‑versa.

### 2.4 Marketing copy overstates what the detector checks
`site/index.html:33`: "verifies actual pushup form — full lockout, real depth, straight body, planted hands … even in the dark" (also `:7`). The detector judges **mean elbow angle only** (`PushupDetector.swift:34‑48`); `FormReport.swift:7‑11` explicitly says the head‑on camera *cannot* judge absolute depth or back position, and `SupportView.swift:18/21` tells users the room must be bright. App Review (2.3.1 accurate metadata) and refund‑minded users will hold you to the site. Reword to what is true: "counts reps by elbow angle; both elbows must stay in view." The App Store button is still `href="#"` (`:23`).

### 2.5 Contact relay: the global limit is far above the Gmail quota, and the counter isn't atomic
`Code.gs:29‑30` allows 60/hour; a consumer Gmail `MailApp` quota is 100/day, so an attacker with the (extractable) `/exec` URL can still hit the `QUOTA_RESERVE` wall in under two hours and take support mail down until the quota resets — the reserve protects *you from sending*, not the channel. Lower `GLOBAL_LIMIT` to something like 8–10/hour (your real inbound volume is far below that), and wrap `allow_` (`:107‑113`) in `LockService.getScriptLock()` — `cache.get` + `cache.put` is a read‑modify‑write, so parallel requests each see the old count and all pass. Also `cache.put` on every hit re‑extends the TTL, so the window is "10 min since last attempt", not a true sliding window; fine, just know it.

### 2.6 `AlarmDiagnostics` is loaded once per process and written wholesale — the intent process and the app clobber each other
`Engine/AlarmDiagnostics.swift:28‑30, 62‑66`: the array is read lazily on first use and every flush writes the whole in‑memory copy. `RearmOnStopIntent` logs from a *separate* background launch (`AlarmKitScheduler.swift:916`); whichever process flushes last overwrites the other's lines, so the diagnostics screen can be missing exactly the "Stop‑slide re‑arm" events you'd want when debugging a missed alarm. Merge on flush (re‑read, union by content, cap) or write the intent's lines under a second key. Also `armTerminationGuard` logs right before the process exits with only the 1 s debounce pending (`AlarmEngine.swift:553‑555`) — call `AlarmDiagnostics.flush()` there.

---

## 3. Low / hygiene

- **Emergency exit is instant when the camera is denied.** `PushupChallengeView.swift:214‑224` shows "Turn off alarm (counts as missed)" with no 60 s delay and no confirmation whenever `cameraDenied`. Anyone who revokes camera access gets a one‑tap off switch on every alarm. It's a deliberate "never trap the user" path, but consider keeping the same 60 s delay + confirm sheet so the escape hatch isn't strictly better than doing the pushups.
- **`ContentView.task { engine.configure(...) }` re‑runs on every language change** because the root is `.id(l10n.language)` (`PushupAlarmApp.swift:29`, `ContentView.swift:154‑158`). `configure` is idempotent, and the re‑sync is even wanted (the fingerprint embeds the language), but it also re‑runs `enforceMissedFires`, `syncBedtimeAlarm`, and tears down `PermissionsChecker`, the orb bitmap and any open sheet. Cheaper: make only the string‑bearing subtree observe `l10n`.
- **Three names for one UserDefaults key.** `AppSettings.pendingChallengeKey`, `AlarmKitScheduler.pendingChallengeKey`, `AlarmEngine.pendingChallengeKey`; likewise `"streak-nudge"` appears as both `streakNudgeID` and inside `reminderIDs` (`AlarmEngine.swift:86, 94`). Use one.
- **Five separate formatter caches** (`Weekday.formatterCache`, `Alarm.timeFormatterCache`, `CalendarHeatmap.formatterCache`, `FormReportSection.relativeFormatters`, `PushupWidgetEntryView.formatters`) — all non‑isolated mutable statics that will warn under Swift 6 strict concurrency. One `@MainActor enum Formatters` with `(locale, template)` keys would replace them; the widget keeps its own copy by necessity.
- **App Group constants duplicated by hand** between `WidgetBridge.swift:20‑27` and `PushupWidget.swift:20‑25`. Put them in one file that belongs to both targets so a renamed key can't drift.
- **`isCompactToolbar` uses `UIScreen.main`** (`ContentView.swift:171‑172`), deprecated and wrong on iPad / multi‑scene; read the window scene's screen or use `horizontalSizeClass` + `dynamicTypeSize`.
- **`Alarm.hour/minute` are never bounds‑checked** on decode (`Alarm.swift:161‑162`); a corrupted store would produce a `nextFireDate()` of `nil` and the alarm silently never registers (the diagnostics screen would show ❌). Clamp on decode.
- **`URLSession.shared` for the contact POST** (`ContactView.swift:128`) — use `URLSession(configuration: .ephemeral)` so the request/response never touch the on‑disk cache. Cosmetic, but it's the only network call in the app.
- **`FrameProcessor.lastSeen` is never cleared** when a joint is judged out‑of‑frame (`PushupDetector.swift:654‑659`), so a joint that leaves the frame and then dips below the confidence gate within 0.75 s coasts back to its last *in‑frame* position. Set `lastSeen[name] = nil` on the out‑of‑frame branch.
- **`StatsStore.events` grows without bound** (a few hundred bytes per fire, re‑encoded on every save). Fine for years; prune to e.g. 24 months when you next touch it.
- **Widget schedule includes the bedtime alarm**, so the lock‑screen line reads "Pushups 10:30 PM" every evening. Probably intended, but `WidgetBridge.save` has no way to label it — pass `kind` if you'd rather show "Wind down".
- **Legacy migration branches** (listed in the status section) and the single‑case `Exercise` enum are dead weight for a 1.6 app; schedule their removal.
- **`Localization.swift`** remains a 223 KB dictionary compiled into the binary. It works and the checker is solid; `.xcstrings` would give plural rules and stop the `.id()` tree rebuild, but this is now a taste call, not a defect.

## 4. Checked and fine

No secrets, keys, analytics, tracking SDKs or third‑party network calls; the only outbound request is the contact form over HTTPS to your own Apps Script, with every field percent‑encoded. Camera pipeline has no photo/movie output and nothing is written to disk. Core ML request reused, frames drained in `autoreleasepool`, `alwaysDiscardsLateVideoFrames` on. `sync` is serialized and generation‑tagged with add‑first/verify‑then‑cancel semantics and never touches an alerting registration. `Alarm`/`FormReport`/`Registration` decoding is backward compatible. StoreKit 2 logic is correct (revocation and expiry honoured, `latest(for:)` fallback is DEBUG‑only, `isPro` recomputed on every activation, `Transaction.updates` at `.utility`). `PrivacyInfo.xcprivacy` declares the two collected types and the UserDefaults reason; the in‑app privacy text now says "on‑device machine‑learning model (Core ML)". Entitlements match the code (App Group on both targets, Time‑Sensitive on the app). `ITSAppUsesNonExemptEncryption = false` is correct for HTTPS‑only. Localization tables are complete with matching `%` specifiers in all seven languages.
