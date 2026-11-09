import SwiftUI
import UIKit
import StoreKit
import UserNotifications

/// The Settings tab: a short list of friendly cards, each opening its own
/// page — so nothing is buried in a menu and nothing is a wall of switches.
///
///   👑 Wakeout Pro   · your plan
///   🌙 Bedtime       · the wind-down alarm
///   🔔 Reminders     · streak nudge
///   🎨 Look          · light / dark, season
///   🌍 Language
///   💬 Help          · FAQ, contact, legal
struct SettingsView: View {
    @EnvironmentObject private var storeManager: StoreManager
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var l10n: L10n

    @AppStorage(AppSettings.bedtimeEnabled) private var bedtimeEnabled = false
    @AppStorage(AppSettings.bedtimeHour) private var bedtimeHour = 22
    @AppStorage(AppSettings.bedtimeMinute) private var bedtimeMinute = 30
    @AppStorage(AppSettings.streakNudgeEnabled) private var streakNudgeEnabled = true
    @AppStorage(AppSettings.appTheme) private var appTheme = "system"
    @AppStorage(Season.overrideKey) private var seasonOverride = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    TabTitle(title: L("Settings"))
                        .padding(.horizontal, 4)

                    proCard

                    VStack(spacing: 4) {
                        NavigationLink { BedtimeSettingsPage() } label: {
                            BubbleRow(emoji: "🌙", tint: .indigo, title: L("Bedtime wind-down"),
                                      subtitle: bedtimeSummary) {
                                if storeManager.isBedtimeLocked { ProBadge(compact: true) }
                            }
                        }
                        Divider().padding(.leading, 52)
                        NavigationLink { ReminderSettingsPage() } label: {
                            BubbleRow(emoji: "🔔", tint: .orange, title: L("Reminders"),
                                      subtitle: streakNudgeEnabled ? L("Streak reminder at 8pm") : L("Off"))
                        }
                    }
                    .buttonStyle(.plain)
                    .bubbleCard(cornerRadius: 24, padding: 12)

                    VStack(spacing: 4) {
                        NavigationLink { LookSettingsPage() } label: {
                            BubbleRow(emoji: "🎨", tint: .pink, title: L("Look"), subtitle: lookSummary)
                        }
                        Divider().padding(.leading, 52)
                        NavigationLink { LanguageSettingsPage() } label: {
                            BubbleRow(emoji: "🌍", tint: .teal, title: L("Language"),
                                      subtitle: l10n.language.nativeName)
                        }
                    }
                    .buttonStyle(.plain)
                    .bubbleCard(cornerRadius: 24, padding: 12)

                    VStack(spacing: 4) {
                        NavigationLink { SupportView() } label: {
                            BubbleRow(emoji: "💡", tint: .yellow, title: L("Support & FAQ"))
                        }
                        Divider().padding(.leading, 52)
                        NavigationLink { ContactView() } label: {
                            BubbleRow(emoji: "💬", tint: .green, title: L("Contact Us"))
                        }
                        Divider().padding(.leading, 52)
                        NavigationLink { PrivacyPolicyView() } label: {
                            BubbleRow(emoji: "🔒", tint: .gray, title: L("Privacy Policy"))
                        }
                        Divider().padding(.leading, 52)
                        NavigationLink { TermsView() } label: {
                            BubbleRow(emoji: "📄", tint: .gray, title: L("Terms of Use"))
                        }
                    }
                    .buttonStyle(.plain)
                    .bubbleCard(cornerRadius: 24, padding: 12)

