# Milestone 2 — Standalone pushup detector

The camera-based rep counter, built as its own screen so it can be tuned in
isolation before it becomes the alarm's dismiss gate (Milestone 3).

## ⚠️ Must be tested on a real iPhone

The Simulator has no camera, so the detector can't run there. Build and run on
your device. The first time you open the detector it will ask for camera
permission — tap Allow.

## What's new

- **Detection/PushupDetector.swift** — runs the front camera through Vision's
  `VNDetectHumanBodyPoseRequest`, reads the shoulder/elbow/wrist landmarks,
  computes the elbow angle, and counts reps with a down→up state machine.
  Publishes `repCount`, `feedback`, `isBodyDetected`, `elbowAngle`, `isFinished`.
- **Views/CameraPreview.swift** — SwiftUI wrapper for the live camera preview.
- **Views/PushupChallengeView.swift** — full-screen challenge UI: big live rep
  count, target, status dot + feedback text, and a live elbow-angle readout for
  tuning. Reset button + close.
- **ContentView.swift** — a temporary toolbar button (the strength-training
  icon) opens the detector for testing. This entry point is removed in M3 when
  the detector moves into the ringing flow.

## How to test / tune

1. Run on your iPhone, tap the strength-training icon in the top bar.
2. Prop the phone up (against a wall / laptop) so your upper body is in frame,
   facing the camera from the side or front. The status dot turns green when a
   body is detected.
3. Do pushups. Watch the elbow-angle number: it should drop low at the bottom
   and rise high at the top. Each down→up counts one rep.
4. When you hit the target, it shows "Done! 💪".

### Tuning notes

- Counting uses `downAngle` (default 95°) and `upAngle` (150°). If reps don't
  count, watch the angle readout: if the bottom of your pushup never gets below
  ~95°, raise `downAngle`; if it over-counts, lower it. Beginner/standard/
  advanced already map to 110/95/85° via `Difficulty`.
- "Not too strict" is intentional — a few validity gates (body detected, went
  low enough, came back up), not strict form judging.

## "Done when" (Milestone 2 acceptance)

- [x] Live camera preview with a rep counter.
- [x] Counts reasonably accurate, forgiving reps on a real device.
- [x] Clear feedback when no body is detected / which phase you're in.

## Next: Milestone 3

Wire this in as the **only** way to dismiss a ringing alarm: replace the plain
Dismiss button with this challenge, mark the alarm "unsatisfied" until the reps
are done, and turn a one-off alarm off once completed.
