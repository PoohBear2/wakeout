import SwiftUI

/// In-app contact form. The user writes a message and a reply email (required,
/// so we can answer); it's delivered to our inbox via a form-relay service. Our
/// email address is never shown here or anywhere in the app.
struct ContactView: View {
    @State private var message = ""
    @State private var replyEmail = ""
    @State private var isSending = false
    @State private var didSend = false
    @State private var errorText: String?

    private var trimmedMessage: String {
        message.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedEmail: String {
        replyEmail.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var emailIsValid: Bool { Self.isValidEmail(replyEmail) }

    /// Mirrors the relay's server-side caps (see gmail-contact/Code.gs).
    static let maxMessageChars = 2000
    static let maxEmailChars = 254

    private var messageTooLong: Bool { trimmedMessage.count > Self.maxMessageChars }

    private var canSend: Bool {
        !trimmedMessage.isEmpty && !messageTooLong && emailIsValid && !isSending
    }

    private static func isValidEmail(_ raw: String) -> Bool {
        let email = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard email.count <= maxEmailChars else { return false }
        let pattern = "^[A-Z0-9a-z._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}$"
        return email.range(of: pattern, options: .regularExpression) != nil
    }

    var body: some View {
        Form {
            if didSend {
                Section {
                    VStack(spacing: 10) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.largeTitle)
                            .foregroundStyle(Theme.gradient)
                        Text(L("Message sent"))
                            .font(.headline)
                        Text(L("Thanks for reaching out. We'll reply to %@.", trimmedEmail))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                }
            } else {
                Section {
                    TextEditor(text: $message)
                        .frame(minHeight: 140)
                } header: {
                    Text(L("Your message")).techLabel()
                } footer: {
                    if messageTooLong {
                        Text(L("Please keep your message under %d characters.", Self.maxMessageChars))
                            .foregroundStyle(.red)
                    }
                }
                Section {
                    TextField("you@example.com", text: $replyEmail)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text(L("Your email")).techLabel()
                } footer: {
                    if !replyEmail.isEmpty && !emailIsValid {
                        Text(L("Please enter a valid email address."))
                            .foregroundStyle(.red)
                    } else {
                        Text(L("Required, so we can reply to you."))
                    }
                }
                Section {
                    Button {
                        Task { await send() }
                    } label: {
                        HStack {
                            if isSending { ProgressView() }
                            Text(isSending ? L("Sending…") : L("Send"))
                        }
                    }
                    .disabled(!canSend)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(AppBackdrop())
        .navigationTitle(L("Contact Us"))
        .navigationBarTitleDisplayMode(.inline)
        .alert(L("Couldn't send"),
               isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button(L("OK"), role: .cancel) { errorText = nil }
        } message: {
            Text(errorText ?? "")
        }
    }

    private func send() async {
        isSending = true
        defer { isSending = false }

        var request = URLRequest(url: AppInfo.contactFormEndpoint)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")

        func field(_ value: String) -> String {
            value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        }
        // `website` is the relay's honeypot: a real client always sends it
        // EMPTY; bots that fill every field are dropped server-side.
        let body = "email=\(field(trimmedEmail))&message=\(field(trimmedMessage))&website="
        request.httpBody = body.data(using: .utf8)
        request.timeoutInterval = 20

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            // Apps Script always answers 200 (after a redirect URLSession
            // follows); the outcome is in the JSON body: {"ok":true} or
            // {"ok":false,"error":"…"}.
            let httpOK = (response as? HTTPURLResponse).map { (200..<300).contains($0.statusCode) } ?? false
            let reply = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            let ok = reply?["ok"] as? Bool
            if let serverError = reply?["error"] as? String, !serverError.isEmpty {
                // The relay explicitly refused (throttle, too long, quota…).
                errorText = serverError
            } else if httpOK && ok != false {
                // 2xx and the relay didn't say "ok":false. The mail is sent by
                // the time Apps Script answers, so a body that isn't the
                // expected JSON (older deployment, redirect quirk) must not be
                // reported as a failure to the user.
                didSend = true
            } else {
                errorText = L("Something went wrong sending your message. Please try again.")
            }
        } catch {
            errorText = L("Couldn't reach the network. Please check your connection and try again.")
        }
    }
}

#Preview {
    NavigationStack { ContactView() }
}
