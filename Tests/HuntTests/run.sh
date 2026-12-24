#!/bin/bash
# The item hunt: the draw, and the recogniser on real photos.
#   Tests/HuntTests/run.sh                 the draw only
#   Tests/HuntTests/run.sh <folder>        …and every photo in a folder
set -e
cd "$(dirname "$0")/../.."
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT
swiftc -O -swift-version 5 \
  PushupAlarm/Hunt/HuntItem.swift PushupAlarm/Hunt/ItemRecognizer.swift \
  Tests/DetectionTests/Stubs.swift Tests/HuntTests/main.swift \
  -o "$OUT/hunttests"
"$OUT/hunttests" "$@"
