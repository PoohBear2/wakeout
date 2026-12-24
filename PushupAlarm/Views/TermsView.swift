import SwiftUI

/// In-app Terms of Use (shown from Settings and the paywall). Reuses
/// `LegalSection` from PrivacyPolicyView. Includes the auto-renewing
/// subscription disclosures Apple requires.
struct TermsView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(L("By downloading or using Wakeout, you agree to these terms. If you don't agree, please don't use the app."))
                    .font(.body)

                LegalSection(L("Using the app")) {
                    Text(L("Wakeout is an alarm clock that requires you to complete a challenge (an exercise such as push-ups or squats, a game or a photo hunt), checked by your device's camera, to turn the alarm off. It's provided for personal, non-commercial use."))
                    Bullet(L("Don't rely on it as your only alarm for safety-critical situations."))
                    Bullet(L("Exercise at your own risk and stop if you feel pain or discomfort."))
                }

                LegalSection(L("Subscriptions & purchases")) {
                    Bullet(L("Wakeout Pro is available as an auto-renewing yearly or monthly subscription."))
                    Bullet(L("Pro unlocks unlimited alarms, every alarm sound, full stats, and AI Coach form feedback."))
                    Bullet(L("Payment is charged to your Apple ID at confirmation of purchase."))
                    Bullet(L("A subscription automatically renews unless it's cancelled at least 24 hours before the end of the current period. Your account is charged for renewal within 24 hours before the period ends."))
                    Bullet(L("Manage or cancel your subscription in your device Settings → your name → Subscriptions."))
                    Bullet(L("Refunds are handled by Apple, not by us."))
                }

                LegalSection(L("Acceptable use")) {
                    Text(L("Don't attempt to reverse-engineer, disrupt, or misuse the app, or use it in any unlawful way."))
                }

                LegalSection(L("No warranty")) {
                    Text(L("The app is provided \u{201C}as is\u{201D} without warranties of any kind. We don't guarantee it will be uninterrupted, error-free, or that the alarm will always sound as intended on every device or OS configuration."))
                }

                LegalSection(L("Limitation of liability")) {
                    Text(L("To the fullest extent permitted by law, we are not liable for any indirect or consequential damages, or for missed wake-ups, arising from your use of the app."))
                }

                LegalSection(L("Changes to these terms")) {
                    Text(L("We may update these terms from time to time. Continued use of the app after changes means you accept the updated terms."))
                }

                LegalSection(L("Contact")) {
                    Text(L("Questions about these terms? Reach us through Settings → Contact Us."))
                }

                Text(L("Last updated: August 7, 2026"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.top, 8)
            }
            .padding()
        }
        .softScrollEdges(reaching: .bottom)
        .background(AppBackdrop())
        .navigationTitle(L("Terms of Use"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
    }
}

#Preview {
    NavigationStack { TermsView() }
}
