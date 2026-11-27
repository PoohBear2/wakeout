# App Review Reply — Wakeout (Guideline 2.1, Information Needed)

Ready to paste into your App Store Connect reply. Attach the screen recording to the same reply.

---

Hello App Review team,

Thank you for the detailed request. Here is the requested information about Wakeout.

**1. Screen recording**

Attached is a screen recording captured on a physical iPhone 16 Pro Max running iOS 26.4.2. It begins at app launch and walks through the typical user flow: onboarding, granting the camera and alarm permission prompts, creating an alarm, the alarm ringing, dismissing it by completing the pushup challenge (camera-based rep counting), and the in-app purchase flow — opening the paywall, viewing both plans with title, duration, and price, and completing a purchase. The app has no account registration or login, and no user-generated content.

**2. Devices and operating systems tested**

The app was tested on a physical iPhone 16 Pro Max running iOS 26.4.2 (the same device used for the screen recording), as well as in the iOS Simulator across additional iPhone models during development.

**3. App description and target audience**

Wakeout is an alarm clock that helps people actually get out of bed: to dismiss the morning alarm, the user does a short set of pushups, counted automatically by the camera using on-device motion detection. The problem it solves is habitual snoozing — by pairing the alarm with a small physical task, users start the day fully awake and with a completed micro-workout. The app also tracks streaks and pushup stats over time and shows short motivational messages. The target audience is adults (roughly 18–45) who struggle with oversleeping or want to build a morning exercise habit.

**4. Setup and access instructions**

No login, account, or sample files are required — all features are available immediately after install.

To test the core flow: (1) launch the app and complete the brief onboarding, granting the camera and alarm permissions when prompted; (2) create an alarm set 1–2 minutes in the future; (3) lock the phone and wait for the alarm to ring; (4) when it rings, open the challenge screen, prop the phone so the camera can see you head-on, and fit your body into the on-screen silhouette guide — the app counts each pushup rep and dismisses the alarm when the target is reached. Note for review convenience: if the challenge cannot be completed, an emergency exit button appears on the challenge screen after 60 seconds, so it is always possible to dismiss the alarm.

To view the paid tier: attempt to add a second alarm, or tap any ringtone other than "Classic" — either action presents the Pro paywall.

**5. External services, tools, and platforms**

The app's core functionality runs entirely on-device using Apple frameworks: AlarmKit for alarm scheduling, the camera with on-device motion analysis for pushup detection (no video is recorded, stored, or transmitted), StoreKit 2 for purchases (Apple In-App Purchase is the only payment processor), and Apple's on-device Foundation Models (Apple Intelligence) to generate short motivational affirmations on supported devices, with a built-in curated fallback list on other devices. No third-party analytics, advertising, data providers, or authentication services are used. The only network call the app can make is the optional "Contact Us" form in Settings, which delivers the user's support message to the developer via a private web endpoint; it is used solely for that purpose.

**6. Regional differences**

The app functions identically in all regions. The interface is localized into English, Spanish, French, German, Portuguese, Simplified Chinese, and Japanese (switchable in-app); features and content do not vary by region.

**7. Regulated industry / protected third-party material**

Not applicable — Wakeout is not in a regulated industry and contains no protected third-party material. All alarm sounds are original creations by the developer, and all artwork and text in the app are original.

**8. In-App Purchases**

Both purchases unlock the same "Pro" entitlement, which removes the free tier's limits (free users get one alarm, the Classic alarm sound, and summary stats):

- **Pro Lifetime** (com.jerryzhou.PushupAlarm.pro.lifetime) — non-consumable, one-time $99.99 USD: unlimited alarms, the full alarm-sound library, and full stats, permanently.
- **Pro Yearly** (com.jerryzhou.PushupAlarm.pro.yearly) — auto-renewable subscription, 1-year duration, $39.99 USD/year, in subscription group "Pro": the same features while the subscription is active. There is no introductory offer or free trial.

How to reach the purchase locations: from the main alarm list, tap "+" to add a second alarm (the free tier allows one), or open an alarm's sound picker and tap any locked sound — each presents the paywall, which displays both plans with title, duration, and price, a Restore Purchases button, and links to the Terms of Use (Apple's standard EULA) and our privacy policy (https://poohbear2.github.io/pushup-alarm/privacy-policy.html).

Please let us know if any further information would help. Thank you!

---

## Before you send — final checklist

1. **Delete the introductory offer** from the yearly subscription in App Store Connect if you created one (Subscriptions → Pro Yearly → Subscription Prices → Introductory Offers) — the reply states there is no free trial.
2. **Build consistency**: the build in review still shows "Start Free Trial" on the paywall. Recommended: bump the build number, archive and upload the trial-free build, select it on the version page, then send this reply. If your video shows the old "Start Free Trial" button while the reply says there's no trial, that mismatch could trigger a follow-up question — re-film that segment against the new build if needed.
3. **Where to reply**: App Store Connect → Apps → Wakeout → open the rejection message for this submission → Reply → paste the text above and attach the video.
4. **Also paste the same info** into the version page's **App Review Information → Notes** field, as Apple requested for future submissions.
