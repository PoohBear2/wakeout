#!/bin/bash
# The challenge's feedback sounds, measured from their samples. Silent.
#   Tests/SoundTests/effects.sh [folder to leave them in as WAVs]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
WORK="$(mktemp -d)"
swiftc -O -o "$WORK/effects" "$ROOT/PushupAlarm/Audio/EffectTones.swift" "$ROOT/Tests/SoundTests/effects/main.swift"
"$WORK/effects" "$@"
