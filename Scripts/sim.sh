#!/bin/bash
# Build for the simulator, (re)install, launch with the given arguments and
# save a screenshot after a delay.
#   Scripts/sim.sh build
#   Scripts/sim.sh shot <name> <delay-seconds> [launch args…]
#   Scripts/sim.sh fresh            # wipe the app's data (uninstall + install)
#   Scripts/sim.sh stop             # terminate the app (always do this when done)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DD="${WAKEOUT_DD:-/tmp/wakeout-dd}"
OUT="${WAKEOUT_SHOTS:-/tmp/wakeout-shots}"
APP="$DD/Build/Products/Debug-iphonesimulator/PushupAlarm.app"
ID=com.jerryzhou.PushupAlarm
mkdir -p "$OUT"
case "${1:-}" in
  build)
    xcodebuild -project "$ROOT/PushupAlarm.xcodeproj" -scheme PushupAlarm -configuration Debug \
      -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -derivedDataPath "$DD" build \
      CODE_SIGNING_ALLOWED=NO > "$OUT/build.log" 2>&1 || true
    grep -E "BUILD (SUCCEEDED|FAILED)" "$OUT/build.log" || true
    grep -E "error:" "$OUT/build.log" | sed 's/.*alarm_app\///' | sort -u | head -40 || true
    ;;
  fresh)
    xcrun simctl terminate booted $ID 2>/dev/null || true
    xcrun simctl uninstall booted $ID 2>/dev/null || true
    xcrun simctl install booted "$APP"
    ;;
  shot)
    name="$2"; delay="$3"; shift 3
    xcrun simctl terminate booted $ID 2>/dev/null || true
    xcrun simctl install booted "$APP"
    xcrun simctl launch booted $ID -debugNoAlarmKit 1 -debugLanguage "${WAKEOUT_LANG:-en}" "$@" > /dev/null
    sleep "$delay"
    xcrun simctl io booted screenshot "$OUT/$name.png" > /dev/null 2>&1
    echo "$OUT/$name.png"
    ;;
  stop)
    # ALWAYS finish with this: a copy launched with debug arguments must not
    # be left running for someone to pick up and mistake for the real app.
    xcrun simctl terminate booted $ID 2>/dev/null || true
    ;;
  snap)
    xcrun simctl io booted screenshot "$OUT/$2.png" > /dev/null 2>&1
    echo "$OUT/$2.png"
    ;;
esac
