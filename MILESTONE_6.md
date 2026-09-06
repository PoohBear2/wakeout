# Milestone 6 — Paywall (StoreKit) 💰

Builds on Milestone 5. The app now has a real paywall using **StoreKit 2**, with
two products that unlock the same **Pro** entitlement:

- **Lifetime — $9.99** (non-consumable, the "Founder's price" hero), and
- **Yearly — $4.99/yr** (auto-renewable subscription).

A user is Pro if they own the lifetime **or** have an active subscription.

## What's free vs. Pro

This is the gate — all of it lives in one place (`StoreManager`) so it's easy to
change:

| | Free | Pro |
|---|---|---|
| Alarms | **1** | Unlimited |
| Sounds | **Classic** only | All 6 |
| Stats screen | — (paywall) | Full |
| Pushup dismiss, loud ring, reliability | ✅ | ✅ |

The core alarm stays fully functional for free (one alarm, any difficulty,
reliable loud ring) — we gate *breadth and insight*, never *trust*. Existing
alarms are never deleted; free users just can't add a 2nd one until they upgrade.

## What's new

- **Store/StoreManager.swift** — StoreKit 2 manager: loads products, purchases,
  restores, listens for transaction updates, and derives `isPro` from
  `Transaction.currentEntitlements`. Also holds the gating rules
  (`freeAlarmLimit`, `isSoundLocked`, `canAddAlarm`).
- **Store/PaywallView.swift** — the paywall: lifetime hero + yearly option,
  feature list, purchase + restore, and the required auto-renew / terms fine
  print. Prices come from StoreKit (`displayPrice`).
- **PushupAlarm.storekit** — a StoreKit configuration file so you can test
  purchases in Xcode **without** App Store Connect (see setup below).
- **ContentView.swift** — an "Upgrade" (crown) button for free users; the `+`
  and Stats buttons present the paywall when gated.
- **SetAlarmView.swift** — non-Classic sounds show a **Pro** lock; tapping one
  opens the paywall.
- **PushupAlarmApp.swift** — injects `StoreManager` and starts it at launch.

## ⚙️ Setup

### To test right now (no App Store Connect needed)
1. Open `PushupAlarm.xcodeproj`.
2. **Product → Scheme → Edit Scheme… → Run → Options → StoreKit Configuration**,
   and choose **PushupAlarm.storekit**.
3. Run. The paywall will show the $9.99 / $4.99 products; buying them (test
   purchases, no real money) flips the app to Pro. Use **Debug → StoreKit →
   Manage Transactions** to clear test purchases and re-test the free state.

### To ship for real
1. In **App Store Connect**, create the two in-app purchases with the exact IDs:
   - `com.jerryzhou.PushupAlarm.pro.lifetime` (Non-Consumable, $9.99)
   - `com.jerryzhou.PushupAlarm.pro.yearly` (Auto-Renewable, $4.99/yr, in a
     subscription group)
2. Add the **In-App Purchase** capability to the target if it isn't there.
3. Enroll in the **Small Business Program** (15% fee instead of 30%).
4. For release builds, the `.storekit` file is ignored — real products load from
   App Store Connect. (Leave the scheme's StoreKit config set only for testing,
   or clear it before archiving.)

## How to test

1. Free state: fresh install → you can add **one** alarm; the `+` then opens the
   paywall. Only **Classic** is selectable in Sound; others show **Pro**. The
   chart icon opens the paywall.
2. Buy the **Lifetime** (or Yearly) in the paywall → it dismisses, the crown
   disappears, and unlimited alarms / all sounds / Stats are unlocked.
3. **Restore Purchases** re-unlocks after deleting/reinstalling (same Apple ID).

## Notes / limits

- Prices are set in App Store Connect (and the `.storekit` file for testing) —
  the "$9.99 → $19.99 → $29.99" Founder's ramp is something you raise there over
  time; the app just shows whatever `displayPrice` comes back.
- The gate is deliberately centralized in `StoreManager`; tell me if you want a
  different split (e.g. 2 free alarms, or Stats free).

## "Done when" (Milestone 6 acceptance)

- [x] Paywall with a $9.99 lifetime and a $4.99/yr subscription.
- [x] Purchasing unlocks Pro; Restore works; entitlement survives relaunch.
- [x] Free tier: 1 alarm, Classic sound, Stats gated.
- [x] Testable locally via a StoreKit configuration file.

## Next: Milestone 7 (ideas)

App icon + onboarding, snooze/grace, or an intro free-trial offer on the yearly
plan.
