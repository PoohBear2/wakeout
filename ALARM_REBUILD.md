# The ring belongs to the app from the instant the alert goes away (Nov 26 2026)

Field report: "on the lock screen I press a volume button, the passcode
screen comes up, I unlock — and the exercise screen never shows", and "the
volume buttons can still change the alarm".

What iOS fixes and what it does not: no app can block the hardware buttons,
and a volume or side button press on AlarmKit's own lock-screen alert
dismisses that alert. The design works with that instead of around it —
the app's own ringer takes over the moment the system alert is gone.

What was wrong:

1. **The ring only existed while the app was in front.** Every takeover was
   gated on the app being frontmost, and the engine had no alarm list until
   `ContentView.task` ran. Between "alert dismissed" and "app fully in
   front" nobody owned the alarm.
2. **The handoff note was thrown away by attempts that could not ring.**
   `handleAlarmKitAlerting` answered "handled" for "no alarm list yet", so
   a stop intent or an early activation in a fresh launch deleted
   `pendingAlarmChallengeID` without ringing.
3. **The window was shown once.** No scene at that moment, or a scene
   discarded later, meant no exercise screen and no retry.
4. **The volume lock reacted late** (50 ms after a queue hop, 0.5 s
   backstop) through a slider attached once to whichever window came first.

What it is now:

- **The engine boots without UI.** `WakeoutAppDelegate` attaches the shared
  `AlarmStore` / `StatsStore` in `didFinishLaunching`
  (`AlarmEngine.attach`), so an intent-only background launch can resolve
  and ring an alarm.
- **Takeovers report what happened** (`RingTakeover` in `RingLedger.swift`):
  `rang`, `alreadyRinging`, `notOwed`, `notReady`, `deferred`. The handoff
  note is discarded only on the first three.
- **The stop intent rings.** `RearmOnStopIntent` is also an
  `AudioPlaybackIntent`; `alertStopped` writes the note, then
  `AlarmEngine.ringRequested` starts the ring wherever the app is — behind
  the lock screen included. The exercise screen appears as the app does.
- **One rule for standing the system down:** the system alert / re-ring
  guard is only stopped or pushed out once our own tone is CONFIRMED
  playing (`RingtonePlayer.startRinging` returns it). If iOS refuses audio
  from the background, nothing is changed and the 15 s re-arm chain is
  scheduled exactly as before; if the tone dies mid-ring and cannot be
  restarted, the watchdog stops refreshing the guard so the system rings.
- **Missed fires are read from the schedule**, not only from the
  `expectedFires` record (`scheduleOwes`), so a rewritten record cannot
  hide an owed ring.
- **The window follows state.** `AlarmWindowPresenter.reconcile()` runs on
  ring changes, scene connect / activate / foreground, and app activation;
  a window on a dead scene is rebuilt.
- **Volume lock** (`SystemVolume`, `VolumeLockPolicy`): the level is
  written back in the same main-queue turn that reports the change, from a
  slider kept warm in a live window; a 10 Hz re-check is the backstop; a
  press that makes the phone LOUDER is also cancelled in the ringer's own
  gain until the write lands. A press that makes it quieter cannot be
  cancelled by gain (the ringer is already at full scale) — that direction
  is held by the write-back alone. Levels are unchanged: 75 %, bedtime 45 %.
  Each audio route gets its own pre-alarm level back.

Verified in the 26.1 Simulator (iPhone and iPad): alarm with the app in front;
alert left ringing in the background then dismissed (`-debugStopIntentOnAlert`
runs the stop intent's own code in the background — the Simulator draws no
alert to press) → tone starts in the background, exercise screen is up on
return (the screen is only built once a scene is in the foreground);
app killed mid-challenge → challenge back at launch; app killed
before the alarm → challenge at next open.

NOT verifiable in the Simulator, check on a device: the real lock-screen
alert and its hardware-button dismissal; whether iOS grants the background
audio start to the intent (if not, the fallback above applies); the volume
write-back itself (`MPVolumeView`'s slider is inert in the Simulator —
`-debugTraceVolume 1` shows `system=` staying at the lock on a device).

Timing figures further down this file are older: the guard is 15 s out and
refreshed every ~5 s, behind it a 20 × 30 s chain and a notification volley.

---

# Alarm goes off while the app is open (Nov 21 2026)

Field report: "I'm in the app, the alarm goes off, the alarm icon pops up,
but tapping X does not open the exercise page" — and after that the alarm
"spontaneously goes off again" (that is the post-Stop re-ring chain doing
its job for a challenge that never came up). Three things were wrong, all
in the app, none in the daemon:

1. **The challenge was a `fullScreenCover` on the root tab view.** A cover
   can only present when nothing else is presenting: with the alarm editor,
   the quick-alarm sheet, the paywall or a practice session open, the cover
   silently never appeared. The engine thought it was ringing (the tone
   played), the stop-button intent saw `ringingAlarm` already set and did
   nothing — so X looked dead. The ringing screen now lives in its OWN
   `UIWindow` at alert level (`AlarmWindowPresenter`, `Views/AlarmWindow.swift`):
   it comes up over any sheet or cover and goes down on its own.
