#!/bin/bash
# Stress tests for the rep trackers: everything a real person does in front
# of the phone that is NOT a clean rep (hovering, bouncing, fidgeting,
# turning, swaying, slow reps, dropped frames…) must count nothing extra,
# and honest reps must still count under all of it.
#   Tests/StressTests/run.sh            # full run
#   Tests/StressTests/run.sh verbose    # print every scenario's counts
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
OUT="${TMPDIR:-/tmp}/wakeout-stress-tests"
swiftc -O -D DEBUG -o "$OUT" \
  "$ROOT/PushupAlarm/Detection/Pose.swift" \
  "$ROOT/PushupAlarm/Detection/TrackerCore.swift" \
  "$ROOT/PushupAlarm/Detection/ExerciseSpecs.swift" \
  "$ROOT/PushupAlarm/Detection/PushupTracker.swift" \
  "$ROOT/PushupAlarm/Detection/DanceTracker.swift" \
  "$ROOT/PushupAlarm/Game/FlightGame.swift" \
  "$ROOT/PushupAlarm/Game/HeadTracker.swift" \
  "$ROOT/PushupAlarm/Game/FlightTracker.swift" \
  "$ROOT/PushupAlarm/Detection/PoseSynth.swift" \
  "$ROOT/PushupAlarm/Models/Exercise.swift" \
  "$ROOT/PushupAlarm/Models/FormReport.swift" \
  "$ROOT/Tests/DetectionTests/Stubs.swift" \
  "$ROOT/Tests/StressTests/main.swift"
"$OUT" "$@"
