# Milestone 7 — Launch-ready & sticky

Builds on Milestone 6. A batch of polish + retention features that get the app
ready to ship and give people reasons to keep it. All of this is code-only (no
new Xcode targets or backend).

## What's new

### Launch-readiness
- **App icon** — a real 1024px icon (alarm + energy bolt) wired into
  `Assets.xcassets/AppIcon.appiconset`.
- **Onboarding (Views/OnboardingView.swift)** — a 3-page first-launch flow that
  explains the concept and then requests **notifications + camera in context**
  (asking right after the "here's why" screen converts far better than a cold
  launch prompt). A persisted `onboarded.v1` flag shows it once.
- **Emergency grace backstop** — on the ringing challenge, after 60 seconds an
  "I can't do this right now" button appears. It asks for confirmation, then
  turns the alarm off **without** logging a completion — so it counts as missed
  and breaks the streak. This makes sure a user with bad lighting / an injury is
  never truly locked out (also an App Review requirement).

### Retention
- **Celebration screen (Views/CelebrationView.swift)** — the instant the pushups
  are done, the alarm cover swaps to a win screen (reps, streak, total) before
  returning to the list. Turns the hardest moment of the morning into a reward.
- **Shareable streak card (ShareCard.swift)** — a rendered image (via
  `ImageRenderer`) with your streak + total, offered through the system share
  sheet from both the celebration screen and a Share button in Stats.
- **Streak-protection nudge** — an evening (8pm) local notification: "You're on
  an N-day streak — make sure tomorrow's alarm is set."

## What changed
- **Engine/AlarmEngine.swift** — completion now hands off to the celebration
  (`completion` + `finishCelebration()`); added `graceExit(for:)` and the streak
  nudge; the nudge is re-armed whenever notifications are rescheduled.
- **Views/RingingView.swift** — swaps between the challenge, the grace button, and
  the celebration screen.
- **ContentView.swift** — presents onboarding on first launch.
- **Views/StatsView.swift** — Share button in the toolbar.

## What's intentionally deferred (needs more than code)
- **Home-screen / Lock Screen widget** — needs a separate Widget Extension target
  added in Xcode (can't be done via the synchronized folder).
- **Friend accountability / leaderboards** — needs a backend + accounts.
- **Apple Health logging** — needs the HealthKit capability + App Review notes.
- **More exercise types (squats, plank, etc.)** — deserves its own milestone.
- **Free-trial intro offer on the yearly plan** — needs App Store Connect setup;
  quick to add when you are ready.

## How to test
1. Rebuild (⌘R). On a fresh install, onboarding appears; step through and allow
   notifications + camera.
2. Check the app icon on the Home Screen.
3. Finish a pushup alarm → the **celebration** screen appears with your streak;
   tap **Share** to see the card. Tap **Done** to return.
4. Let an alarm ring and wait ~60s without finishing → the **"I can't do this
   right now"** button appears; confirming turns it off and breaks the streak.
5. Stats → the Share icon (top-left) shares your card.

## "Done when" (Milestone 7 acceptance)
- [x] App has a real icon.
- [x] First-launch onboarding requests notifications + camera in context.
- [x] Completing an alarm shows a celebration with the streak.
- [x] A shareable streak card from celebration and Stats.
- [x] Evening streak-protection notification.
- [x] An emergency exit so users are never locked out (breaks the streak).
