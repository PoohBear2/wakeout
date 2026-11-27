#!/bin/bash
# Build for the simulator, (re)install, launch with the given arguments and
# save a screenshot after a delay.
#   Scripts/sim.sh build
#   Scripts/sim.sh shot <name> <delay-seconds> [launch args…]
#   Scripts/sim.sh fresh            # wipe the app's data (uninstall + install)
#   Scripts/sim.sh stop             # terminate the app (always do this when done)
# WAKEOUT_SIM picks the simulator (a UDID or name; default: the booted one),
# e.g. WAKEOUT_SIM="iPad (A16)" Scripts/sim.sh shot home 3 -onboarded.v1 YES
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DD="${WAKEOUT_DD:-/tmp/wakeout-dd}"
OUT="${WAKEOUT_SHOTS:-/tmp/wakeout-shots}"
APP="$DD/Build/Products/Debug-iphonesimulator/PushupAlarm.app"
ID=com.jerryzhou.PushupAlarm
SIM="${WAKEOUT_SIM:-booted}"
mkdir -p "$OUT"
case "${1:-}" in
  build)
    xcodebuild -project "$ROOT/PushupAlarm.xcodeproj" -scheme PushupAlarm -configuration Debug \
      -destination 'generic/platform=iOS Simulator' ONLY_ACTIVE_ARCH=YES ARCHS=arm64 -derivedDataPath "$DD" build \
      CODE_SIGNING_ALLOWED=NO > "$OUT/build.log" 2>&1 || true
    grep -E "BUILD (SUCCEEDED|FAILED)" "$OUT/build.log" || true
    grep -E "error:" "$OUT/build.log" | sed 's/.*alarm_app\///' | sort -u | head -40 || true
    ;;
  fresh)
    xcrun simctl terminate "$SIM" $ID 2>/dev/null || true
    xcrun simctl uninstall "$SIM" $ID 2>/dev/null || true
    xcrun simctl install "$SIM" "$APP"
    ;;
  shot)
    name="$2"; delay="$3"; shift 3
    xcrun simctl terminate "$SIM" $ID 2>/dev/null || true
    xcrun simctl install "$SIM" "$APP"
    xcrun simctl launch "$SIM" $ID -debugNoAlarmKit 1 -debugLanguage "${WAKEOUT_LANG:-en}" "$@" > /dev/null
    sleep "$delay"
    xcrun simctl io "$SIM" screenshot "$OUT/$name.png" > /dev/null 2>&1
    echo "$OUT/$name.png"
    ;;
  stop)
    # ALWAYS finish with this: a copy launched with debug arguments must not
    # be left running for someone to pick up and mistake for the real app.
    xcrun simctl terminate "$SIM" $ID 2>/dev/null || true
    ;;
  snap)
    xcrun simctl io "$SIM" screenshot "$OUT/$2.png" > /dev/null 2>&1
    echo "$OUT/$2.png"
    ;;
esac
