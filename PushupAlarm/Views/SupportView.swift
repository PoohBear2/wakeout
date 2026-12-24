import SwiftUI

/// In-app Support / FAQ (shown from Settings). Reuses `LegalSection` / `Bullet`
/// from PrivacyPolicyView. Mirrors the hosted support.html.
struct SupportView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(L("The alarm that turns off once you've done your exercise. Here's how to use it and fix common problems."))
                    .font(.body)

                LegalSection(L("How do I turn off the alarm?")) {
                    Text(L("Do your exercise. The camera counts your reps, and the alarm rings until you hit the target."))
                }

                LegalSection(L("The camera isn't counting my reps")) {
                    Bullet(L("Place the phone as the setup card shows, then take the start position."))
                    Bullet(L("Make sure the room isn't too dark."))
                    Bullet(L("The pill at the bottom turns green when you're tracked."))
                    Bullet(L("Go all the way down and all the way up. A full range of motion registers a rep."))
                    Bullet(L("Make sure the room is bright and your whole body is in frame."))
                }

                LegalSection(L("The alarm didn't ring / wasn't loud")) {
                    Bullet(L("Allow alarms, notifications, and camera access (Settings → Wakeout)."))
                    Bullet(L("The alarm rings through the silent switch and through Sleep or Do Not Disturb — no extra setting needed. With notifications allowed, the “Alarm still on” reminders break through too."))
                    Bullet(L("Keep your volume up."))
                }

                LegalSection(L("Do I have to do a plank in one go?")) {
                    Text(L("No. It counts total seconds, and a break only pauses the clock."))
                }

                LegalSection(L("Can I snooze?")) {
                    Text(L("No, that's the point. If you're genuinely unable to finish, an emergency exit appears on the challenge screen after a short delay. Using it turns off the alarm but breaks your streak."))
                }

                LegalSection(L("Sounds, difficulty, and reps")) {
                    Text(L("Tap an alarm to change its time, days, exercise and sound."))
                }

                LegalSection(L("Pro and purchases")) {
                    Bullet(L("Wakeout Pro is available as an auto-renewing yearly or monthly subscription."))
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
        .softScrollEdges(reaching: .bottom)
        .background(AppBackdrop())
        .navigationTitle(L("Support & FAQ"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
    }
}

#Preview {
    NavigationStack { SupportView() }
}
