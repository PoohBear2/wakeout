# Milestone 11 — On-device AI (Apple Foundation Models)

Two features powered by Apple's **on-device** LLM (the `FoundationModels`
framework). Everything runs on the phone — no servers, no data leaves the device.

## Requirements
Foundation Models needs **iOS 26** on an **Apple-Intelligence-capable iPhone**
with Apple Intelligence turned on. The app still targets iOS 16 — all AI code is
guarded with `#if canImport(FoundationModels)` + `if #available(iOS 26.0, *)`, so
on older systems/devices the AI Coach shows a friendly "unavailable" screen and
notifications use a large curated affirmation set instead.

## 1. AI Coach (ask anything)
- **AI/AICoachView.swift** — a chat screen (sparkles icon in the top bar). Ask
  about fitness, form, motivation, nutrition basics — or anything. Answers are
  generated on-device by a `LanguageModelSession` with a friendly-coach system
  prompt that keeps a positive tone and defers medical questions to professionals.
- When the model isn't available, it explains why instead of failing.

## 2. AI-generated notification affirmations
- **AI/Intelligence.swift** — wraps the model; generates short, uplifting
  affirmations.
- **AI/AffirmationProvider.swift** — keeps a pool of AI-generated affirmations
  (topped up in the background) plus ~40 curated fallbacks. Every notification —
  the alarm, the streak reminder, the bedtime reminder — now pulls a **fresh,
  different** affirmation for its body.
- **AlarmEngine** — notification bodies now come from `AffirmationProvider`, and
  the pool is replenished when the app becomes active and after (re)scheduling.

Because a scheduled notification's text must be set when it's created (no code
runs at fire time), affirmations are generated in advance and baked in — so each
one is unique and, on supported devices, AI-written.

## Notes
- All Foundation Models calls are isolated in `Intelligence.swift` /
  `AICoachView.swift`, so if an API signature differs on your Xcode, that's the
  only place to adjust.
- No new capability or entitlement is required. Nothing is sent off device.
- Build on a real iOS 26 device with Apple Intelligence enabled to see the AI
  paths; the Simulator and older devices exercise the fallbacks.

## "Done when"
- [x] An AI Coach chat screen (on-device), with a graceful unavailable state.
- [x] Every notification shows a different, uplifting affirmation.
- [x] AI-generated affirmations on supported devices; curated set otherwise.