                    Text("Wakeout \(appVersion)")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .padding(.top, 4)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .background(SeasonalBackdrop(subtle: true))
            .toolbar(.hidden, for: .navigationBar)
            // While the paywall sheet is up IT owns the error alert.
            .storeErrorAlert(storeManager, enabled: router.paywall == nil)
        }
    }

    // MARK: - Pro

    /// Your plan. For a free user: what Basic is, what Pro adds, one button.
    /// For a subscriber: a thank-you and the manage link.
    @ViewBuilder
    private var proCard: some View {
        if storeManager.isPro {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Text("👑").font(.title)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(L("Wakeout Pro is active"))
                            .font(.headline.weight(.heavy))
                        Text(L("Every exercise, every sound, your coach on every session."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if storeManager.isSubscriber {
                    Link(L("Manage subscription"), destination: AppInfo.manageSubscriptionsURL)
                        .font(.subheadline.weight(.semibold))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .bubbleCard(cornerRadius: 24, padding: 16)
        } else {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Text("👑").font(.title)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(L("You're on Wakeout Basic"))
                            .font(.headline.weight(.heavy))
                        Text(L("Free forever: one alarm, push-ups and squats, the classic sounds."))
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.9))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Text(L("Pro adds every exercise, 100+ sounds, your coach on every session, wake-up check and more alarms."))
                    .font(.subheadline.weight(.medium))
                    .fixedSize(horizontal: false, vertical: true)
                Button { router.paywall = .general } label: {
                    Text(L("See Pro"))
                        .font(.headline)
                        .foregroundStyle(Theme.indigo)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(.white, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                Button {
                    Task { await storeManager.restore() }
                } label: {
                    Text(L("Restore Purchases"))
                        .font(.footnote.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
            }
            .foregroundStyle(.white)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.gradient, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .shadow(color: Theme.indigo.opacity(0.3), radius: 14, y: 6)
        }
    }

    // MARK: - Summaries

    private var bedtimeSummary: String {
        guard bedtimeEnabled, !storeManager.isBedtimeLocked else {
            return L("A few easy reps, then lights out.")
        }
        var c = DateComponents(); c.hour = bedtimeHour; c.minute = bedtimeMinute
        let date = Calendar.current.date(from: c) ?? Date()
        return L("On · %@", date.formatted(.dateTime.hour().minute().locale(AppLanguage.current.locale)))
    }

    private var lookSummary: String {
        let theme: String
        switch appTheme {
        case "dark": theme = L("Dark")
        case "light": theme = L("Light")
        default: theme = L("Automatic")
        }
        let season = Season(rawValue: seasonOverride).map { "\($0.emoji) \($0.title)" } ?? L("Follow the calendar")
        return "\(theme) · \(season)"
    }

    private var appVersion: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(v) (\(b))"
    }
}

// MARK: - Page scaffold

/// A settings sub-page: seasonal backdrop, scrolling bubble cards.
private struct SettingsPage<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        ScrollView {
            VStack(spacing: 14) { content() }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 24)
        }
        .background(SeasonalBackdrop(subtle: true))
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
    }
}

// MARK: - Bedtime

/// The bedtime wind-down: a calm alarm at night that asks for a few easy
/// reps before bed. Pro.
private struct BedtimeSettingsPage: View {
    @EnvironmentObject private var storeManager: StoreManager
    @EnvironmentObject private var engine: AlarmEngine
    @EnvironmentObject private var router: AppRouter

    @AppStorage(AppSettings.bedtimeEnabled) private var bedtimeEnabled = false
    @AppStorage(AppSettings.bedtimeHour) private var bedtimeHour = 22
    @AppStorage(AppSettings.bedtimeMinute) private var bedtimeMinute = 30
    @AppStorage(AppSettings.bedtimeReps) private var bedtimeReps = 5
    @AppStorage(AppSettings.bedtimeExercise) private var bedtimeExercise = Exercise.pushup.rawValue

    private var exercise: Exercise { Exercise(rawValue: bedtimeExercise) ?? .pushup }
    private let season = Season.current

