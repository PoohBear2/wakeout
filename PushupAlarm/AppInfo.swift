import Foundation

/// App-wide links and the contact-form endpoint.
///
/// Privacy Policy and Support are shown in-app (`PrivacyPolicyView` /
/// `SupportView`). "Contact Us" is an in-app form (`ContactView`) that sends the
/// user's message to your Gmail via a free Google Apps Script Web App — WITHOUT
/// ever showing your email address (the app only knows the opaque /exec URL).
///
/// ## Setting up the contact form (one-time, free)
/// See GMAIL_CONTACT_SETUP.md: create the Apps Script, deploy it as a Web app,
/// and paste its `…/exec` URL into `contactFormEndpoint` below.
enum AppInfo {
    static let contactFormEndpoint = URL(string: "https://script.google.com/macros/s/AKfycbyK00xMZS_pyy7WjIcQwmd6vinfH18DSMNv1OjqAW6o0k3GaFT-VNcUC6LwiVST_qbcUw/exec")!

    /// Apple's subscription-management page, opened from Settings → Manage
    /// subscription. (Terms, Privacy Policy, and Support are in-app views;
    /// the hosted copies are the `site/` pages on GitHub Pages.)
    static let manageSubscriptionsURL = URL(string: "https://apps.apple.com/account/subscriptions")!
}
