# Milestone 0 — Foundations

An empty-but-real SwiftUI iOS app that builds, runs, and proves the data model
persists. This is the base every later milestone builds on.

## How to open

1. Open `PushupAlarm.xcodeproj` in Xcode 16 or later.
2. Select an iPhone simulator (or your device) and press Run (⌘R).
3. In Signing & Capabilities, set your own Team if you run on a physical device
   (the bundle id is `com.jerryzhou.PushupAlarm` — change if you like).

## What's here

- **PushupAlarmApp.swift** — app entry point; injects the shared store + engine.
- **Models/Alarm.swift** — the `Alarm` model plus `Difficulty` (beginner /
  standard / advanced) and `Weekday` enums.
- **Persistence/AlarmStore.swift** — loads/saves alarms via `UserDefaults` +
  `Codable`. Storage is hidden behind this type so it can be swapped later.
- **Engine/AlarmEngine.swift** — singleton that will own scheduling and ringing;
  for now it holds the persisted "unsatisfied alarm" flag (the basis of the
  future can't-escape loop). Scheduling methods are stubbed with `TODO (M1)`.
- **ContentView.swift** — minimal scaffolding UI: add sample alarms, see them
  listed, toggle/delete them. Replaced by the real screens in Milestone 1.
- **Info.plist** — camera usage string and the `audio` background mode are
  already declared so later milestones don't need project surgery.
- **Assets.xcassets** — empty app icon + accent color slots.

## Project setup notes

- Uses Xcode 16 **file-system-synchronized groups**, so any `.swift` file you
  drop into the `PushupAlarm/` folder is picked up automatically — no need to
  add files to the project manually.
- Deployment target: **iOS 16.0**. iPhone only.
- No third-party dependencies.

## "Done when" (Milestone 0 acceptance)

- [x] App launches to the Pushup Alarm screen.
- [x] Tapping + creates an alarm.
- [x] Alarms persist across a full relaunch (quit + reopen).

## Next: Milestone 1

Real alarm-list + set-alarm screens, and actual local-notification scheduling
so the alarm reliably fires. The `AlarmEngine` stubs are where that code lands.
