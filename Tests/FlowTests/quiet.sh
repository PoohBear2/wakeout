#!/bin/bash
# Make a SIMULATOR copy of the app truly silent, before installing it:
#   Tests/FlowTests/quiet.sh <path to PushupAlarm.app>
# The app mutes its own player in the Simulator, but iOS plays an alarm's and
# a notification's sound by itself, out of the Mac's speakers. So every sound
# file in the copy is swapped for silence of the same length and format.
# (The real files are measured, not played: see Tests/SoundTests.)
set -euo pipefail
APP="$1"
[ "$(/usr/libexec/PlistBuddy -c 'Print :DTPlatformName' "$APP/Info.plist")" = iphonesimulator ] || { echo "not a Simulator build: $APP"; exit 1; }
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
python3 - "$WORK" "$APP"/*.caf <<'PY'
import os, subprocess, sys, wave
from concurrent.futures import ThreadPoolExecutor
work, files = sys.argv[1], sys.argv[2:]
def hush(f):
    info = subprocess.run(["afinfo", f], check=True, capture_output=True, text=True).stdout
    seconds = float(info.split("estimated duration:")[1].split()[0])
    wav = os.path.join(work, os.path.basename(f) + ".wav")
    with wave.open(wav, "wb") as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(22050)
        w.writeframes(b"\0\0" * int(seconds * 22050))
    os.remove(f)
    subprocess.run(["afconvert", "-f", "caff", "-d", "ima4", wav, f], check=True, capture_output=True)
    os.remove(wav)
with ThreadPoolExecutor(4) as pool: list(pool.map(hush, files))
print(len(files), "sounds silenced")
PY
codesign --force --sign - --preserve-metadata=identifier,entitlements,flags "$APP" 2>/dev/null
codesign --verify "$APP" && echo "signed again"
