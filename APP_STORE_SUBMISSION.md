# App Store submission kit — Pushup Alarm

THE single source of truth for submission (the old APP_STORE_LISTING.md was
retired to `_to_delete/` — do not paste from it).

Everything to paste into App Store Connect, in the order you'll hit it.
Product IDs are hardcoded in `StoreManager.swift` — they must match EXACTLY.
The app ships ONE target (no widget/extension) and needs no App Groups.

## 0. One-time gates

- **Agreements, Tax, and Banking**: accept the Paid Applications Agreement,
  add bank + tax info (W-9 in the US). Nothing sells until this clears.
- **Developer portal → Identifiers**: register `com.jerryzhou.PushupAlarm`
  (App ID). No extra capabilities needed.

## 1. App record (My Apps → +)

| Field | Value |
|---|---|
| Platform | iOS |
| Name | `Pushup Alarm` (fallback if taken: `Pushup Alarm — Earn Your Morning`) |
| Primary language | English (U.S.) |
| Bundle ID | `com.jerryzhou.PushupAlarm` |
| SKU | `pushupalarm-001` |

## 2. Subscription (Monetization → Subscriptions)

Subscription **group**:
- Reference name: `Pro`
- App Store display name (localized): `Pushup Alarm Pro`

Yearly subscription inside the group:

| Field | Value |
|---|---|
| Reference name | `Pro Yearly` |
| Product ID | `com.jerryzhou.PushupAlarm.pro.yearly` |
| Duration | 1 year |
| Price | $4.99 (USD tier) |
| Display name | `Pushup Alarm Pro — Yearly` |
| Description | `Everything in Pushup Alarm Pro, billed yearly.` |
| Introductory offer | Free trial · 1 week · no end date · all countries |
| Review screenshot | screenshot of the paywall (any size ASC accepts) |

## 3. Lifetime (Monetization → In-App Purchases → +)

| Field | Value |
|---|---|
| Type | Non-Consumable |
| Reference name | `Pro Lifetime` |
| Product ID | `com.jerryzhou.PushupAlarm.pro.lifetime` |
| Price | $9.99 |
| Display name | `Pushup Alarm Pro — Lifetime` |
| Description | `Unlock everything in Pushup Alarm, forever.` |
| Review screenshot | screenshot of the paywall |

Both must reach **“Ready to Submit”** before Step 7.

## 4. Hosted pages (GitHub Pages — the `site/` folder in this repo)

> These CANNOT be replaced by the in-app Privacy/Support screens: App Store
> Connect's Privacy Policy URL and Support URL must be publicly reachable web
> pages (reviewers and App Store visitors open them in a browser before ever
> installing the app). The in-app screens stay; the hosted pages are extra.

1. Create a **public** GitHub repo named `pushup-alarm` under `PoohBear2`.
2. Copy the contents of `site/` (`index.html`, `privacy-policy.html`,
   `support.html`, `terms.html`, `style.css`) to the repo **root** and push.
3. Repo → Settings → Pages → Deploy from a branch → `main` / `/ (root)`.
4. Verify the URLs already wired into `AppInfo.swift`:
   - https://poohbear2.github.io/pushup-alarm/privacy-policy.html
   - https://poohbear2.github.io/pushup-alarm/support.html
5. Later: replace the placeholder App Store link in `index.html`.

ASC fields: **Privacy Policy URL** = privacy-policy.html ·
**Support URL** = support.html · Terms: Apple's standard EULA (already
what `AppInfo.termsURL` points to) is fine.

## 5. Listing copy (App Information / version page)

**Subtitle** (≤30 chars): `The alarm you have to earn` (26)

**Promotional text** (≤170 chars):
`Snooze-proof by design: the alarm only stops when your pushups are done —
real reps, verified by your camera. Start your streak tomorrow morning.`

**Keywords** (≤100 chars, no spaces after commas — 97 chars):
`alarm,alarm clock,wake up,pushup,push up,workout,morning,habit,streak,fitness,exercise,no snooze`

**Description**:

