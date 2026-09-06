import SwiftUI

/// In-app Support / FAQ (shown from Settings). Reuses `LegalSection` / `Bullet`
/// from PrivacyPolicyView. Mirrors the hosted support.html.
struct SupportView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(L("The alarm that only turns off once you've done your pushups. Here's how to get the most out of it, and what to do if something isn't working."))
                    .font(.body)

                LegalSection(L("How do I turn off the alarm?")) {
                    Text(L("Do your pushups. When the alarm rings, the camera opens and counts your reps. The alarm keeps ringing until you hit the target."))
                }

                LegalSection(L("The camera isn't counting my pushups")) {
                    Bullet(L("Prop your phone in front of you and face the camera head-on, then fit your body into the dotted silhouette to start."))
                    Bullet(L("Make sure the room isn't too dark."))
                    Bullet(L("Keep both elbows in view for the whole rep. The indicator pill turns green when they're tracked."))
                    Bullet(L("Go all the way down and all the way up. A full range of motion registers a rep."))
                    Bullet(L("Still not counting? Make sure the room is bright and your whole upper body fits in the frame."))
                }

                LegalSection(L("The alarm didn't ring / wasn't loud")) {
                    Bullet(L("Allow alarms, notifications, and camera access (Settings → Wakeout)."))
                    Bullet(L("The alarm rings through the silent switch and through Sleep or Do Not Disturb — no extra setting needed. With notifications allowed, the “Alarm still on” reminders break through too."))
                    Bullet(L("Keep your volume up."))
                }

                LegalSection(L("Can I snooze?")) {
                    Text(L("No, that's the point. If you're genuinely unable to finish, an emergency exit appears on the challenge screen after a short delay. Using it turns off the alarm but breaks your streak."))
                }

                LegalSection(L("Sounds, difficulty, and reps")) {
                    Text(L("Tap an alarm to edit it. Set the time, repeat days, difficulty, number of pushups, and pick a sound (tap to preview)."))
                }

                LegalSection(L("Pro and purchases")) {
                    Bullet(L("Pro unlocks unlimited alarms, every alarm sound, full stats, and AI Coach form feedback. Choose an auto-renewing yearly plan or a one-time lifetime purchase."))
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
