# Milestone 9 — Squats & sit-ups

Builds on Milestone 8. The challenge is no longer pushup-only: each alarm can now
require **pushups, squats, or sit-ups**. This grows the "variety = a reason to be
Pro" story and keeps mornings from getting stale.

## What's new
- **Models/Exercise.swift** — `Exercise` enum (`pushup` / `squat` / `situp`) with
  title, lower-case noun, SF Symbol icon, and a setup hint.
- **Models/Alarm.swift** — an `exercise` field on `Alarm`, with **backward-
  compatible decoding**: alarms saved before this milestone still load (they
  default to pushups) instead of failing to decode and wiping your list.
- **Detection/PushupDetector.swift** — now exercise-aware:
  - **Pushups** — unchanged (elbow swing + plank + hands-planted validity).
  - **Squats** — counts on the **knee** angle (hip-knee-ankle): stand tall → bend
    below a depth threshold → stand again.
  - **Sit-ups** — counts on the **hip** angle (shoulder-hip-knee): lie back → sit
    up past a threshold → lie back.
  Both new ones use the same forgiving "lock out → move a real amount → return"
  machine, scaled by difficulty, with a depth check so half-reps don't count.
- **Views/SetAlarmView.swift** — an **Exercise** picker in the Challenge section;
  the rep stepper now reads "Reps".
- **PushupChallengeView / RingingView / CelebrationView / AlarmEngine** — all the
  wording ("Do 10 squats…", the celebration, the notification) follows the chosen
  exercise, and the detector is told which exercise to count.
- **ContentView** — each alarm row shows its exercise (e.g. "Weekdays · 15 squats
  · Standard").

## Tuning note (like pushups in M2)
Squat/sit-up thresholds are sensible defaults but were **not** tuned on-device yet.
Filter the Xcode console by `PUSHUP` to watch the live angle and the COUNT/REJECT
decisions, and adjust `genericUpAngle` / `genericDownThreshold` / `genericMinSwing`
in `PushupDetector.swift` if reps under- or over-count for your setup.

## How to test (real iPhone)
1. Rebuild. Add an alarm, pick **Squats** (or **Sit-ups**), set a low rep count.
2. When it rings, prop the phone per the on-screen guidance and do the reps —
   the counter should climb and finish at the target.

## "Done when"
- [x] Alarms can require pushups, squats, or sit-ups.
- [x] Detector counts each on the right joint angle, difficulty-scaled.
- [x] Old alarms still load (default to pushups).
- [x] Wording throughout follows the chosen exercise.
