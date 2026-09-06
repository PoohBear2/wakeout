import SwiftUI
import UIKit
import StoreKit
import UserNotifications

/// Settings: Pro status, reminders, notifications, appearance, and about.
struct SettingsView: View {
    @EnvironmentObject private var storeManager: StoreManager
    @EnvironmentObject private var engine: AlarmEngine
    @Environment(\.dismiss) private var dismiss

    @AppStorage(AppSettings.bedtimeEnabled) private var bedtimeEnabled = false
    @AppStorage(AppSettings.bedtimeHour) private var bedtimeHour = 22
    @AppStorage(AppSettings.bedtimeMinute) private var bedtimeMinute = 30
    @AppStorage(AppSettings.bedtimeReps) private var bedtimeReps = 5
    @AppStorage(AppSettings.streakNudgeEnabled) private var streakNudgeEnabled = true

    @State private var showingPaywall = false

    /// Notifications were denied at the system level, so enabled reminders
    /// can't actually appear. Drives an informational footer with a
    /// user-initiated Settings link — never an automatic redirect.
    @State private var notificationsDenied = false

    var body: some View {
        NavigationStack {
            Form {
                proSection
                bedtimeSection
                remindersSection
                diagnosticsSection
                aboutSection
            }
            .scrollContentBackground(.hidden)
            .background(AppBackdrop())
            .navigationTitle(L("Settings"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Done")) { dismiss() }
                }
            }
            .sheet(isPresented: $showingPaywall) { PaywallView() }
            // While the paywall sheet is up IT owns the error alert.
            .storeErrorAlert(storeManager, enabled: !showingPaywall)
            // Re-apply schedule when any reminder setting changes. Turning a
            // reminder ON is the in-context moment to ask for notification
            // permission (if the system hasn't asked yet).
            // Bedtime is a real (calm) alarm, so it needs the alarm permission
            // like any other — `refreshPermission` prompts if it never has.
            .onChange(of: bedtimeEnabled) { _, on in
                engine.applySettings()
                if on { Task { await engine.refreshPermission() } }
            }
            // One reschedule per wheel change, not one per component — the
            // picker's binding writes hour then minute back to back.
            .onChange(of: bedtimeHour * 60 + bedtimeMinute) { _, _ in engine.applySettings() }
            .onChange(of: bedtimeReps) { _, _ in engine.applySettings() }
            .onChange(of: streakNudgeEnabled) { _, on in
                engine.applySettings()
                if on { Task { await ensureNotificationAccess() } }
            }
            .task { await refreshNotificationStatus() }
            // Coming back from Settings after flipping notifications on: the
            // "denied" footer must clear without reopening the sheet.
            .onReceive(NotificationCenter.default.publisher(
                for: UIApplication.didBecomeActiveNotification)) { _ in
                Task { await refreshNotificationStatus() }
            }
        }
    }

    // MARK: - Sections

    private var proSection: some View {
        Section {
            if storeManager.isPro {
                Label(L("Wakeout Pro is active"), systemImage: "checkmark.seal.fill")
                    .foregroundStyle(Theme.accent)
                if storeManager.isSubscriber {
                    Link(L("Manage subscription"), destination: AppInfo.manageSubscriptionsURL)
                }
            } else {
                Button {
                    showingPaywall = true
                } label: {
                    Label(L("Upgrade to Pro"), systemImage: "crown.fill")
                }
                Button(L("Restore Purchases")) {
                    Task { await storeManager.restore() }
                }
            }
        } header: {
            Text(L("Subscription")).techLabel()
        }
    }

    private var bedtimeSection: some View {
        Section {
            Toggle(L("Bedtime pushups"), isOn: $bedtimeEnabled)
                .tint(Theme.accent)
            if bedtimeEnabled {
                DatePicker(L("Bedtime"),
                           selection: bedtimeBinding,
                           displayedComponents: .hourAndMinute)
                Stepper(L("Reps: %d", bedtimeReps), value: $bedtimeReps, in: 1...30)
                    .monospacedDigit()
            }
        } header: {
            Text(L("Bedtime")).techLabel()
        } footer: {
            Text(L("A calm alarm at bedtime: a soft tone instead of the wake-up siren, no vibration, and a few easy reps before lights out. Rings like any alarm — phone locked, silent, or in a Focus."))
        }
    }

