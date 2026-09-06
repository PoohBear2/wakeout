# Wakeout (PushupAlarm) — Code Audit

Scope: every Swift file in `PushupAlarm/` and `PushupWidget/` (~10.5k lines), `Info.plist`, entitlements, the privacy manifest, `gmail-contact/Code.gs`, `Scripts/check_localization.py`, the `site/` HTML, and the repo/git layout. Audit date: 2026‑09‑06.

Overall: the alarm engine and AlarmKit scheduler are unusually careful (add‑first/verify‑then‑cancel, generation‑tagged syncs, guard chains) and the detector avoids the classic Vision/Core ML memory traps. There are no hard‑coded secrets, no analytics, no network calls other than the contact form, and the camera pipeline never records. The real problems are concentrated in a handful of places, listed below by severity.

---

## 1. High

### 1.1 Time‑sensitive notifications are requested in code but the entitlement is missing
- `Engine/AlarmKitScheduler.swift:718` and `Engine/AlarmEngine.swift:299` set `content.interruptionLevel = .timeSensitive`.
- `PushupAlarm/PushupAlarm.entitlements` contains only the App Group; there is no `com.apple.developer.usernotifications.time-sensitive` key and `project.pbxproj` has no such capability.

Without the entitlement iOS silently downgrades those notifications to `.active`. That means the entire "notification volley" (`scheduleVolleyBurst` / `scheduleVolleyTail`), which the scheduler's own comments describe as *the audible channel for an unlocked phone*, is muted by any Sleep/Do Not Disturb Focus — i.e. exactly the state a morning alarm fires in. AlarmKit itself still rings, so this is not a "no alarm" bug, but the re‑ring design you built is only half working. Add the Time Sensitive Notifications capability in Xcode (or drop `.timeSensitive` and the Support copy that mentions it).

### 1.2 The iOS project is not under version control, and the `.gitignore` is wrong
- `git log` shows one commit (`568f374 Initial commit`) containing only the old Expo template; every tracked file is now ` D` (deleted) and *every* Swift source, the `.xcodeproj`, the widget, and the `.storekit` file are `??` untracked. There is no remote.
- `.gitignore` is the Expo template: it ignores `node_modules/`, `/ios`, `/android` but not `build/` (148 MB of Xcode output sitting in the repo root), `xcuserdata/`, `*.xcuserstate`, or `PushupAlarm_M0.zip`.
- `site/` has its own nested `.git` (remote `PoohBear2/pushup-alarm`), which will become an "embedded repository" the moment you commit the parent.

Practical risk: a disk failure loses the app. Fix: replace `.gitignore` with a Swift/Xcode one (`build/`, `DerivedData/`, `xcuserdata/`, `*.xcuserstate`, `*.zip`, `.DS_Store`), delete `build/`, either move `site/` out or convert it to a subtree/submodule, then commit and push.

### 1.3 Contact form endpoint is an unauthenticated open relay into your inbox
- `gmail-contact/Code.gs:14‑30` — `doPost` accepts any POST with no rate limit, no size cap, no honeypot, no shared secret; it is deployed "Anyone" and sends via `MailApp` under your account.
- The `/exec` URL is compiled into the app (`AppInfo.swift:14`) and sits verbatim in the root `support.html:178`.
- Root `support.html:100` defines a `.hp { display:none }` honeypot class, but the form has no honeypot input and `Code.gs` never checks one — a half‑finished spam guard.
- `ContactView.swift` and `Code.gs` never cap `message` length.

Anyone who extracts the URL can exhaust the Gmail `MailApp` daily quota (100/day on a consumer account) and silently block real support messages, or use `replyTo` to make you the sender of replies. Cheap mitigations, in order of value: cap `message` to ~2,000 chars on both sides; add a honeypot field the app leaves empty; add a per‑sender throttle via `CacheService` keyed on the email; check `MailApp.getRemainingDailyQuota()` and return an error before hitting zero; optionally require a static token header (raises the bar even though it is extractable).

---

## 2. Medium

### 2.1 Heavy daemon / notification churn for the whole time a challenge is up
While the challenge is ringing, the 2‑second watchdog (`AlarmEngine.swift:622‑641`) calls `armGuard` every ~5 s. Each call (`AlarmKitScheduler.rearm`, lines 594‑645) does:
- one verified `AlarmManager.schedule` + one full `AlarmManager.alarms` read, plus
- `scheduleVolleyBurst` — **24 `UNUserNotificationCenter.add` calls** and a `notificationSettings()` read, every 5 s (line 620 runs unconditionally), plus
- every 20 s: 20 more `schedule` calls, another daemon read, 36 more notification adds (`scheduleVolleyTail`), and up to 21 `cancel` calls.

