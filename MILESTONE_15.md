# Milestone 15 — Seasons, sound library, bubbly UI

**Goal:** make Wakeout feel fun and seasonal (Alarmy-style richness, our own look).

## What changed

### Seasonal engine (`PushupAlarm/Seasons/`)
- `Season.swift` — resolves today's date to a season with priority:
  Lunar New Year (7 days before → 15 days after; table-driven 2025–2040) →
  New Year (Jan 1–7) → Valentine's (Feb 7–14) → Easter (10 days before → 1 day after;
  computed) → Halloween (Oct) → Christmas (Nov–Dec) → Winter / Spring / Summer / Autumn.
  Each season owns an emoji, a localized title + tagline, two accent colours (gradient),
  light/dark backdrop colours, a particle style and the sound shelves it surfaces.
- `SeasonalBackdrop.swift` — the animated wallpaper. `TimelineView` + `Canvas`, ~32
  particles, pure function of time (no per-frame state), everything hand-drawn (no emoji)
  and everything moving, opacity capped ≈ 0.65 so it stays behind text. Snowflakes
  (six-armed dendrites), cherry petals, autumn leaves, pastel eggs, pulsing hearts, summer
  bubbles, New Year fireworks + confetti, Halloween (realistic drifting moon with craters and
  maria, sheet ghosts fading in/out, flapping bats), Lunar New Year (glowing paper sky
  lanterns rising, with flame, seams and depth). Honors Reduce Motion.
  `subtle: true` for busy screens; `transparent: true` layers particles over the camera on
  the pushup challenge screen.
- **Settings → Theme → Season**: "Follow the calendar" or pin any season to preview it
  (`Season.overrideKey`).

### Sound library (`Models/AlarmSound.swift`, `Audio/*.mp3`)
- `SoundCategory`: Currently using · Trending · Default · Loud · Classic · Nature ·
  Cheerful · Calm · Motivation · Memes & Fun · Religious + seasonal shelves (Christmas,
  New Year, Halloween, Lunar New Year, Valentine's, Easter, Spring, Summer, Autumn,
  Winter) + My own. `SoundCategory.visible(for:)` orders shelves per season
  (Christmas/New Year right after Trending in Dec; Halloween in Oct; etc.).
- 95 new sounds rendered by `Scripts/make_sounds.py` through the **GeneralUser GS SoundFont**
  (`Scripts/GeneralUser-GS.sf2`, 32 MB, gitignored — re-download from
  github.com/mrbumpy409/GeneralUser-GS; licence allows commercial use): real sampled grand
  piano, church bells, pipe organ, choir, brass, strings, harp, music box, ukulele, drum kits,
  plus its recordings of dogs, birds, rain, thunder, sea, stream, wind chimes, siren, heartbeat,
  laughing, scream, applause, door creaks, horse gallop, explosions. **IMA4 CAF, 32 kHz mono,
  ~22 MB total** — one format for every channel: gapless looping in AVAudioPlayer (MP3 has
  encoder padding and always hiccups at the seam), accepted by AlarmKit's lock-screen alert
  and by local notifications. Each song is rendered as a seamless loop: the ring-out past the
  musical end is folded under the first beats, so it rolls straight into the next pass.
  The original six tones were converted to .caf too.
  Still synthesized (no sampled source available offline): rooster_riot, cat_concert, crickets.
  Needs `pip install --no-deps tinysoundfont` + ffmpeg with libmp3lame. Public-domain melodies only: Jingle Bells, We Wish You…, Deck the Halls,
  Silent Night, O Christmas Tree, Joy to the World, Auld Lang Syne, Amazing Grace,
  Ode to Joy, Greensleeves, Jasmine Flower (Mo Li Hua), Grieg's Mountain King, Chopin's
  Funeral March, the Reveille bugle call. Everything else is original.
  **Not included on purpose:** licensed recordings Alarmy ships (Last Christmas, All I
  Want for Christmas Is You, Jingle Bell Rock, Feliz Navidad, Santa Claus Is Coming to
  Town…) — those need a music licence. Users can import their own via **My own**.
