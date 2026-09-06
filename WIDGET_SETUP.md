# Lock-screen widget setup (one-time Xcode steps)

Why this exists: the "Alarm set for 7:00" text on the Sleep Focus lock screen
is Apple's Clock-app integration — there is **no API** for third-party alarms
(AlarmKit included) to appear there. The supported equivalent is a lock-screen
**accessory widget**: added once, it always shows your next Pushup Alarm right
on the lock screen.

The code is already in place:

- `PushupWidget/PushupWidget.swift` — the widget (lock-screen inline /
  circular / rectangular + home-screen small / medium). Belongs to the NEW
  extension target, not the app.
- `PushupAlarm/WidgetBridge.swift` — app-side writer (already wired into
  `AlarmEngine.rescheduleAll`). No-ops harmlessly until the App Group exists.

## 1. Create the extension target

1. Xcode → File → New → Target… → **Widget Extension**.
2. Product name: **PushupWidget**. UNCHECK "Include Configuration App Intent"
   (and any Live Activity checkbox). Finish; "Activate scheme" → Activate.
3. In the new `PushupWidget/` group Xcode created, DELETE the template Swift
   files (`PushupWidget.swift`, `PushupWidgetBundle.swift`, and any
   `AppIntent.swift`) — keep the target's `Info.plist` and asset catalog.
4. Add the repo's `PushupWidget/PushupWidget.swift` to the project and check
   ONLY the **PushupWidget** target membership (not the app).
5. Make sure `PushupAlarm/WidgetBridge.swift` is a member of the **app**
   target only (Xcode usually picked it up automatically — verify).

## 2. Shared App Group (both targets)

1. Select the **PushupAlarm** app target → Signing & Capabilities →
   "+ Capability" → **App Groups** → add `group.com.jerryzhou.PushupAlarm`.
2. Repeat for the **PushupWidget** target — same group, checked on.
3. Free personal teams support App Groups; if signing complains, let Xcode
   regenerate provisioning (Automatically manage signing on both targets).

## 3. Deployment target

Set the PushupWidget target's iOS Deployment Target to match the app (26.0).

## 4. Build & add to the lock screen

1. Build & run the app once (it writes the first widget snapshot).
2. Long-press the lock screen → **Customize** → Lock Screen → tap the widget
   area → add **Pushup Alarm** (the inline slot above/below the clock reads
   like Clock's own "Alarm" text; the rectangular one shows time + streak).
3. Sleep Focus: Settings → Focus → Sleep → under "Customize Screens" choose /
   link the lock screen you just set up, so it's the one shown while Sleep
   Focus is on.

The widget refreshes on every alarm change, on every finished challenge, and
right after an alarm fires (stale times render as "No alarm set" rather than a
wrong time).
