# Milestone 14 — Conversion pass

What changed, and the App Store Connect work that has to happen before shipping.

## In the app

| # | Lever | Where |
|---|-------|-------|
| 1 | 3-question onboarding quiz (wake time, snooze habit, goal) + "building your plan" page; answers pre-fill the first alarm and personalise the paywall headline | `Views/OnboardingQuiz.swift`, `OnboardingView.swift`, `SetAlarmView.swift` |
| 2 | Onboarding paywall now shows **inside onboarding, after the plan, before the 3 permission prompts** (remote-config switch to revert) | `OnboardingView.swift` |
| 3 | Rating prompt moved off the lock alarm (`freeAlarmLimit + 1`) so it never stacks on the post-alarm paywall | `CelebrationView.swift` |
| 4 | Social proof block, **empty until real reviews are put in `config.json`** | `PaywallView.swift`, `site/config.json` |
| 5 | **Intro price with a real deadline**: `pro.yearly` ($17.99) is sold only for `onboardingOfferMinutes` (default 15) after the onboarding paywall first appears, with a live countdown; afterwards `pro.yearly.standard` ($29.99) is the only yearly. Enforced in `StoreManager`, not just copy | `StoreManager.swift`, `PaywallView.swift`, `ContentView.swift` banner |
| 6 | Win-back offer: a lapsed subscriber with a StoreKit win-back offer sees it and buys with it | `StoreManager.swift`, `PaywallView.swift` |
| 7 | Remote config + stable-hash A/B experiments, no SDK (`site/config.json`, fetched each launch, cached) | `Store/RemoteConfig.swift` |
| 8 | Trial timeline (Today / Day 5 reminder / Day 7 charged) | `PaywallView.swift` |
| 9 | Outcome-led feature list; `general` context has a headline | `PaywallView.swift` |
| 10 | Exit intent on high-intent paywalls (onboarding, post-alarm, locked); dismissal count pre-selects monthly after 2 dismissals | `PaywallView.swift` |
| 11 | `secondAlarm` paywall context when a free user adds a 2nd alarm | `SetAlarmView.swift`, `ContentView.swift` |
| 12 | Lifetime plan removed from sale (existing buyers keep Pro) | `StoreManager.swift`, `PaywallView.swift` |
| — | New analytics: `onboarding_quiz_answered`, `onboarding_plan_built`, `paywall_exit_intent_shown/accepted`, `winback_offer_shown`; `paywall_seen` now carries `intro_price` + `dismissals`; experiments set user property `exp_<name>` | `Analytics.swift` |

## App Store Connect — required before release

1. **Create `com.jerryzhou.PushupAlarm.pro.yearly.standard`** in the same subscription group as the existing yearly, $29.99/yr (tier equivalent per storefront), with the **same 7-day free-trial introductory offer**. Submit it with the build. Without it the yearly card shows "—" after the intro window (by design — it never falls back to the intro price).
2. Leave `pro.yearly` at $17.99 — do **not** reprice it (existing subscribers would get a price-increase consent flow).
3. Remove `pro.lifetime` from sale (or leave it; the app no longer requests it).
4. Optional — **Win-back offer** on `pro.yearly.standard` (Subscriptions ▸ Win-back Offers), e.g. $14.99 first year. The paywall picks it up automatically on iOS 18+.
5. App Review notes: mention that the intro price is a time-limited offer enforced client-side with a persisted deadline, and that the standard price is a separate product.

## config.json (GitHub Pages)

Push `site/config.json`. Knobs: `freeAlarmLimit`, `onboardingQuizEnabled`, `onboardingPaywallBeforePermissions`, `onboardingOfferMinutes`, `paywallShowTimeline`, `paywallShowSocialProof`, `paywallOutcomeFeatures`, `exitIntentEnabled`, `dismissalsBeforeMonthlyDefault`, `socialProofHeadline`, `testimonials[]`, `urgencyLine`, `experiments{}`.

