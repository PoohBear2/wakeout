#!/bin/bash
# The rules that decide whether an alarm owes a ring (RingLedger): a
# finished ring stays finished, and the next ring of the same alarm always
# rings — however soon after. Also: when the lock-screen handoff note may be
# discarded (RingTakeover), and the volume lock's arithmetic (VolumeLockPolicy).
#   Tests/EngineTests/run.sh            # full run
#   Tests/EngineTests/run.sh verbose    # print every check
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
WORK="${TMPDIR:-/tmp}/wakeout-engine-tests"
rm -rf "$WORK"; mkdir -p "$WORK"
swiftc -O -o "$WORK/engine-tests" \
  "$ROOT/PushupAlarm/Engine/RingLedger.swift" \
  "$ROOT/PushupAlarm/Audio/VolumeLockPolicy.swift" \
  "$ROOT/Tests/EngineTests/main.swift"
"$WORK/engine-tests" "$@"
