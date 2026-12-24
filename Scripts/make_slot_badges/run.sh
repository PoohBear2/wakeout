#!/bin/bash
# Redraw the slot machine pictures: the hunt's badge, and the stand-in for
# the live machine.
#   Scripts/make_slot_badges/run.sh            into the asset catalogue
#   Scripts/make_slot_badges/run.sh <folder>   …or into a folder, to look first
set -euo pipefail
cd "$(dirname "$0")/../.."
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK:?}"' EXIT
grep -n "^enum Season" PushupAlarm/Seasons/Season.swift >/dev/null
# The scene only needs to know the looks' names.
python3 - "$WORK" <<'PY'
import re, sys
s = open("PushupAlarm/Seasons/Season.swift").read()
body = s[s.index("enum Season"):]
names = re.findall(r"^\s*case ([\w, ]+)$", body[:body.index("var ")], re.M)
open(sys.argv[1] + "/Season.swift", "w").write("enum Season: String, CaseIterable { case " + ", ".join(names) + " }\n")
PY
xcrun --sdk macosx swiftc -O -parse-as-library -target arm64-apple-macos14.0 -o "$WORK/badges" "$WORK/Season.swift" \
  Scripts/make_slot_badges/main.swift PushupAlarm/Hunt/HuntItem.swift PushupAlarm/Hunt/HuntArt.swift PushupAlarm/Hunt/SlotMachineScene.swift
if [ $# -gt 0 ]; then mkdir -p "$1"; "$WORK/badges" "$1"; exit; fi
"$WORK/badges" "$WORK"
for kind in Slot SlotStill; do
  A="PushupAlarm/Assets.xcassets/$kind"; mkdir -p "$A"
  printf '{\n  "info" : { "author" : "xcode", "version" : 1 },\n  "properties" : { "provides-namespace" : true }\n}\n' > "$A/Contents.json"
  for f in "$WORK/$kind"/*.heic; do
    name="$(basename "$f" .heic)"; mkdir -p "$A/$name.imageset"; cp "$f" "$A/$name.imageset/"
    printf '{\n  "images" : [ { "filename" : "%s.heic", "idiom" : "universal" } ],\n  "info" : { "author" : "xcode", "version" : 1 }\n}\n' "$name" > "$A/$name.imageset/Contents.json"
  done
done
echo "slot machine pictures redrawn"
