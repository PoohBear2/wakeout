#!/bin/bash
# Builds and runs the camera-free detection tests on the Mac.
#   Tests/DetectionTests/run.sh            # full run
#   Tests/DetectionTests/run.sh sweep      # also print the depth sweeps
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
OUT="${TMPDIR:-/tmp}/wakeout-detection-tests"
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
  "$ROOT/Tests/DetectionTests/main.swift"
"$OUT" "$@"
