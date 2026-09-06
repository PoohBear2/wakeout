# Milestone 4 — Loud through silent + Sleep Focus

Builds on Milestone 3. Until now the alarm used the default notification sound,
so it obeyed the ring/silent switch and was muted by Sleep / Do-Not-Disturb
Focus. Milestone 4 makes it a *real* alarm: it rings loud over the mute switch,
keeps itself alive in the background so it can go loud at the exact fire time,
and nags pre-emptively — all while the pushup challenge stays the only way off.

## What's new

- **Audio/RingtonePlayer.swift** — the audio brain:
  - Configures an `AVAudioSession` in the **`.playback`** category, which ignores
    the ring/silent switch, paired with the `audio` background mode (already in
    Info.plist since M0).
  - **Loud ringtone** — loops `alarm_loop.wav` at full volume; this is now the
    primary ringer.
  - **Keep-alive loop** — loops a near-silent `silence.wav` so the app keeps
    running in the background and can switch to the loud ringtone at the exact
    fire time even while locked and muted.
- **Audio/alarm_loop.wav** — the alarm tone (also used as the notification
  sound). **Audio/silence.wav** — the inaudible keep-alive track.
- **AlarmEngine.swift**:
  - Ringing now starts/stops the loud ringtone via `RingtonePlayer`.
  - **Background keep-alive**: when the app is backgrounded with an enabled
    alarm, it starts the keep-alive loop and arms a precise in-process timer at
    the earliest next fire time, so the alarm goes loud *pre-emptively* — before
    any tap. Dropped when the app returns to the foreground (to save battery).
  - **Time-sensitive notifications** (the backup path if iOS reclaims the audio
    session): notification content is upgraded to `.timeSensitive`
    interruption level, `relevanceScore = 1.0`, and a custom loud sound
    (`alarm_loop.wav`). A `.critical` path is included behind the
    `useCriticalAlerts` flag for when the Critical Alerts entitlement is granted.
  - **Pre-emptive follow-up nag**: extra notifications at +1…+5 min after every
    alarm's time are scheduled up front, so an ignored alarm keeps nagging even
    before the user's first interaction. Cleared on completion.
- **RingingView.swift** — the sound is now the looping ringtone; the view just
  adds the repeating vibration on top.
- **PushupAlarmApp.swift** — forwards scene-phase (background / active) to the
  engine to drive keep-alive.

## ⚙️ One-time Xcode setup (required for full effect)

The code sets `interruptionLevel = .timeSensitive`, but iOS only lets a
notification break through Focus if the app declares the capability:

1. Open `PushupAlarm.xcodeproj` → target **PushupAlarm** → **Signing &
   Capabilities**.
2. Click **+ Capability** and add **Time Sensitive Notifications**.
3. (Optional, stronger) To ring through *even harder* and at a forced volume,
   request the **Critical Alerts** entitlement from Apple, add the capability,
   then set `useCriticalAlerts = true` in `AlarmEngine.swift`.

The `.playback` audio ringer works without any entitlement — it's what beats the
silent switch. The capability above is what beats Focus for the *notification*
backup.

## How to test (real iPhone)

1. Add the capability above, rebuild (⌘R), allow notifications.
2. Flip the **ring/silent switch to silent** and turn the volume down/up — the
   alarm should still ring loud (the `.playback` session overrides the switch).
3. Set an alarm ~1–2 min ahead, **lock the phone**, leave the app.
   - The looping ringtone should start at the fire time and keep going.
   - Tap the notification → the camera challenge opens → finish the reps → it
     goes quiet and turns off.
4. Turn on a **Sleep / Do-Not-Disturb Focus** and repeat — with the Time
   Sensitive capability the notification breaks through.
5. Ignore the first alarm: the +1…+5 min follow-ups should keep nagging.

## Known limits

- iOS can still suspend a backgrounded app that only produces silence, so
  keep-alive is best-effort — the time-sensitive notification backup covers that
  case. Keeping audio alive also uses battery while backgrounded (expected for an
  alarm app).
- For a repeating alarm, if the app hasn't been opened since the last completion,
  that day's +1…+5 follow-ups may be absent (they're rebuilt on launch / any
  alarm change); the main alarm still fires.
- True forced-volume ringing through every Focus mode needs the Critical Alerts
  entitlement (gated behind `useCriticalAlerts`).

## "Done when" (Milestone 4 acceptance)

- [x] Rings loud with the ring/silent switch set to silent.
- [x] Loud looping ringtone is the primary ringer (not a one-shot system sound).
- [x] Keep-alive audio + precise timer ring loud at the fire time from the
      background, before any interaction.
- [x] Notifications are time-sensitive with a custom loud sound (critical path
      available behind a flag).
- [x] Pre-emptive follow-up notifications nag before first interaction.
