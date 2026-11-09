import SwiftUI

/// In-app Support / FAQ (shown from Settings). Reuses `LegalSection` / `Bullet`
/// from PrivacyPolicyView. Mirrors the hosted support.html.
struct SupportView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(L("The alarm that only turns off once you've done your exercise. Here's how to get the most out of it, and what to do if something isn't working."))
                    .font(.body)

                LegalSection(L("How do I turn off the alarm?")) {
                    Text(L("Do your exercise. When the alarm rings, the camera opens and counts your reps (or times your plank). The alarm keeps ringing until you hit the target."))
                }

                LegalSection(L("The camera isn't counting my reps")) {
                    Bullet(L("Put the phone where the setup card shows: on its side on the floor for push-ups, planks and sit-ups; leaning upright a few steps away for standing moves. Then take the start position."))
                    Bullet(L("Make sure the room isn't too dark."))
                    Bullet(L("Watch the pill at the bottom: it turns green when you're tracked and tells you what to fix when you're not."))
                    Bullet(L("Go all the way down and all the way up. A full range of motion registers a rep."))
                    Bullet(L("Still not counting? Make sure the room is bright and your whole body fits in the frame, feet included for standing moves."))
                }

                LegalSection(L("The alarm didn't ring / wasn't loud")) {
                    Bullet(L("Allow alarms, notifications, and camera access (Settings → Wakeout)."))
                    Bullet(L("The alarm rings through the silent switch and through Sleep or Do Not Disturb — no extra setting needed. With notifications allowed, the “Alarm still on” reminders break through too."))
                    Bullet(L("Keep your volume up."))
                }

                LegalSection(L("Do I have to do a plank in one go?")) {
                    Text(L("No. The plank is counted in total seconds. Drop down for a break whenever you need to: the clock pauses and picks up where it left off."))
                }

                LegalSection(L("Can I snooze?")) {
                    Text(L("No, that's the point. If you're genuinely unable to finish, an emergency exit appears on the challenge screen after a short delay. Using it turns off the alarm but breaks your streak."))
                }

                LegalSection(L("Sounds, difficulty, and reps")) {
                    Text(L("Tap an alarm to edit it. Set the time, repeat days, the exercise, its level and amount, and pick a sound (tap to hear it)."))
                }

                LegalSection(L("Pro and purchases")) {
                    Bullet(L("Basic is free: one alarm, push-ups and squats, the classic sounds. Pro unlocks every exercise and sound, more alarms, wake-up check, full stats, and your coach on every session. Choose an auto-renewing yearly or monthly plan."))
                    Bullet(L("Restore: Settings → Restore Purchases."))
                    Bullet(L("Manage or cancel: iPhone Settings → your name → Subscriptions."))
                    Bullet(L("Refunds are handled by Apple at reportaproblem.apple.com."))
                }

                LegalSection(L("Contact us")) {
                    Text(L("Still stuck? Send us a message and we'll help."))
                    NavigationLink {
                        ContactView()
                    } label: {
                        Label(L("Contact Us"), systemImage: "envelope")
                            .font(.body.weight(.semibold))
                    }
                    .padding(.top, 2)
                }
            }
            .padding()
        }
        .background(AppBackdrop())
        .navigationTitle(L("Support & FAQ"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

#Preview {
    NavigationStack { SupportView() }
}
