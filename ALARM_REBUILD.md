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
