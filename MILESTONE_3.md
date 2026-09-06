# Milestone 3 — Pushups are the only way to dismiss

The detector and the alarm are now connected. A ringing alarm can only be turned
off by completing the pushups.

## What changed

- **RingingView** is now the pushup challenge (camera + counter), configured
  with the alarm's rep count and difficulty. There is **no Dismiss button** —
  finishing the reps is the only exit. A system tone + vibration repeat while
  it's up.
- **AlarmEngine**:
  - When an alarm fires, it's marked **unsatisfied** (persisted). Completing the
    pushups is the only thing that clears it.
  - On launch, if an alarm was left unsatisfied (e.g. you force-quit mid-alarm),
    the challenge is **re-presented** — you can't escape by killing the app.
  - A **reloop** burst of notifications (every 30s, up to ~10 min) is armed when
    the alarm is engaged, so if you leave the app it keeps re-opening to the
    challenge. Cleared the moment you finish.
  - A **one-off alarm turns itself off** once completed (fixes the "stays
    active" issue); repeating alarms stay on for next time.
- **PushupChallengeView** gains an alarm mode (`showsClose: false`): no close
  button, and **leaving the app mid-set resets your rep progress** so you can't
  background-and-return to cheat.
- **PushupDetector** start/resume is now idempotent (safe to stop on background
  and restart on return).

## How to test

1. Rebuild (⌘R) and run on your iPhone.
2. Set an alarm ~1 min ahead, lock the phone. When it fires, tap it → the
   **camera challenge** opens (not a Dismiss button).
3. Do the pushups → at the target it turns off and returns to the list. A
   one-off alarm you used should now show as **off**.
4. Try to cheat:
   - Tap the notification, then immediately swipe out of the app. → Within ~30s
     it should re-open you to the challenge.
   - Start some reps, background the app, come back. → Your progress should be
     reset to 0.
   - Force-quit the app while it's ringing, reopen it. → The challenge should
     come back on launch.

## Known limits (by design — Milestone 4 territory)

- Still uses the **default notification sound** and won't beat silent / Sleep
  Focus. The loud, mute-bypassing ringing (keep-alive audio + time-sensitive /
  critical alerts) is Milestone 4.
- The reloop nag starts once you've **engaged** the alarm at least once (tapped
  it or had the app open). Pre-emptive nagging before first interaction is part
  of the M4 notification-queue work.

## Next: Milestone 4

Make it ring loud through silent + Sleep mode: keep-alive background audio as
the primary ringer, time-sensitive notifications as backup.
