# Milestone 5 — Sound library + Stats

Builds on Milestone 4. Two additions, both available to everyone (no paywall yet
— that's Milestone 6): a real, selectable **ringtone library** wired all the way
through, and a **Stats** screen that turns your finished alarms into streaks,
totals, a trend chart, and a per-day calendar heatmap.

## What's new

### Sound library
- **Models/AlarmSound.swift** — the ringtone registry: `Classic` (the M4 tone),
  `Radar`, `Chimes`, `Beacon`, `Pulse`, `Sonar`. Each maps a stored id to a
  bundled `.wav`. `resolve(_:)` also accepts legacy values older alarms saved.
- **Audio/*.wav** — five new looping tones (`radar`, `chimes`, `beacon`,
  `pulse`, `sonar`) join the existing `alarm_loop.wav` (Classic).
- **RingtonePlayer.swift** — `startRinging(fileName:)` now plays the alarm's
  chosen tone, and a new `preview(fileName:)` / `stopPreview()` plays a sound
  once for the picker (over the silent switch, like the real ring).
- **Views/SetAlarmView.swift** — the Sound row opens a picker where **tapping a
  sound both selects it and plays it**. Replaces the old inert list.
- **Engine/AlarmEngine.swift** — the selected sound is used for *both* the loud
  ringtone and the notification sound.

### Stats
- **Models/AlarmEvent.swift** — one record per alarm occurrence: when it fired,
  when it was completed, reps required, reps done, difficulty.
- **Persistence/StatsStore.swift** — records fires/completions (UserDefaults +
  Codable, same pattern as `AlarmStore`) and derives:
  - **completion rate** (completed ÷ fired),
  - **total pushups**,
  - **current streak** and **best streak** (consecutive days),
  - **daily pushup totals** for the chart + calendar.
  A persisted "open event" id dedupes reloop/relaunch re-presents so one alarm
  going off counts once.
- **Engine/AlarmEngine.swift** — logs a fire when an alarm rings and a
  completion when the pushups are finished.
- **Views/StatsView.swift** — the screen: a 4-tile summary, a 14-day
  "Pushups over time" bar chart (Swift Charts), and a month-by-month calendar
  **heatmap** (each day tinted by how many pushups you did), with a legend.
- **ContentView.swift** — a chart icon in the toolbar opens Stats.

## How to test

1. Rebuild (⌘R) and run.
2. **Sound:** add/edit an alarm → tap **Sound** → tap each tone to hear it, pick
   one, Save. When the alarm rings, that tone should play (loud, over silent).
3. **Stats:** let an alarm fire and finish the pushups a few times (a 1-minute
   alarm is handy). Open the chart icon → you should see the streak/completion/
   total tiles update, bars appear on recent days, and today lit up on the
   calendar. Page the calendar to previous months with the arrows.

## Notes / limits

- New sounds are picked up automatically by the file-system-synchronized project
  group; after opening in Xcode, confirm the five new `.wav`s are in the target's
  **Build Phases → Copy Bundle Resources** (they should be).
- Completion rate is meaningful because you *can* leave an alarm unfinished (it
  keeps nagging), so it isn't always 100%.
- Stats aren't gated yet — Milestone 6 is the paywall (StoreKit): a **$4.99/yr**
  subscription and a **$9.99 Founder's lifetime**.

## "Done when" (Milestone 5 acceptance)

- [x] A real sound library you can pick from, with tap-to-preview.
- [x] The chosen sound plays for both the loud ring and the notification.
- [x] Stats screen shows completion rate, total pushups, current + best streak.
- [x] "Pushups over time" chart.
- [x] Per-day calendar heatmap you can page by month.