2. **The stop-button intent wrote its handoff key last**, after scheduling
   the whole re-ring chain and notification volley (dozens of daemon
   writes). `RearmOnStopIntent.perform` now writes the key FIRST, nudges
   the live engine (`AlarmEngine.challengeRequested`), and only schedules
   the daemon re-arm when the engine could not take over (a background
   launch from the lock screen).
3. **Nothing watched the clock in the foreground.** While the app is in
   front a 1-second tick now runs `enforceMissedFires` — the moment an
   alarm's time arrives the challenge opens right there, whether or not
   the system alert is noticed; the poll also silences a system alert that
   lands while a challenge is already up (same occurrence, or a second
   alarm), and honours the handoff key whether or not the observer is up.

Verified in the iOS 26.1 Simulator on iPhone and iPad (see the
`simulator-alarmkit-testing` note in the project memory for how AlarmKit
is pre-granted there): fire with the app in front, fire with the app in the
background then reopen, fire with the app killed then relaunch, fire with
the alarm editor sheet open, fire during a practice session — every one
opens the challenge, completes it, and leaves the daemon with zero
registrations and zero pending re-ring notifications afterwards (checked by
the `daemon N [...]` trace line for minutes after completion).

Debug hooks added: `-debugAlarmInMinutes <n>` (+ `-debugAlarmExercise`) makes
a real one-off alarm n minutes out; every alarm decision is traced with a ⏰
prefix in Documents/debug.log.

---

# Alarm system rebuild — architecture & test plan

This replaces the previous multi-layer alarm design (in-app wall-clock timers,
silent keep-alive background audio, and a burst of 15 AlarmKit registrations
per alarm) with a single, simple system built on what iOS actually guarantees.

## The problems being fixed

1. **Alarms didn't ring.** The old sync cancelled and re-registered *every*
   registration on *every* change (15 per alarm), so every routine app open
   was a fresh chance for a daemon write to fail and silently drop an alarm.
2. **Edited alarms didn't ring at the new time.** Two interleaving full
   rewrites of the daemon state could land stale registrations, and the
   "add-before-remove of everything" window made edits racy.
3. **Swiping the app away killed the alarm.** The in-app timer + keep-alive
   audio layer died with the process, and whether the AlarmKit layer survived
   depended on where mid-sync the kill happened.

## The new design

**AlarmKit (iOS 26+) is the one and only alarm delivery system.** The system
daemon rings the alarm in every app state — open, backgrounded, force-quit,
locked, silent switch, Focus. The app never pretends to be an alarm clock;
it only keeps the daemon's registrations correct and takes over the moment
its own code runs.

### Exactly one registration per enabled alarm

- One-off alarm → one `.fixed(nextOccurrence)` registration.
- Repeating alarm → one `.relative(weekly)` registration. The system handles
  every future occurrence itself; the app does not need to run between fires.

### Diff-based, idempotent sync (`AlarmKitScheduler.sync`)

Each alarm's registered schedule is fingerprinted and persisted. On sync:

- **Unchanged alarms are not touched at all.** Opening the app, toggling a
  different alarm, or relaunching performs zero daemon writes for them. No
  writes → nothing to lose.
- **A changed alarm is re-registered add-first**: the new registration (with
  a fresh UUID — scheduling ids are never reused) is scheduled, awaited, and
  verified against the daemon's own list *before* the old one is cancelled.
  An edit can never leave a gap, and a failed re-registration deliberately
  keeps the old one ("a stale ring beats no ring").
- **Syncs are serialized and generation-tagged** — rapid edits can't
  interleave writes; a superseded sync aborts before touching the daemon.
- **Orphans are cleaned up** (deleted/disabled alarms, plus all the leftover
  burst registrations from previous builds), but sync never cancels a
  registration that is alerting right now.

### Takeover: the pushup contract is enforced by the app

The system alert legally must have a Stop button. The contract "the alarm is
on until the pushups are done" is enforced the moment app code runs, via
three idempotent paths (first one wins):

1. **Observer** — `alarmUpdates` fires the instant a registration alerts
   while the app is alive; the engine silences the system alert and rings its
   own loud, stop-button-free loop with the full-screen challenge. Because
   that stop consumes the daemon's registration for this occurrence, the
   engine immediately arms a daemon-owned **guard**: a one-shot registration
   kept ~90 s ahead (refreshed every ~60 s by the ring watchdog) for as long
   as the challenge is up. Force-quitting the app mid-challenge therefore
   just means the SYSTEM rings again within ~90 s; finishing the pushups (or
   the grace exit) cancels the guard.
2. **Cold-launch pickup** — opening the app while an alert rings is caught
   by `currentlyAlertingID()` on activation (the pending-intent handoff
   also remains wired for older registrations).