```
The alarm that doesn't turn off until you've earned it.

Pushup Alarm wakes you up and keeps ringing until you finish your pushups —
counted automatically by your iPhone's camera. No snooze button. Dismissing
the alarm from the lock screen only quiets it for about a minute. The only
way out is through.

HOW IT WORKS
• Set your wake-up time, days, number of pushups, and difficulty.
• When the alarm rings, slide to start your workout.
• Prop your phone up, get in frame, and push — reps count automatically.
• Finish your set and the alarm finally goes quiet. Morning: won.

REAL REPS ONLY
On-device body tracking verifies actual pushup form — full lockout at the
top, real depth at the bottom, a straight body, hands that stay planted.
Half-reps and hand-waving don't count. Every frame is processed on-device;
nothing is ever recorded, stored, or uploaded.

RINGS NO MATTER WHAT
Built on iOS's own alarm system: it rings with the app closed, the phone
locked or on silent, and through Focus modes.

BUILD THE HABIT
• Daily streaks and total pushup counts
• Completion stats and a monthly calendar
• Shareable workout cards for your wins

PUSHUP ALARM PRO
Go Pro with a yearly subscription (free trial included) or a one-time
lifetime unlock: unlimited alarms, the full sound library, and full stats.

Payment is charged to your Apple ID. Subscriptions auto-renew unless
cancelled at least 24 hours before the period ends; manage in Settings.
Terms: https://www.apple.com/legal/internet-services/itunes/dev/stdeula/
Privacy: https://poohbear2.github.io/pushup-alarm/privacy-policy.html
```

**What's New (v1.0)** (≤4000 chars):
`First release. Point the camera, do your pushups, and the alarm turns off —
not a second before. Loud through silent mode, sound library, streaks and
stats, and Pro with a lifetime option.`

**Category**: Primary **Health & Fitness**, secondary **Productivity**.

## 6. App Review notes (paste into "Notes for Review")

```
Pushup Alarm is an alarm clock built on AlarmKit (iOS 26). To turn the
alarm off, the user completes pushups counted on-device by the front
camera using Vision body-pose tracking (no recording, no upload, no
account).

Intentional design, disclosed in-app (Support FAQ "Can I snooze?"):
- The system alert's stop control is labeled "Do workout" and opens the
  app directly into the pushup challenge.
- Dismissing the alert schedules one follow-up alarm ~60 seconds later.
  This is the app's core promise (a wake-up alarm you can't sleep through)
  and is clearly explained to users. A visible emergency exit appears on
  the challenge screen after ~60 seconds and turns the alarm off without
  exercise.

To test quickly:
1. Complete onboarding, grant alarm + camera permissions.
2. Set an alarm 2 minutes out; lock the phone or quit the app.
3. When it rings, slide "Do workout" — the challenge opens; either do
   pushups over the phone, or wait ~60 s and use the emergency exit
   ("I can't do this right now") to end it.

IAP: yearly auto-renewing subscription (1-week free trial) and lifetime
non-consumable both unlock the same "Pro" features. Restore is on the
paywall.
```

## 7. Remaining ASC checklists

- **App Privacy**: the app collects nothing in normal use. The optional
  in-app contact form sends the user's email + message (via a Google Apps
  Script endpoint) — declare **Contact Info → Email Address: collected,
  App Functionality, NOT linked to identity, NOT used for tracking**.
  Everything else: Not Collected.
- **Export compliance**: only standard HTTPS — add
  `ITSAppUsesNonExemptEncryption = NO` to Info.plist to skip the question
  forever.
- **Age rating**: everything "None" → 4+.
- **Version page**: attach BOTH in-app purchases in the In-App Purchases
  section (first-time IAPs are reviewed with the app version).
- Screenshots: 6.9" and 6.5" iPhone sets required; take them on device or
  Simulator (paywall, alarm list, challenge screen, celebration, stats).

## 8. Sandbox test plan (before submitting)

1. ASC → Users and Access → Sandbox → add a tester (fresh email alias).
2. iPhone: Settings → Developer → Sandbox Apple Account → sign in.
3. Xcode scheme → StoreKit Configuration → **None**; run on device.
4. Buy yearly (starts free trial) → verify Pro unlocks; trial converts in
   minutes in sandbox; year renews hourly.
5. Delete + reinstall → Restore Purchases → Pro returns.
6. Separately: buy lifetime; verify Pro with subscription cancelled.

## Gotchas

- Product IDs can NEVER be renamed or reused once created — even deleted.
- Products can take a few hours after creation to appear in sandbox.
- Empty `products` array almost always = agreements not signed yet or a
  product ID typo.
- Keep `PushupAlarm.storekit` in sync with ASC (Xcode can create a synced
  StoreKit configuration once the products exist).
