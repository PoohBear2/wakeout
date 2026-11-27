#!/bin/bash
# Stress test for IMPORTED alarm sounds ("My own"): every kind of file a
# user might pick must either become a sound that plays — loudly, looping,
# with a valid lock-screen/notification copy — or be refused with a reason.
# Nothing may be accepted and then ring in silence.
#   Tests/SoundTests/run.sh            # full run
#   Tests/SoundTests/run.sh verbose    # print every check
# MP3 fixtures need python's `lameenc` (SOUNDTEST_PYTHON=<python with it>).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
WORK="${TMPDIR:-/tmp}/wakeout-sound-tests"
PY="${SOUNDTEST_PYTHON:-python3}"
rm -rf "$WORK"; mkdir -p "$WORK/fixtures"
"$PY" "$ROOT/Tests/SoundTests/make_fixtures.py" "$WORK/fixtures"
swiftc -O -D DEBUG -o "$WORK/sound-tests" \
  "$ROOT/PushupAlarm/Audio/SoundImporter.swift" \
  "$ROOT/PushupAlarm/Audio/NotificationSoundExporter.swift" \
  "$ROOT/Tests/DetectionTests/Stubs.swift" \
  "$ROOT/Tests/SoundTests/SoundStubs.swift" \
  "$ROOT/Tests/SoundTests/main.swift"
"$WORK/sound-tests" "$WORK/fixtures" "$@"
