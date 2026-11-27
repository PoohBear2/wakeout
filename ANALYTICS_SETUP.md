# Conversion funnel — setup (Milestone 13)

> **Superseded (Oct 28 2026): Wakeout has NO free trial and no free tier.**
> The trial and free-alarm pieces described below were removed from the app.
> Do not create an introductory offer in App Store Connect.

What's in the code now (no setup needed):

* **7-day free trial on Yearly.** The paywall reads the introductory offer
  from StoreKit and shows "Start 7-Day Free Trial" only to eligible Apple IDs.
  `PushupAlarm.storekit` already has the offer for the simulator/Xcode.
* **Two free alarms, made visible.** Onboarding page ("Your first 2 alarms are free"),
  a countdown banner on the alarm list (2 free → 1 left → used), a line on
  each celebration screen ("1 free alarm left" / "That was your last free alarm"), and the
  paywall copy adapts to the moment: after onboarding, right after the free
  alarm's celebration, or when the app is locked.
* **Trial reminder notification** 2 days before the trial converts.
* **Funnel events** (`Analytics.swift`): app_open, onboarding_completed,
  first_alarm_set, alarm_rang, first_alarm_completed, paywall_seen(context),
  paywall_dismissed, trial_started, purchase_completed, free_alarm_spent.
  In DEBUG they print to the console (📊) even with nothing installed.

## 1. App Store Connect — no introductory offer

My Apps ▸ Wakeout ▸ Subscriptions ▸ Pro ▸ **Pro Yearly** / **Pro Monthly** ▸
Subscription Prices ▸ Introductory Offers must be **empty**. Delete any offer
found there.

**Lifetime:** the paywall also sells `com.jerryzhou.PushupAlarm.pro.lifetime`
again (third card, "Pay once · yours forever"). In App Store Connect ▸
In-App Purchases ▸ Pro Lifetime: set its price (the test config uses $99.99,
2.5× the $39.99 yearly) and make sure it's "Ready to Submit"/approved. Take it off sale
there any time — the card disappears on its own, no app update needed.

## 2. Firebase Analytics (free) — D1/D7 retention + funnel

1. console.firebase.google.com ▸ Add project ▸ add an iOS app with bundle id
   `com.jerryzhou.PushupAlarm` ▸ download **GoogleService-Info.plist** ▸ drag it
   into the `PushupAlarm` folder in Xcode (target: PushupAlarm).
2. Xcode ▸ File ▸ Add Package Dependencies… ▸
   `https://github.com/firebase/firebase-ios-sdk` ▸ add products
   **FirebaseAnalytics** (and **FirebaseCore**) to the PushupAlarm target.
3. Build. `Analytics.configure()` finds the plist and starts logging.

Where to look after ~2 weeks:
* **Retention** card on the Analytics dashboard → D1 / D7 (target D7 ≥ 30%).
* **Events** → the funnel: `onboarding_completed` → `first_alarm_set` →
  `first_alarm_completed` → `paywall_seen` → `trial_started`.
  Whichever step drops hardest is the next thing to fix.
* `paywall_seen` has a `context` parameter (onboarding / postAlarm / locked /
  general) — compare which moment leads to `trial_started`.

## 3. RevenueCat (free under $2.5k/mo) — trial→paid, churn, MRR

1. app.revenuecat.com ▸ new project ▸ add the App Store app (needs your
   App Store Connect **In-App Purchase Key**, created in Users and Access ▸
   Integrations ▸ In-App Purchase).
2. Add the three products (yearly, monthly, legacy lifetime) under Products.
3. Copy the **public Apple API key** (`appl_…`) into
   `Analytics.revenueCatAPIKey` in `PushupAlarm/Store/Analytics.swift`.
4. Xcode ▸ File ▸ Add Package Dependencies… ▸
   `https://github.com/RevenueCat/purchases-ios-spm` ▸ product **RevenueCat**.

The SDK runs in *observer mode*: StoreKit 2 still does the purchases
(nothing in `StoreManager` changes); RevenueCat just records them. Charts ▸
**Trial conversion**, **Churn**, **MRR**.

## 4. Read the numbers (2 weeks after shipping)

| Number | Where | Healthy |
|---|---|---|
| Install → onboarding done | Firebase events | > 80% |
| Onboarding → first alarm set | Firebase events | > 60% |
| First alarm set → completed | Firebase events | > 50% |
| D7 retention | Firebase Retention | ≥ 30% |
| Paywall seen → trial started | Firebase / RevenueCat | 5–10% |
| Trial → paid | RevenueCat | 30–50% |

If `first_alarm_completed` is low, the alarm isn't sticking — fix the product
before the paywall. If it's fine but `trial_started` is low, iterate on the
paywall (copy, price, which context converts).
