#!/bin/bash
# Real alarms and real taps, on a Simulator that is already booted and has
# the app's DEBUG build installed. First make that build silent, or iOS plays
# every alarm out of the Mac's speakers: Tests/FlowTests/quiet.sh <the .app>
#   Tests/FlowTests/run.sh build
#   Tests/FlowTests/run.sh <simulator id> [Class/test …]      # default: everything
# FLOW_OUT: where results go. HUNT_PHOTOS: a folder with bottle_1.jpg.
# FLOW_SLACK: seconds of extra patience on a busy Mac.
# IMPORT_SONG: any sound file, for "a song of your own" (default: one of ours).
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
OUT="${FLOW_OUT:-${TMPDIR:-/tmp}/wakeout-flow}"
mkdir -p "$OUT"
flow=(-project "$HERE/FlowTests.xcodeproj" -scheme FlowTests -derivedDataPath "$OUT/dd")
if [ "$1" = build ]; then
  xcodebuild build-for-testing "${flow[@]}" -destination 'generic/platform=iOS Simulator' ARCHS=arm64 > "$OUT/build.log" 2>&1
  grep -E "TEST BUILD (SUCCEEDED|FAILED)|error:" "$OUT/build.log" | sort -u
  exit
fi
SIM="$1"; shift
only=(); for t in "$@"; do only+=("-only-testing:FlowTests/$t"); done
run="$OUT/$SIM-$(date +%H%M%S)"
TEST_RUNNER_FLOW_SLACK="${FLOW_SLACK:-0}" TEST_RUNNER_HUNT_PHOTOS="${HUNT_PHOTOS:-}" TEST_RUNNER_IMPORT_SONG="${IMPORT_SONG:-$HERE/../../PushupAlarm/Audio/greensleeves.caf}" \
  xcodebuild test-without-building "${flow[@]}" -destination "id=$SIM" \
  -resultBundlePath "$run.xcresult" ${only[@]+"${only[@]}"} > "$run.log" 2>&1
grep -E "^Test Case .*(passed|failed)|error: -\[" "$run.log" | sed -E 's/^.*error: /  ✗ /'
