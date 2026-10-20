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
                if storeManager.isInTrial, let ends = storeManager.trialEndsAt {
                    Text(L("Free trial · billing starts %@", ends.formatted(date: .abbreviated, time: .omitted)))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if storeManager.isSubscriber {
                    Link(L("Manage subscription"), destination: AppInfo.manageSubscriptionsURL)
                }
            } else {
                Button {
                    showingPaywall = true
                } label: {
                    Label(storeManager.offersTrial ? L("Start free trial") : L("Upgrade to Pro"),
                          systemImage: "crown.fill")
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
            Text(L("A soft chime, a few easy reps, then lights out."))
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

#Preview {
    SettingsView()
        .environmentObject(StoreManager.shared)
        .environmentObject(AlarmEngine.shared)
}