- "My own": `.fileImporter` → copied into Application Support/CustomSounds; ids are
  `custom:<file>`; `RingtonePlayer` falls back to that folder for playback. Long-press
  a custom row to delete it.
- Trending = the season's headliners + evergreen favourites (`AlarmSound.trendingIDs`).
- The original 6 (Classic, Radar, Chimes, Beacon, Pulse, Sonar) stay on the Default
  shelf; Classic is still the free-tier sound. Pro gating is unchanged.

### UI
- `Theme.swift`: `bubbleCard()`, `BubbleButtonStyle`, `EmojiChip`, `PlayingBars`.
- **Home** (`ContentView`): seasonal wallpaper, greeting card (time-of-day hello,
  season tagline, live "Rings in 7h 12m"), alarm cards with day dots + big time +
  emoji label + sound-shelf emoji, round "+" button, bubbly bedtime strip and empty state.
  All gating / paywall / permission logic untouched; toolbar keeps workout + "•••".
- **Set Alarm** (`SetAlarmView`): cards for Time, Repeat (day bubbles + Every day /
  Weekdays / Weekends), Challenge (tier pills + big ± reps), Sound (play button + name +
  shelf → picker), Label (text + emoji quick-picks; the season's emoji is first).
  `Alarm.label` added (decodes as "" for old alarms).
- **Sound picker** (`SoundPickerView`): emoji shelf chips, radio rows with bouncing
  bars while previewing, PRO pills, big Select button, "+♪" import bubble.

### Localization
65 new keys in all 8 languages (`Scripts/check_localization.py` → 0 missing, 0 dups).
The 29 orphans it still reports are older paywall copy that predates this milestone.

## To regenerate sounds
```
python3 Scripts/make_sounds.py Scripts/GeneralUser-GS.sf2                                   # all
python3 Scripts/make_sounds.py Scripts/GeneralUser-GS.sf2 PushupAlarm/Audio jingle_bells ode_to_joy  # some
```

## Ringing — the user's sound on every channel (added after review)

| Channel | When | Sound |
|---|---|---|
| In-app ringer (`RingtonePlayer`) | app in front / challenge up | the alarm's sound, `numberOfLoops = -1` (loops until the reps are done) |
| AlarmKit alert (full-screen, lock screen) | locked / screen off / app killed | **now** `.named("<sound>.mp3")` — the user's pick, looped by the system. Imports → system alarm sound (not in bundle) |
| Notification volley (time-sensitive) | unlocked, app not in front | **now** the bundled .caf directly; imported songs get a ≤ 29 s CAF exported into `Library/Sounds` by `NotificationSoundExporter` |

The scheduler persists the sound id in its `Registration` (like `calm`), so re-arms that run in
a background intent launch still know it; the registration fingerprint is now `c8` and embeds
the sound id, so changing an alarm's sound re-registers it on the next sync.

### Gentle wake-up (per alarm)
`Alarm.gentleWakeSeconds` (0 = off; 30 s / 1 / 2 / 5 min in the editor). `RingtonePlayer`
starts near-silent and a quarter-second timer nudges the player along `RingVolume.level`, a
curve that is even in decibels (so the ring keeps audibly growing for the whole ramp, instead
of being at half volume a few seconds in); the ramp is measured from the
first start, so the 2-second watchdog restarts resume mid-ramp rather than dropping back to
quiet. Only the in-app ringer can fade — AlarmKit's lock-screen alert always rings at full
system alarm volume (the editor says so).

### Preview latency
The sound picker keeps the audio session active for as long as it is open
(`RingtonePlayer.beginPreviewSession/endPreviewSession`); re-activating it on every tap was
a ~200 ms delay before each preview. Previews loop, so the seam is audible while choosing.
