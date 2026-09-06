# App Review Reply — Wakeout (Guidelines 5.1.1(iv) and 4.5.4)

Paste into your App Store Connect reply after uploading the new build. Both issues came from the same screen (the old full-screen permissions gate), and both are resolved in this build.

---

Hello App Review team,

Thank you for the review. Both issues have been resolved in this build (please see the new build number on the version page).

**Guideline 5.1.1(iv) — camera permission**

The behavior you flagged came from a full-screen permissions gate that automatically opened the Settings app when camera access had been declined. That gate has been removed entirely, and the app no longer opens Settings on its own at any point.

The new behavior fully respects the user's decision:

The app is completely usable with camera access declined — users can browse, create, edit, and schedule alarms normally. The camera is used for one feature only: counting pushups on the challenge screen while an alarm is ringing. If the user reaches that screen without camera access, it now shows an in-context explanation of exactly why the camera is needed (on-device rep counting; nothing recorded or transmitted), a button the user may tap to open Settings themselves, and a button to turn the alarm off without the camera (it simply counts as a missed alarm). Nothing is automatic, and nothing is blocked — this follows the pattern suggested in your notes: informing the user the feature won't function without access and providing a link to Settings, acted on only by the user's own tap. An informational banner on the alarm list gives the same explanation ahead of time so the user is never surprised by a ringing alarm.

**Guideline 4.5.4 — notifications**

Notifications are now fully optional. The same removed gate had also required notification permission; nothing requires it anymore. Notifications are used solely for two optional reminders (a streak nudge and a bedtime reminder) — alarm delivery itself uses AlarmKit and does not depend on notification permission in any way. The app asks for consent once during onboarding, where the copy states notifications are optional, and again in context only if the user enables a reminder in Settings. If consent is declined, the app functions identically: alarms ring, and every feature remains available. The reminders section in Settings simply notes that the optional reminders won't appear, with a link the user can tap if they later change their mind.

Thank you for the clear guidance — please let us know if any further information would help.

---

## What changed in the code (for your own reference — don't paste)

1. **PermissionsGateView.swift** — The full-screen `PermissionsGateView` blocker and the auto `UIApplication.open(settings)` call are gone. The file now holds a slimmed `PermissionsChecker` (alarms + camera only; notifications removed) and a non-blocking `PermissionsBanner` shown on the alarm list, which explains each missing permission and offers one button: the system prompt when still available, otherwise a user-initiated "Open Settings".
2. **ContentView.swift** — The `.overlay { PermissionsGateView(...) }` hard gate is removed; the banner sits under the motivation header instead.
3. **PushupChallengeView.swift + PushupDetector.swift** — The detector now publishes `cameraDenied`; the challenge screen shows an explanation card with "Open Settings" (user tap only) and, on a real alarm, "Turn off alarm without pushups (counts as missed)" so a user who declined the camera is never trapped by a ringing alarm.
4. **OnboardingView.swift** — Permissions page copy now spells out exactly what each permission is for and that notifications are optional; declining anything never blocks or redirects.
5. **AlarmEngine.swift** — The notification `requestAuthorization` on every launch is removed.
6. **SettingsView.swift** — Turning on a reminder is now the in-context ask for notification permission; if denied, a footer explains and offers a tappable Settings link. Toggles stay exactly as the user set them.
7. **Info.plist** — `NSCameraUsageDescription` now states the camera is used only while an alarm rings, on-device, with nothing recorded or transmitted.

## Before you resubmit — checklist

1. Build and run once in Xcode; test these flows on a device:
   - Fresh install → onboarding → decline camera → app must remain fully usable, no Settings redirect.
   - Set an alarm with camera declined → when it rings, the explanation card appears with Open Settings + turn-off-as-missed.
   - Decline notifications → enable a streak/bedtime reminder in Settings → footer note appears; alarms still ring.
   - Grant everything → normal pushup flow unchanged.
2. Note: the file `PermissionsGateView.swift` keeps its name (so the Xcode project file didn't need touching) but now contains `PermissionsBanner`. Rename it later if you like.
3. Bump the build number, archive, upload, select the new build on the version page, then send the reply above.
