import SwiftUI

/// In-app Privacy Policy (shown from Settings and the paywall). Mirrors the
/// hosted privacy-policy.html so users can read it without leaving the app.
struct PrivacyPolicyView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(L("Wakeout is built to respect your privacy. We do not collect, store, sell, or share any of your personal information. Everything the app does happens on your device."))
                    .font(.body)

                LegalSection(L("The camera")) {
                    Text(L("Wakeout uses your device's camera to count your exercise reps, follow your moves in the games and check the photo in the item hunt, so you can turn off the alarm. This happens entirely on your device using on-device machine learning (Core ML and Vision)."))
                    Bullet(L("No photos or video are ever saved or stored. The item hunt's photo is checked in memory, then thrown away."))
                    Bullet(L("No camera data is ever transmitted off your device or sent to anyone."))
                    Bullet(L("The camera is only active while you're on a challenge screen."))
                }

                LegalSection(L("Information we do not collect")) {
                    Bullet(L("No account or sign-up. We don't collect your name, email, or phone number unless you choose to contact us."))
                    Bullet(L("No analytics or usage tracking."))
                    Bullet(L("No advertising or advertising identifiers."))
                    Bullet(L("No third-party trackers or SDKs."))
                    Bullet(L("No location data."))
                }

                LegalSection(L("Data stored on your device")) {
                    Text(L("Your alarms, settings, and workout statistics are stored only in local storage on your device. This never leaves your device, isn't accessible to us, and is deleted when you delete the app."))
                }

                LegalSection(L("Purchases")) {
                    Text(L("In-app purchases and subscriptions are processed entirely by Apple through the App Store. We never receive or store your payment information. To manage or cancel a subscription, use Settings on your device."))
                }

                LegalSection(L("Notifications")) {
                    Text(L("Wakeout uses local notifications on your device so your alarm can ring and remind you. They're generated on your device, not through any external server."))
                }

                LegalSection(L("Children's privacy")) {
                    Text(L("Wakeout does not collect personal information from anyone, including children. It is not directed at children under 13."))
                }

                LegalSection(L("Your rights")) {
                    Text(L("Since we don't collect or store any personal data, there's nothing for us to access, correct, export, or delete on your behalf. Deleting the app removes all data it stored on your device."))
                }

                LegalSection(L("Contacting us")) {
                    Text(L("If you send us a message through the in-app contact form (Settings → Contact Us), your message and the email you provide are sent through a third-party form service solely so we can receive it and reply. They aren't used for anything else."))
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
        .navigationTitle(L("Privacy Policy"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
    }
}

/// A titled block of legal copy.
struct LegalSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(Theme.gradient)
                    .frame(width: 3, height: 15)
                Text(title).font(.headline)
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A simple "• text" bullet row.
struct Bullet: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text("•").foregroundStyle(Theme.accent)
            Text(text)
            Spacer(minLength: 0)
        }
        .font(.body)
    }
}

#Preview {
    NavigationStack { PrivacyPolicyView() }
}
