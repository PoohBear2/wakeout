#!/bin/bash
# Redraw the app logo from the app's own mascot code.
#   Scripts/make_app_icon/run.sh            into the asset catalogue
#   Scripts/make_app_icon/run.sh <folder>   …or into a folder, to look first
set -euo pipefail
cd "$(dirname "$0")/../.."
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
for f in Views/Mascot Views/MascotOutfits Seasons/Season; do cp "PushupAlarm/$f.swift" "$WORK/"; done
cp Tests/DetectionTests/Stubs.swift Scripts/make_app_icon/main.swift "$WORK/"
# Only the drawing is needed: leave out what older Mac toolchains don't know.
python3 - "$WORK" <<'PY'
import sys, re
d = sys.argv[1] + "/"
s = open(d + "Mascot.swift").read()
i = s.index("        .onChange(of: mood) { old, new in"); j = s.index("        .accessibilityHidden(true)", i)
s = s[:i] + s[j:]; s = s.split("#Preview")[0]
open(d + "Mascot.swift", "w").write(s)
s = open(d + "Stubs.swift").read()
if "enum SoundCategory" not in s:
    s += "\nenum SoundCategory { case lunarNewYear, winter, newYear, christmas, valentines, easter, spring, halloween, autumn, summer }\n"
if "enum AppSettings" not in s:
    s += "enum AppSettings { static let onboarded = \"onboarded.v1\" }\n"
open(d + "Stubs.swift", "w").write(s)
for f in ("Mascot", "MascotOutfits", "Season"):
    s = open(d + f + ".swift").read(); open(d + f + ".swift", "w").write(s.replace("nonisolated(unsafe) ", ""))
PY
swiftc -parse-as-library -D DEBUG -o "$WORK/logo" "$WORK"/*.swift
if [ $# -gt 0 ]; then mkdir -p "$1"; "$WORK/logo" "$1"; exit; fi
"$WORK/logo" "$WORK"
A=PushupAlarm/Assets.xcassets
cp "$WORK/icon-1024.png" "$WORK/icon-1024-dark.png" "$WORK/icon-1024-tinted.png" "$A/AppIcon.appiconset/"
cp "$WORK/icon-1024.png" "$A/AppLogo.imageset/icon-1024.png"
cp "$WORK/icon-1024-dark.png" "$A/AppLogo.imageset/icon-1024-dark.png"
echo "logo redrawn"