Example experiment:
```json
"experiments": {
  "intro_window": { "variants": { "15m": { "onboardingOfferMinutes": 15 }, "60m": { "onboardingOfferMinutes": 60 } } }
}
```

## Not done (needs a decision)

- **"Skip trial, pay now" toggle** — with StoreKit 2 the intro offer applies automatically, so a no-trial option means two more yearly SKUs (intro + standard, each without trial). Monthly already has no trial and serves as the pay-now path. Say the word and I'll add the SKUs.
- **Localization** — all new strings fall back to English in the other 7 languages until rows are added to `Localization.swift`.

## Update (Oct 28 2026): intro price reverted — one yearly price

Apple's **Manage Subscriptions** sheet (and the App Store listing) shows **every subscription in the group that is cleared for sale**, so the $17.99 `pro.yearly` was buyable there by anyone, long after the in-app countdown had expired. The app cannot hide a product from that sheet. Decision: **$17.99 is the one yearly price**; the $29.99 `pro.yearly.standard` is retired.

Code (done): `forSale` is `[pro.yearly, pro.monthly]`; the countdown, "INTRO · n% OFF" badge, strike-through price, intro pill and home-banner timer are gone; `RemoteConfig.onboardingOfferMinutes` is gone. `pro.yearly.standard` stays in `ProductID.subscriptions` / `.all` so anyone who already subscribed to it keeps Pro and keeps renewing. StoreKit test config updated (product removed, display names now "Wakeout Pro — Yearly/Monthly").

**App Store Connect (to do by hand):**
1. Subscriptions ▸ Pro ▸ **Pro Yearly (standard price)** ▸ *Remove from Sale*. Existing subscribers keep renewing; it disappears from the Manage Subscriptions sheet.
2. Subscriptions ▸ Pro ▸ **Pro Yearly** ▸ App Store Localization: rename the display name from "Pushup Alarm Pro — Yearly" to **"Wakeout Pro — Yearly"** (and Monthly likewise) so the sheet matches the app's name. Keep the price at $17.99 and the 7-day free trial.
3. Remove `onboardingOfferMinutes` from the remote-config document if it's set there (harmless if left).

## Update (Oct 28 2026, part 2): no trials, one price, launch-price deadline, 7-screen onboarding

- **Free trial removed everywhere** (paywall copy, trial timeline, Settings line, trial-ending notification, `isTrialEligible`/`trialDays`/`offersTrial`). The free alarms are the trial. **App Store Connect:** Subscriptions ▸ Pro ▸ Pro Yearly ▸ Subscription Prices ▸ Introductory Offers ▸ delete the 7-day free trial (and on Monthly if one exists). StoreKit test config already has none.
- **Monthly is $3.99** in the test config. **App Store Connect:** Pro Monthly ▸ Subscription Prices ▸ Plan a Price Change to $3.99 (existing monthly subscribers get Apple's consent flow — or choose "preserve current price").
- **Launch price, honestly:** ONE yearly product at $17.99. The paywall shows "Launch price — goes up to $29.99 / yr after Dec 1" from `launchPriceEndsAt` / `launchPriceNext` in `site/config.json` (app defaults match). **App Store Connect:** Pro Yearly ▸ Subscription Prices ▸ Plan a Price Change → $29.99 effective Dec 1 2026 with **"preserve current price for existing subscribers"** checked. If you don't schedule it, set `launchPriceEndsAt` to `""` in config.json — the copy must be true. Push `site/` so GitHub Pages serves the new config.
- **Social proof block removed** (no reviews yet). `testimonials` / `socialProofHeadline` / `paywallShowSocialProof` / `paywallShowTimeline` config keys are gone.
- **Onboarding is 7 screens** (was 13): demo video → one concept page → 3 quiz → plan → paywall sheet → one permissions page (alarms, camera, notifications prompted back to back on "Set up & finish"). Cut: both old concept pages (merged), "You're all in", "It keeps score", the free-alarms page. The deal now lives on the onboarding paywall as a "Try my 2 free alarms first" button (logged as `paywall_dismissed` with `reason: free_first`).
