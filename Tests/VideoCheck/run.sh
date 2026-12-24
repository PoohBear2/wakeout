#!/bin/bash
# Runs the real pose model over a video and counts reps with the app's tracker.
#   Tests/VideoCheck/run.sh PushupAlarm/Media/onboarding-demo.mp4 pushup standard 12
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
WORK="${TMPDIR:-/tmp}/wakeout-videocheck"
mkdir -p "$WORK"
if [ ! -d "$WORK/MoveNetThunder.mlmodelc" ]; then
  xcrun coremlcompiler compile "$ROOT/PushupAlarm/Detection/MoveNetThunder.mlpackage" "$WORK" >/dev/null
fi
swiftc -O -D DEBUG -o "$WORK/videocheck" \
  "$ROOT/PushupAlarm/Detection/Pose.swift" \
  "$ROOT/PushupAlarm/Detection/TrackerCore.swift" \
  "$ROOT/PushupAlarm/Detection/ExerciseSpecs.swift" \
  "$ROOT/PushupAlarm/Detection/PushupTracker.swift" \
  "$ROOT/PushupAlarm/Detection/DanceTracker.swift" \
  "$ROOT/PushupAlarm/Game/FlightGame.swift" \
  "$ROOT/PushupAlarm/Game/HeadTracker.swift" \
  "$ROOT/PushupAlarm/Game/FlightTracker.swift" \
  "$ROOT/PushupAlarm/Detection/PoseEstimator.swift" \
  "$ROOT/PushupAlarm/Models/Exercise.swift" \
  "$ROOT/PushupAlarm/Models/FormReport.swift" \
  "$ROOT/Tests/DetectionTests/Stubs.swift" \
  "$ROOT/Tests/VideoCheck/main.swift"
VIDEO="$1"; shift
"$WORK/videocheck" "$WORK/MoveNetThunder.mlmodelc" "$VIDEO" "$@"