Over a 2‑minute challenge that is roughly 300 notification writes, ~90 daemon schedules and ~60 cancels, on top of the camera + Core ML at 24 fps and the `MPVolumeView` slider being poked every 2 s. It works, but it is a lot of XPC on the main actor during the most latency‑sensitive screen. The burst only needs re‑basing when the *guard time* actually moves; gate it behind the same `tailRefreshInterval` (or at least skip it when the previous burst's first fire is still ≥ 10 s away).

### 2.2 `SystemVolume` pins media volume to 70 % every 2 s, and its own doc is stale
- `Audio/SystemVolume.swift:167‑172` says it "only matters on the fallback path (iOS < 26)". The deployment target is iOS 26 and the in‑app tone is *always* what plays after takeover, so it is on the hot path every time.
- `RingtonePlayer.startRinging` → `boostForAlarm()` on every watchdog tick overrides the hardware volume buttons for the whole challenge. This is the kind of behaviour App Review flags (the file even says so), and it fights a user who is, say, in a shared room. Consider boosting once at ring start and not re‑pinning.

### 2.3 Detection ignores `Difficulty`, but the UI sells it as a setting
- `Detection/PushupDetector.swift:160‑164`: `configure(targetReps:difficulty:exercise:)` — "accepted for API compatibility; detection ignores both."
- `Models/Alarm.swift` only uses `difficulty` for `defaultReps`; yet `SetAlarmView` shows a Beginner/Standard/Advanced picker, `AlarmRow` prints the tier, and the onboarding copy says "Sounds, difficulty, and reps". `Difficulty.advanced` is documented as "stricter + more reps".

Either wire the tier into `topAngle` / `bottomAngle` (e.g. Advanced = 150°/105°) or rename the picker to "Rep preset" so users are not promised a stricter judge they don't get. `Exercise` is a one‑case enum with a comment that squats and sit‑ups "are added here" — also dead.

### 2.4 Permissions banner can get stuck on a dead "Allow Access" button
`Views/PermissionsGateView.swift:75‑82`: `notificationsUndetermined` is only set by the banner's one‑time `.task`. After the user *denies* the prompt, `refresh()` updates `notifications = false` but never clears `notificationsUndetermined`, so `canPromptInApp` stays true, the button keeps saying "Allow Access", and `requestUndetermined()` is now a no‑op. The "Open Settings" path is never reached for notifications. Fix: set `notificationsUndetermined` inside `refresh()`.

### 2.5 Repeated work after a one‑off alarm completes
`completeChallenge` → `disableIfOneOff` → `store.update` → `onAlarmsChanged` → `rescheduleAll` (daemon sync, expected‑fire rewrite, both reminders removed/re‑added, `AffirmationProvider.replenish`). Then `completeChallenge` itself calls `refreshExpectedFire` and `applyReminders` again, and `finishCelebration` calls `rescheduleAll` a third time. Harmless, but three daemon syncs and three reminder rewrites per completion. Suppress the store callback during the internal update, or drop the explicit `applyReminders()` in `completeChallenge`.

### 2.6 Widget refresh policy
`PushupWidget/PushupWidget.swift:126‑137` emits one entry with `.after(now + 1800)` → up to 48 reloads/day, which is above WidgetKit's typical budget, so the one reload that matters (2 s after the alarm passes) is the one likely to be throttled. Emit two entries (`now` and `nextAlarm + 2 s` with `nextAlarm = nil`) and set `.after(min(midnight, nextAlarm + 2))`. Separately, `WidgetBridge` only stores one timestamp, so after a *repeating* alarm fires and is handled from the lock screen the widget shows "No alarm set" until the app next runs `rescheduleAll`.

### 2.7 Stats screen recomputes every statistic several times per render
`StatsStore` derives `currentStreak`, `bestStreak`, `totalPushups`, `completionRate`, `dailyPushups()` from scratch on every access (filter + dictionary + Set + sort). `Views/StatsView.swift:87‑94` reads `currentStreak` and `bestStreak` twice each, `TrendChart` and `CalendarHeatmap` call `dailyPushups()` again, and `ContentView.motivationHeader` calls `totalPushups` and `dailyPushups().count` on every alarm‑list render. Also `StatsView.swift:47‑57` renders the 1200×1200 share card synchronously inside `.task` (no suspension point), so it runs during presentation; `CelebrationView` sleeps 0.3 s for exactly that reason. Cache the derived values in `StatsStore` and invalidate when `events` changes.

### 2.8 `EnergyOrbView` is a permanent 30 fps animation on the alarm list
`AI/AICoachView.swift:28` drives a `TimelineView(.animation(minimumInterval: 1/30))` over four blurred, screen‑blended plumes plus blurred arcs and a shadow. It lives inside `FormTile` and in the toolbar of `ContentView` — so it runs continuously whenever the main screen is visible. Lower the rate for small sizes or pause below ~24 pt.

---

## 3. Low / hygiene

- **Release‑build `print()` noise** — 22 calls outside `#if DEBUG` (`RingtonePlayer.swift`, `StatsStore.swift`, `AlarmStore.swift`, `AlarmKitScheduler.swift:158`, `PushupDetector.swift:287/289/534/549`, `StoreManager.swift:79‑157`). `StoreManager.swift:157` logs on every launch and every transaction update. Move to `os.Logger` or gate them.
- **Duplicated stale legal/support pages** — root `privacy-policy.html` / `support.html` are *older* than `site/` (Aug 7 vs Aug 10), still describe Time‑Sensitive toggles and a status dot that no longer exist, and only the root one has the contact form. Delete the root pair. `AppInfo.swift:17‑18` ("hosted copies live only in App Store Connect") and `Code.gs:4` ("the support page's web form") are also stale.
- **Branding mismatch** — the app is "Wakeout" (`Info.plist`, widget, Settings copy) but every `site/` page and the `Code.gs` email subject say "Pushup Alarm"; `site/support.html:25` tells users to open "iPhone Settings → Pushup Alarm". `site/index.html:23` App Store button is `href="#"`.
- **Support copy** (`Views/SupportView.swift:26`) tells users to enable Time‑Sensitive notifications in Settings — that toggle does not exist without the entitlement in 1.1.
- **Form‑score thresholds live in three places** — `FormReport.swift:104‑110` (90/70), `FormCardView.swift:168‑175` (90/75/55), `StatsView.swift:256` (`[0, 70, 90]`). A 70–74 score reads "Good" but is tinted orange. Make `FormReport` the single source.
- **Duplicated views/helpers** — `Theme.AppBackdrop` vs `CoachBackdrop`; `CelebrationView.stat` vs `ShareCard.metric`; the celebration brand header duplicates `ShareCard`'s; `PermissionsGateView` re‑implements `glassCard()`; identical `lastError` alert blocks in `SettingsView:41‑47` and `PaywallView:47‑53` (both fire on the same error while the paywall sheet is up).
- **`RelativeDateTimeFormatter` created per render** and not localized to the in‑app language (`FormCardView.swift:177‑181`). The trend‑chart axis (`StatsView.swift:148`) uses device locale while the heatmap uses the app language — mixed languages on one screen.
- **Bedtime picker** fires `engine.applySettings()` twice per drag (`SettingsView.swift:55‑56, 176‑180`).
- **`SetAlarmView.save()`** silently discards a new alarm when the free limit is hit (`dismiss(); return`) with no paywall or message; editing a disabled alarm force‑enables it (`alarm.isEnabled = true`).
- **English hard‑wired to `en_US`** (`Localization.swift:38`, widget too), so en‑GB/en‑AU users always get 12‑hour time.
- **`Localization.swift` is a 211 KB Swift dictionary** (1,825 lines, 7 languages) compiled into the binary. It works and the checker script passes, but `.xcstrings` would give you Xcode tooling, plural rules, and stop the whole tree being torn down with `.id(l10n.language)` on language change (which also wipes the AI Coach transcript). `check_localization.py` does not verify `%d`/`%@` parity, so a bad translation would crash `String(format:)` at runtime; it also never scans `PushupWidget/`.
- **Widget nits** — `"🔥 \(streak)d"` suffix unlocalized, `total` has no grouping separator, `systemMedium` reuses the small layout (half empty), `configurationDisplayName`/`description` unlocalized, `UserDefaults(suiteName:)` reopened ~15× per render.
- **Swift 6 readiness** — `AppLanguage.cachedCurrent`, `Weekday.formatterCache`, `Alarm.timeFormatterCache` are non‑isolated mutable statics; `.onChange(of:) { newValue in }` single‑parameter form is deprecated at the 26.0 target. `StoreManager.deinit` on a `static let shared` is dead code; `Transaction.updates` listener runs at `.background` priority, which can delay refund/renewal handling.
- **`PushupDetector`** — `PoseSample.bodyVisible` is computed every frame and never read; `RepSounds` sets `.mixWithOthers` only once (`sessionConfigured`), so after an alarm ring switches the category to `.duckOthers`, practice‑mode dings duck the user's music for the rest of the process.
- **Privacy‑policy wording** says counting uses "Apple's on‑device Vision framework"; it actually runs a bundled Google MoveNet Core ML model through Vision. Still on‑device, so the privacy claim holds — "on‑device machine learning" would be accurate.
- **Repo contents** — `TIKTOK_SWIPE_FILE.md`, `wakeout_creator_dms.md`, `APP_REVIEW_REPLY*.md`, 12 `MILESTONE_*.md` files live at the root; fine privately, but move marketing/DM material out before the repo is ever public.

---

## 4. Things I checked that are fine
- No API keys, tokens, emails, or tracking scripts anywhere in code or the site.
- The camera pipeline has no photo/movie output; nothing is written to disk.
- Core ML request is reused and frames drain through `autoreleasepool` (memory‑safe).
- StoreKit 2 entitlement logic is correct: the `Transaction.latest` fallback is DEBUG‑only, revocation and expiry are honored, and `isPro` is recomputed on every activation.
- `Alarm` decoding is backward‑compatible; `AlarmKitScheduler` migrates the v1 re‑arm map.
- Privacy manifest declares the correct UserDefaults reason (CA92.1) and the two collected data types (email, message).
- Localization tables have zero missing/orphan/duplicate keys, and every key's `%` specifiers match its translations today.
