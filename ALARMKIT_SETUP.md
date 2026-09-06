# AlarmKit integration — setup & notes

This adds **AlarmKit** (iOS 26+) as the primary alarm ringer, so an alarm rings at
its scheduled time in **every** state: app open, backgrounded, force-quit, phone
locked, silent switch on, Do Not Disturb / Focus on. The system owns the alarm
alert, so it breaks through silent + Focus **without** the Critical Alerts
entitlement.

On iOS < 26 (or if the user denies the AlarmKit permission), the app automatically
falls back to the previous approach (local notification + in-app precise timer +
keep-alive audio).

## What changed

- **New:** `PushupAlarm/Engine/AlarmKitScheduler.swift` — schedules/cancels/stops
  AlarmKit alarms, requests authorization, and observes alarm state.
- **New:** `PushupAlarm/Engine/AlarmIntents.swift` — the `OpenPushupChallengeIntent`
  App Intent behind the alert's "Do pushups" button (opens the app to the challenge).
- **Changed:** `PushupAlarm/Engine/AlarmEngine.swift` — uses AlarmKit as the ringer
  on iOS 26+, and hands off to the in-app pushup challenge + audio when the app opens.
- **Changed:** `PushupAlarm/Info.plist` — added `NSAlarmKitUsageDescription`.

The new files are compiled automatically: the `.xcodeproj` uses a file-system
synchronized group, so anything under `PushupAlarm/` is in the target already.

## Requirements

1. **Build with Xcode 26** (iOS 26 SDK). All AlarmKit code is wrapped in
   `#if canImport(AlarmKit)` + `@available(iOS 26.0, *)`, so on an older Xcode it
   simply compiles out and the app behaves exactly as before.
2. **Test on a real device running iOS 26.** Alarm ringing through the lock screen,
   silent switch, and Focus does not behave correctly in the Simulator.
3. On the first launch after onboarding, the app asks for permission to schedule
   alarms — **allow it**. Without it, AlarmKit is inactive and you get the fallback.

## How the pushup dismissal works with AlarmKit

The system alarm alert has two buttons:

- **"Do pushups"** (secondary) — opens the app; the engine sees the ringing alarm
  and shows the pushup challenge, taking over the audio, then stops the system alarm.
  Finishing the reps dismisses it as usual (streak, celebration, stats).
- **"Stop"** (required by the system) — silences the alarm.

**Known limitation:** iOS requires that system alarm alert to have a Stop button,
and there is no API that prevents the user from tapping it. So a determined user
can silence the alarm from the Lock Screen without doing pushups. Enforcing the
pushups *before* silencing is only possible while the app itself is the ringer
(the fallback path). This is an Apple-platform constraint, not a bug in the app.

## Optional: per-alarm custom sounds

AlarmKit custom sounds must be an **mp3/caf** file in the app bundle (it rejects
`.aiff`; `.wav` is not reliably supported). The shipped tones are `.wav`, so the
AlarmKit path currently uses the system alarm sound (`.default`). To use a custom
tone, add an mp3 copy to the bundle and change `sound: .default` in
`AlarmKitScheduler.schedule(_:)` to `sound: .named("yourtone.mp3")`.

## A note on the code

AlarmKit shipped very recently, so if a type or initializer label differs slightly
in your installed SDK, the fix will be localized to `AlarmKitScheduler.swift` — the
rest of the app talks to it through a small, stable bridge in `AlarmEngine`.