3. **Missed-fire enforcement** — every reschedule records each enabled
   alarm's next fire time. If a fire passes without the challenge ever being
   engaged (app dead, user tapped Stop on the lock screen), the challenge
   rings on the next app open. Stop defers the pushups; it never cancels them.

### The alert's one button: "Do workout" — slide goes INTO the challenge

There is no snooze button (`secondaryButton` is omitted). The alert carries
only the stop control Apple requires, repurposed:

- **Labeled "Do workout"** (white text, strength-training glyph). On the
  lock screen the system renders the stop control as a slide gesture — with
  this label and intent, sliding means "do your workout", not "make it
  stop". (The "slide to …" chrome is system-drawn; the label is ours, any
  fixed system wording on a given surface is not.)
- **Using it opens the challenge AND re-arms.** `RearmOnStopIntent`
  (`.foreground(.immediate)` `LiveActivityIntent`) first schedules a
  one-shot re-arm ~60 s out (`rearmDelay`) as a safety net, then records
  the pending-challenge key and foregrounds the app — the engine rings the
  challenge on activation and cancels the re-arm. If the foreground hop is
  abandoned (unlock prompt ignored), the re-arm still fires with no app
  involvement; the loop ends only when the pushups are done. Missed-fire
  enforcement additionally means the pushups are owed on next app open.
  Caveat: if the user lets an alert ring out *without touching anything*,
  no intent runs — that path is covered by missed-fire enforcement only.

### What was deleted

- The 1-second wall-clock fire watchdog and its "layer 1 ringer" role.
- The silent keep-alive background audio loop (battery drain, App Review
  risk, and redundant with AlarmKit). The `audio` background mode stays in
  Info.plist for the one legitimate case: the loud ring continuing if the
  user leaves the app mid-challenge.
- The burst-of-15 registration hack and the full cancel-and-rewrite sync.

## Files changed

- `PushupAlarm/Engine/AlarmKitScheduler.swift` — rewritten (diff-based sync).
- `PushupAlarm/Engine/AlarmEngine.swift` — rewritten (AlarmKit-only design).
- `PushupAlarm/Audio/RingtonePlayer.swift` — keep-alive removed.
- `PushupAlarm/PushupAlarmApp.swift` — lifecycle comments/simplification.
- `PushupAlarm/Views/OnboardingView.swift` — permissions copy corrected.

Unchanged: models, store, views, detector, intents, Info.plist,
entitlements.

## Test checklist (real device, iOS 26+)

Build with Xcode 26 and test on hardware — alarm behavior is unreliable in
the Simulator. On first run after install, grant the alarm permission.

1. **Basic fire, app open**: set an alarm 2 min out, keep the app open →
   challenge cover + loud tone at the exact minute.
2. **App backgrounded**: set an alarm, go to the home screen, lock the
   phone → system alarm alert rings on the lock screen. Tap "Do pushups" →
   app opens straight into the challenge, system alert goes silent, app tone
   takes over.
3. **Force-quit (the big one)**: set an alarm 2 min out, swipe the app away
   in the app switcher → the alarm must still ring at the right time.
4. **Edit then force-quit**: edit an alarm's time, immediately swipe the app
   away → it must ring at the NEW time (and not at the old one).
5. **Slide → workout**: with the phone locked and the app force-quit, let
   it ring and use the "Do workout" slide → after unlock, the app must open
   STRAIGHT into the ringing challenge, and no stray re-arm may fire after
   the pushups are done.
5b. **Abandoned unlock (safety net)**: let it ring, slide, then IGNORE the
   unlock prompt and put the phone down → the system alarm must ring again
   ~60 s later with the app never opened. If it does NOT re-ring in this
   case, `RearmOnStopIntent.perform` didn't run before unlock — fall back
   to a background-mode intent (remove `supportedModes`) and re-test.
5c. **Alert rendering**: confirm the "Do workout" label renders on the lock
   screen, StandBy, and Apple Watch mirroring, and that no snooze button
   appears anywhere.
6. **Toggle off**: disable an alarm → it must NOT ring (check no stray
   alert fires).
7. **Repeating week-over-week**: a repeating alarm rings again on its next
   scheduled day *without opening the app in between*.
8. **Silent switch / Focus / volume at zero**: the system alert and the
   in-app ring must both be audible.
9. **Mid-challenge escape attempts**: during the challenge, background the
   app / start the camera — the tone must come back within ~2 s and the
   challenge must re-ring on next launch if the app is killed.
10. **Kill mid-challenge (guard)**: while the challenge is ringing, swipe
   the app away in the app switcher and wait — the SYSTEM alarm alert must
   fire again within ~90 s with the app never reopened. Do the pushups
   after reopening → no stray guard/re-arm may fire afterwards.

If anything misfires, capture the Xcode console: the scheduler logs every
registration, verification, retry, and skipped sync with the alarm id.
