import SwiftUI
import UIKit
import AVFoundation
import UserNotifications

/// Tracks the permissions core features depend on — alarms (AlarmKit), the
/// camera, and notifications. None of them blocks the app: a missing
/// permission surfaces as an informational banner on the alarm list and as
/// an in-context explanation at the moment the related feature is used
/// (App Review guideline 5.1.1(iv)).
///
/// Notifications are optional for using the app (guideline 4.5.4) but are
/// part of the alarm system — the audible re-ring channel while the phone
/// is unlocked — so their absence is surfaced on the banner too.
@MainActor
final class PermissionsChecker: ObservableObject {
    @Published private(set) var alarms = true
    @Published private(set) var camera = true
    @Published private(set) var notifications = true

    var allGranted: Bool { alarms && camera && notifications }

    /// Re-read all statuses. Cheap; called on appear and on every
    /// foreground activation (including returning from Settings or from a
    /// system permission alert).
    func refresh() async {
        camera = AVCaptureDevice.authorizationStatus(for: .video) == .authorized
        alarms = Self.alarmKitAuthorized
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        notifications = settings.authorizationStatus == .authorized
            || settings.authorizationStatus == .provisional
        // Keep the "can still prompt" flag in step with the status: after a
        // denial the banner must offer "Open Settings", not a dead
        // "Allow Access" button.
        notificationsUndetermined = settings.authorizationStatus == .notDetermined
    }

    /// Show the system prompt for anything it hasn't asked about yet.
    /// If a permission was previously denied this does nothing — we never
    /// send the user to Settings ourselves. The banner offers an explicit
    /// "Open Settings" button instead, so visiting Settings is always the
    /// user's own deliberate choice.
    func requestUndetermined() async {
        if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
            _ = await AVCaptureDevice.requestAccess(for: .video)
        }
        _ = await Self.requestNotificationsIfUndetermined()
        // Prompts AlarmKit if undetermined, and re-registers alarms on grant.
        await AlarmEngine.shared.refreshPermission()
        await refresh()
    }

    /// The one place the app asks for notification permission: shows the
    /// system prompt only if it has never been shown (a prior denial is left
    /// alone — never routed to Settings). Returns whether notifications are
    /// allowed afterwards.
    static func requestNotificationsIfUndetermined() async -> Bool {
        let center = UNUserNotificationCenter.current()
        if await notificationsUndeterminedNow() {
            _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
        }
        let status = await center.notificationSettings().authorizationStatus
        return status == .authorized || status == .provisional
    }

    /// True while the system could still show its own camera prompt.
    var cameraUndetermined: Bool {
        AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined
    }

    /// True while the system could still show its own AlarmKit prompt.
    var alarmsUndetermined: Bool {
#if canImport(AlarmKit)
        if #available(iOS 26.0, *) { return AlarmKitScheduler.shared.isUndetermined }
#endif
        return false
    }

    /// Updated by every `refresh()`; the notification status API is async,
    /// so the banner reads this snapshot.
    @Published private(set) var notificationsUndetermined = false

    private static func notificationsUndeterminedNow() async -> Bool {
        await UNUserNotificationCenter.current()
            .notificationSettings().authorizationStatus == .notDetermined
    }

    /// Open the app's page in the Settings app. Only ever called from a
    /// button the user taps.
    static func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }

    private static var alarmKitAuthorized: Bool {
#if canImport(AlarmKit)
        if #available(iOS 26.0, *) { return AlarmKitScheduler.shared.isAuthorized }
#endif
        return true
    }
}

/// Non-blocking banner shown on the alarm list when alarm, camera, or
/// notification access is missing.
///
/// Minimal reading, maximal glance: each missing permission is its OWN
/// little card — soft tinted fill, hairline gradient border, emoji chip,
/// a three-word title and a few-word subtitle — stacked above a single
/// gradient action: the system prompt when it's still available, otherwise
/// an explicit, user-initiated "Open Settings". The rest of the app stays
/// fully usable behind it.
struct PermissionsBanner: View {
    @ObservedObject var permissions: PermissionsChecker

    /// The system's own prompt can still be shown for something that's
    /// missing — prefer it over sending anyone near Settings.
    private var canPromptInApp: Bool {
        (!permissions.camera && permissions.cameraUndetermined)
            || (!permissions.alarms && permissions.alarmsUndetermined)
            || (!permissions.notifications && permissions.notificationsUndetermined)
    }

    var body: some View {
        if !permissions.allGranted {
            VStack(alignment: .leading, spacing: 14) {
                Text(L("Before your next alarm"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                    .tracking(0.8)

                VStack(spacing: 10) {
                    if !permissions.alarms {
                        permissionBox("⏰", L("Alarms are off"),
                                      L("Your alarms can’t ring"))
                    }
                    if !permissions.camera {
                        permissionBox("📷", L("Camera is off"),
                                      L("Pushups can’t be counted"))
                    }
                    if !permissions.notifications {
                        permissionBox("🔔", L("Notifications are off"),
                                      L("No motivation, less reliable ringing"))
                    }
                }

                Button {
                    if canPromptInApp {
                        Task { await permissions.requestUndetermined() }
                    } else {
                        PermissionsChecker.openSettings()
                    }
                } label: {
                    Text(canPromptInApp ? L("Allow Access") : L("Open Settings"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(Theme.gradient,
                                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .shadow(color: Theme.indigo.opacity(0.35), radius: 10, y: 4)
                }
                .buttonStyle(.plain)
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.ultraThinMaterial,
                        in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(
                        LinearGradient(colors: [Theme.violet.opacity(0.45),
                                                Theme.indigo.opacity(0.15)],
                                       startPoint: .topLeading,
                                       endPoint: .bottomTrailing),
                        lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.08), radius: 16, y: 8)
            .padding(.horizontal)
            .padding(.bottom, 8)
        }
    }

    /// One missing permission = one small card: emoji chip on a soft
    /// brand-tinted fill with a hairline gradient border. Title does the
    /// talking; the subtitle is a whisper.
    private func permissionBox(_ emoji: String, _ title: String,
                               _ subtitle: String) -> some View {
        HStack(spacing: 12) {
            Text(emoji)
                .font(.system(size: 19))
                .frame(width: 38, height: 38)
                .background(.background.opacity(0.7),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .shadow(color: Theme.indigo.opacity(0.10), radius: 4, y: 2)
            VStack(alignment: .leading, spacing: 1) {
                // Bold consequence on top; quiet status label under it.
                Text(subtitle)
                    .font(.subheadline.weight(.semibold))
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            LinearGradient(colors: [Theme.violet.opacity(0.14),
                                    Theme.indigo.opacity(0.07)],
                           startPoint: .topLeading,
                           endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    LinearGradient(colors: [Theme.violet.opacity(0.40),
                                            Theme.indigo.opacity(0.12)],
                                   startPoint: .topLeading,
                                   endPoint: .bottomTrailing),
                    lineWidth: 1)
        )
    }
}

#Preview {
    PermissionsBanner(permissions: PermissionsChecker())
}
