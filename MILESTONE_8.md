# Milestone 8 — Settings, snooze, reminders & polish

Builds on Milestone 7. The code-only batch of remaining work: a Settings screen,
snooze, a bedtime reminder, a free-trial offer, plus two bits of UI polish.

## What's new / changed

- **Cleanup** — removed the temporary Milestone-2 "test detector" toolbar button.
- **Bigger on/off toggles** — the per-alarm switch is scaled up (~1.35×) with more
  vertical room and tap area, so it's easier to hit.
- **AppSettings.swift** — one place for the user-tunable settings keys + defaults.
- **Views/SettingsView.swift** — a gear icon opens Settings: subscription status
  (upgrade / restore / manage), snooze options, reminders, and about/version.
- **Snooze** (opt-in, off by default) — when enabled in Settings, a **Snooze N min**
  button appears on the ringing screen. Snoozing delays the alarm (re-fires after
  the interval) but you *still* have to do the pushups to turn it off. Capped per
  day by "Max snoozes".
- **Bedtime reminder** — an optional daily notification at a time you pick, to nudge
  you to bed. The streak reminder is now toggleable too.
- **Free trial** — the yearly plan now offers a **7-day free trial** (added to the
  `.storekit` config); the paywall shows a "FREE TRIAL" badge and a "Start Free
  Trial" button when an intro offer is present.

## What changed under the hood
- **AlarmEngine.swift** — `snooze(_:)` + per-day snooze cap; `scheduleBedtime()`
  and a settings-aware `scheduleStreakNudge()`, both driven by `applySettings()`;
  registers setting defaults at launch.
- **RingingView.swift** — adds the Snooze button above the emergency grace button.
- **ContentView.swift** — Settings entry, no more test button, bigger toggle.
- **Store/PaywallView.swift** + **PushupAlarm.storekit** — the free-trial offer.

## Still remaining (needs more than code — not in this milestone)
- **Home/Lock Screen widget** — needs a **Widget Extension target** added in Xcode
  (+ an App Group to share data). I can write all the widget code and give you
  exact click-by-click steps; it just can't live in the app's synced folder.
- **Apple Health logging** — needs the **HealthKit capability** + a usage string.
- **More exercise types** (squats, plank) — a detector milestone of its own.
- **Friend accountability / leaderboards** — needs a **backend + accounts**; a real
  separate project.

## How to test
1. Rebuild. The extra toolbar test button is gone; there's a **gear** icon.
2. Toggles on the alarm list are noticeably bigger.
3. Settings → turn on **Allow snooze**; when an alarm rings you'll see **Snooze**.
4. Settings → **Bedtime reminder** on, pick a time → a nightly reminder is set.
5. Paywall (via Upgrade) shows the **FREE TRIAL** badge on Yearly once the
   `.storekit` config (or App Store Connect) has the intro offer.

## "Done when" (Milestone 8 acceptance)
- [x] Settings screen (subscription, snooze, reminders, about).
- [x] Snooze works and is capped; off by default.
- [x] Bedtime + streak reminders, toggleable.
- [x] Bigger alarm toggles; test button removed.
- [x] Free-trial offer shown on the paywall.