    var body: some View {
        SettingsPage(title: L("Bedtime wind-down")) {
            VStack(spacing: 12) {
                Text("🌙").font(.system(size: 46))
                Text(L("A soft chime, a few easy reps, then lights out."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Toggle(isOn: Binding(
                    get: { bedtimeEnabled && !storeManager.isBedtimeLocked },
                    set: { on in
                        if on, storeManager.isBedtimeLocked {
                            router.paywall = .bedtime
                        } else {
                            bedtimeEnabled = on
                        }
                    })) {
                    HStack(spacing: 8) {
                        Text(L("Bedtime alarm")).font(.body.weight(.bold))
                        if storeManager.isBedtimeLocked { ProBadge() }
                    }
                }
                .tint(season.accent)
            }
            .bubbleCard()

            if bedtimeEnabled, !storeManager.isBedtimeLocked {
                VStack(spacing: 12) {
                    DatePicker(L("Bedtime"), selection: bedtimeBinding, displayedComponents: .hourAndMinute)
                        .font(.body.weight(.semibold))
                        .environment(\.locale, AppLanguage.current.locale)
                    Divider()
                    HStack {
                        Text(L("Exercise")).font(.body.weight(.semibold))
                        Spacer()
                        Picker(L("Exercise"), selection: $bedtimeExercise) {
                            // Calm moves only — nobody wants burpees at 10pm.
                            ForEach([Exercise.pushup, .squat, .plank, .situp, .lunge]) { e in
                                Text(e.title).tag(e.rawValue)
                            }
                        }
                        .tint(season.accent)
                    }
                    Divider()
                    Stepper(value: $bedtimeReps, in: 1...30) {
                        Text(exercise.amountText(exercise.kind == .hold ? bedtimeReps * 5 : bedtimeReps))
                            .font(.body.weight(.semibold))
                            .monospacedDigit()
                    }
                }
                .bubbleCard()
            }
        }
        // Bedtime is a real (calm) alarm, so it needs the alarm permission
        // like any other — `refreshPermission` prompts if it never has.
        .onChange(of: bedtimeEnabled) { _, on in
            engine.applySettings()
            if on { Task { await engine.refreshPermission() } }
        }
        // One reschedule per wheel change, not one per component.
        .onChange(of: bedtimeHour * 60 + bedtimeMinute) { _, _ in engine.applySettings() }
        .onChange(of: bedtimeReps) { _, _ in engine.applySettings() }
        .onChange(of: bedtimeExercise) { _, _ in engine.applySettings() }
    }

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
}

// MARK: - Reminders

private struct ReminderSettingsPage: View {
    @EnvironmentObject private var engine: AlarmEngine
    @AppStorage(AppSettings.streakNudgeEnabled) private var streakNudgeEnabled = true

    /// Notifications were denied at the system level, so an enabled reminder
    /// can't actually appear. Drives an informational note with a
    /// user-initiated Settings link — never an automatic redirect.
    @State private var notificationsDenied = false

    var body: some View {
        SettingsPage(title: L("Reminders")) {
            VStack(alignment: .leading, spacing: 12) {
                Toggle(isOn: $streakNudgeEnabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("Streak reminder (8pm)")).font(.body.weight(.bold))
                        Text(L("One nudge in the evening if today isn't done yet."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .tint(Season.current.accent)

                if streakNudgeEnabled && notificationsDenied {
                    Divider()
                    Text(L("Notifications are off for Wakeout, so reminders won't appear. Alarms still ring."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button {
                        PermissionsChecker.openSettings()
                    } label: {
                        Label(L("Allow notifications in Settings"), systemImage: "bell.slash")
                            .font(.subheadline.weight(.semibold))
                    }
                } else {
                    Text(L("Optional. Alarms ring even with notifications off."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .bubbleCard()
        }
        // Turning a reminder ON is the in-context moment to ask for
        // notification permission (if the system hasn't asked yet).
        .onChange(of: streakNudgeEnabled) { _, on in
            engine.applySettings()
            if on {
                Task {
                    _ = await PermissionsChecker.requestNotificationsIfUndetermined()
                    await refreshNotificationStatus()
                }
            }
        }
        .task { await refreshNotificationStatus() }
        // Coming back from Settings after flipping notifications on: the
        // "denied" note must clear without leaving the page.
        .onReceive(NotificationCenter.default.publisher(
            for: UIApplication.didBecomeActiveNotification)) { _ in
            Task { await refreshNotificationStatus() }
        }
    }

    private func refreshNotificationStatus() async {
        let status = await UNUserNotificationCenter.current()
            .notificationSettings().authorizationStatus
        notificationsDenied = (status == .denied)
    }
}

// MARK: - Look

private struct LookSettingsPage: View {
    @AppStorage(AppSettings.appTheme) private var appTheme = "system"
    /// Follow the calendar (the default) or pin a season to see its
    /// wallpaper, colours and sound shelves any time of year.
    @AppStorage(Season.overrideKey) private var seasonOverride = ""

    private let columns = [GridItem(.adaptive(minimum: 96), spacing: 8)]

    var body: some View {
        SettingsPage(title: L("Look")) {
            VStack(alignment: .leading, spacing: 12) {
                BubbleHeader(emoji: "🌗", title: L("Appearance"))
                HStack(spacing: 8) {
                    themeButton("system", L("Automatic"), "circle.lefthalf.filled")
                    themeButton("light", L("Light"), "sun.max.fill")
                    themeButton("dark", L("Dark"), "moon.fill")
                }
            }
            .bubbleCard()

            VStack(alignment: .leading, spacing: 12) {
                BubbleHeader(emoji: "🎉", title: L("Season"),
                             subtitle: L("The wallpaper, colours and holiday sounds change with the season. Pin one to preview it."))
                LazyVGrid(columns: columns, spacing: 8) {
                    seasonButton("", "🗓️", L("Follow the calendar"))
                    ForEach(Season.allCases) { season in
                        seasonButton(season.rawValue, season.emoji, season.title)
                    }
                }
            }
            .bubbleCard()
        }
    }

    private func themeButton(_ value: String, _ title: String, _ icon: String) -> some View {
        let on = appTheme == value
        return Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { appTheme = value }
        } label: {
            VStack(spacing: 6) {
                Image(systemName: icon).font(.title3.weight(.semibold))
                Text(title).font(.caption.weight(.bold)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(on ? AnyShapeStyle(Season.current.gradient) : AnyShapeStyle(Color.secondary.opacity(0.12))))
            .foregroundStyle(on ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
    }

    private func seasonButton(_ value: String, _ emoji: String, _ title: String) -> some View {
        let on = seasonOverride == value
        return Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { seasonOverride = value }
        } label: {
            VStack(spacing: 4) {
                Text(emoji).font(.title2)
                Text(title)
                    .font(.caption2.weight(.bold))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, minHeight: 64)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(on ? Theme.accent.opacity(0.18) : Color.secondary.opacity(0.10)))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(on ? Theme.accent : .clear, lineWidth: 2))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Language

private struct LanguageSettingsPage: View {
    @EnvironmentObject private var l10n: L10n

    var body: some View {
        SettingsPage(title: L("Language")) {
            VStack(spacing: 2) {
                ForEach(AppLanguage.allCases) { lang in
                    Button {
                        l10n.language = lang
                    } label: {
                        HStack {
                            Text(lang.nativeName)
                                .font(.body.weight(.semibold))
                                .foregroundStyle(.primary)
                            Spacer()
                            if lang == l10n.language {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.title3)
                                    .foregroundStyle(Season.current.accent)
                            }
                        }
                        .padding(.vertical, 11)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if lang != AppLanguage.allCases.last { Divider() }
                }
            }
            .bubbleCard(cornerRadius: 24, padding: 14)
        }
    }
}

#Preview {
    SettingsView()
        .environmentObject(StoreManager.shared)
        .environmentObject(AlarmEngine.shared)
        .environmentObject(AppRouter())
        .environmentObject(L10n.shared)
}