    private var remindersSection: some View {
        Section {
            Toggle(L("Streak reminder (8pm)"), isOn: $streakNudgeEnabled)
                .tint(Theme.accent)
            if remindersWantNotifications && notificationsDenied {
                Button {
                    PermissionsChecker.openSettings()
                } label: {
                    Label(L("Allow notifications in Settings"), systemImage: "bell.slash")
                }
            }
        } header: {
            Text(L("Reminders")).techLabel()
        } footer: {
            if remindersWantNotifications && notificationsDenied {
                Text(L("Notifications are off for Wakeout, so reminders won't appear. Alarms still ring."))
            } else {
                Text(L("Optional. Alarms ring even with notifications off."))
            }
        }
    }

    private var remindersWantNotifications: Bool { streakNudgeEnabled }

    /// Refresh the denied flag from the system.
    private func refreshNotificationStatus() async {
        let status = await UNUserNotificationCenter.current()
            .notificationSettings().authorizationStatus
        notificationsDenied = (status == .denied)
    }

    /// Called when a reminder is switched on: show the system prompt if it
    /// has never been shown, then refresh the status. If the user declined,
    /// the reminder toggle stays exactly as they set it — the footer simply
    /// explains why nothing will appear, with an optional Settings link.
    private func ensureNotificationAccess() async {
        _ = await PermissionsChecker.requestNotificationsIfUndetermined()
        await refreshNotificationStatus()
    }

    private var diagnosticsSection: some View {
        Section {
            NavigationLink(L("Alarm Diagnostics")) { AlarmDiagnosticsView() }
        } header: {
            Text(L("Diagnostics")).techLabel()
        } footer: {
            Text(L("See exactly what's scheduled with iOS right now, and a log of every alarm event."))
        }
    }

    private var aboutSection: some View {
        Section {
            HStack {
                Text(L("Version"))
                Spacer()
                Text(appVersion)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            NavigationLink(L("Support & FAQ")) { SupportView() }
            NavigationLink(L("Contact Us")) { ContactView() }
            NavigationLink(L("Privacy Policy")) { PrivacyPolicyView() }
            NavigationLink(L("Terms of Use")) { TermsView() }
        } header: {
            Text(L("About")).techLabel()
        }
    }

    // MARK: - Helpers

    private var bedtimeBinding: Binding<Date> {
        Binding(
            get: {
                var c = DateComponents(); c.hour = bedtimeHour; c.minute = bedtimeMinute
                return Calendar.current.date(from: c) ?? Date()
            },
            set: { newValue in
                let c = Calendar.current.dateComponents([.hour, .minute], from: newValue)
                bedtimeHour = c.hour ?? 22
                bedtimeMinute = c.minute ?? 30
            }
        )
    }

    private var appVersion: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(v) (\(b))"
    }
}

// MARK: - Alarm Diagnostics

/// Ground truth behind "will my alarm ring?": what the system daemon holds
/// right now, plus the persistent event log (rings, syncs, stops, re-arms,
/// missed-fire enforcement). Tap ↻ after making changes.
private struct AlarmDiagnosticsView: View {
    @EnvironmentObject private var engine: AlarmEngine
    @State private var snapshot: [String] = []
    @State private var events: [String] = []

    var body: some View {
        List {
            Section {
                if snapshot.isEmpty {
                    Text(L("Nothing to show")).foregroundStyle(.secondary)
                }
                ForEach(Array(snapshot.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(.footnote.monospaced())
                        .textSelection(.enabled)
                }
            } header: {
                Text(L("Scheduled with iOS right now"))
            } footer: {
                Text(L("Every enabled alarm must show ✅. A ❌ line means iOS is not holding that alarm and it will not ring."))
            }

            Section(L("Event log (newest first)")) {
                if events.isEmpty {
                    Text(L("No events recorded yet")).foregroundStyle(.secondary)
                }
                ForEach(Array(events.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(AppBackdrop())
        .navigationTitle(L("Alarm Diagnostics"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { refresh() } label: { Image(systemName: "arrow.clockwise") }
                    .accessibilityLabel(L("Refresh"))
            }
        }
        .onAppear { refresh() }
    }

    @MainActor
    private func refresh() {
        events = AlarmDiagnostics.entries()
        Task { @MainActor in
            snapshot = await engine.diagnosticsSnapshot()
        }
    }
}

#Preview {
    SettingsView()
        .environmentObject(StoreManager.shared)
        .environmentObject(AlarmEngine.shared)
}
