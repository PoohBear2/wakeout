#!/bin/bash
# Plays the flying game and dances, thousands of times, with no camera and
# no UI: synthetic players go through the app's real trackers.
#   Tests/PlayTests/run.sh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
OUT="${TMPDIR:-/tmp}/wakeout-play-tests"
swiftc -O -D DEBUG -o "$OUT" \
  "$ROOT/PushupAlarm/Detection/Pose.swift" \
  "$ROOT/PushupAlarm/Detection/TrackerCore.swift" \
  "$ROOT/PushupAlarm/Detection/ExerciseSpecs.swift" \
  "$ROOT/PushupAlarm/Detection/PushupTracker.swift" \
  "$ROOT/PushupAlarm/Detection/PoseSynth.swift" \
  "$ROOT/PushupAlarm/Detection/PlaySynth.swift" \
  "$ROOT/PushupAlarm/Detection/DanceTracker.swift" \
  "$ROOT/PushupAlarm/Game/FlightGame.swift" \
  "$ROOT/PushupAlarm/Game/HeadTracker.swift" \
  "$ROOT/PushupAlarm/Game/FlightTracker.swift" \
  "$ROOT/PushupAlarm/Models/Exercise.swift" \
  "$ROOT/PushupAlarm/Models/FormReport.swift" \
  "$ROOT/Tests/DetectionTests/Stubs.swift" \
  "$ROOT/Tests/PlayTests/main.swift"
"$OUT" "$@"
