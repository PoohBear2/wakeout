# Milestone 1 — Basic, reliable alarm (no pushups yet)

Builds on Milestone 0. The app now schedules real local notifications, and when
one fires (or you tap it) a full-screen ringing screen appears with a plain
**Dismiss** button. Pushups are captured on each alarm but not yet enforced —
that's Milestone 3.

## What's new since M0

- **ContentView.swift** — the real alarm list: tap a row to edit, toggle to
  enable/disable, swipe to delete, `+` to add. Shows a warning banner if
  notification permission is off.
- **Views/SetAlarmView.swift** — add/edit screen: wheel time picker, repeat-day
  selector, difficulty (beginner / standard / advanced), pushup-count stepper,
  and a sound picker.
- **Views/RingingView.swift** — full-screen alarm screen; repeats a system alert
  tone + vibration while visible; Dismiss button stops it (for now).
- **Engine/AlarmEngine.swift** — implemented:
  - requests notification permission on first launch,
  - schedules a `UNCalendarNotificationTrigger` per alarm (one-off alarms fire
    once at the next matching time; repeating alarms get one repeating trigger
    per selected weekday),
  - `rescheduleAll(_:)` re-syncs everything after any add / edit / delete /
    toggle, so the schedule always mirrors the enabled alarms,
  - acts as the `UNUserNotificationCenterDelegate`, routing a fired/tapped
    notification into the ringing screen.
- **Persistence/AlarmStore.swift** — gained an `onAlarmsChanged` hook the engine
  listens to for rescheduling.

## How to test

1. Open `PushupAlarm.xcodeproj`, run on a simulator or device, allow
   notifications when prompted.
2. Add an alarm a minute or two ahead. Lock the phone / background the app.
3. When it fires, tap the notification → the ringing screen opens → Dismiss.
4. Try: toggling an alarm off (it should not fire), editing its time, deleting
   it, and a repeating (weekday) alarm.

Note: on the iOS **Simulator**, notification sounds and vibration are limited —
test sound/vibration on a real device.

## "Done when" (Milestone 1 acceptance)

- [x] Setting an alarm fires a notification at the right time (app closed or
      backgrounded).
- [x] Tapping the notification opens the ringing screen; Dismiss stops it.
- [x] Toggling off / editing / deleting reschedules correctly.
- [x] Repeating (per-weekday) alarms supported.

## Next: Milestone 2

The pushup detector as its own standalone screen — `AVCaptureSession` + Vision
body-pose landmarks + a rep-counting state machine — built and tuned in
isolation before it replaces the Dismiss button in Milestone 3.
