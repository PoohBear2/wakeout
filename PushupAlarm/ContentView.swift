import SwiftUI
import UIKit

/// Root screen: the list of alarms.
///
/// Milestone 6 gated the app behind Pro. Milestone 7 shows first-launch
/// onboarding (with in-context permissions).
///
/// Free tier: the first `StoreManager.freeAlarmLimit` alarms that ring are
/// free, with the full Pro feature set (every sound, form feedback, Stats;
/// one wake-up alarm at a time — see `StoreManager`). Once they're used up,
/// or a Pro subscription has lapsed
/// (`StoreManager.isLocked`), the list stays visible and browsable, but every
/// action on this screen — add, edit or toggle an alarm, free workout, AI
/// Coach, Settings, the bedtime strip — opens the paywall instead
/// (`gated`). No alarm rings until the user subscribes.
struct ContentView: View {
    @EnvironmentObject private var store: AlarmStore
    @EnvironmentObject private var stats: StatsStore
    @EnvironmentObject private var storeManager: StoreManager
    @EnvironmentObject private var engine: AlarmEngine
    @EnvironmentObject private var l10n: L10n

    /// "system" until the user first taps the theme toggle; then "light"/"dark".
    @AppStorage(AppSettings.appTheme) private var appTheme = "system"
    /// The scheme the app is ACTUALLY showing right now — resolves "system"
    /// to whatever iOS is in. The Appearance menu item always offers the
    /// opposite of this, so the first tap on a dark system shows "Light".
    @Environment(\.colorScheme) private var colorScheme

    /// Persisted: has the user completed onboarding?
    @AppStorage(AppSettings.onboarded) private var onboarded = false
    /// The post-onboarding paywall is shown exactly once per install.
    @AppStorage(AppSettings.onboardingPaywallShown) private var onboardingPaywallShown = false

    /// Standing permission status (alarms + camera). Never blocks the app:
    /// anything missing surfaces as an informational banner with the reason
    /// and, only on an explicit tap, a route to the system prompt or
    /// Settings. Notifications are optional and aren't tracked here.
    @StateObject private var permissions = PermissionsChecker()

    /// Static snapshot of the energy orb for the compact "•••" menu row.
    @State private var orbIcon: UIImage?

    @State private var editorTarget: EditorTarget?
    @State private var showingStats = false
    /// The paywall sheet, tagged with WHERE it was opened from (copy +
    /// analytics differ per moment). nil = not showing.
    @State private var paywall: PaywallContext?
    @State private var showingSettings = false
    @State private var showingCoach = false
    /// Free workout cover (the workout button next to "+").
    @State private var showingWorkout = false
    /// True from the moment the workout cover is requested until its
    /// dismissal has fully COMPLETED (`onDismiss`). While it's up, an alarm
    /// that starts ringing is held back from the ringing cover — two
    /// full-screen covers can't present at once — and handed over the
    /// instant the workout cover is gone.
    @State private var workoutCoverUp = false

    /// Free alarms used up and not Pro: every action opens the paywall.
    /// Runs `action` otherwise.
    private func gated(_ action: () -> Void) {
        if storeManager.isLocked {
            paywall = .locked
        } else {
            action()
        }
    }

    var body: some View {
        mainScreen
        .onReceive(NotificationCenter.default.publisher(
            for: UIApplication.didBecomeActiveNotification)) { _ in
            // Re-evaluate on every return to the foreground so the banner
            // appears/disappears the moment access changes in Settings.
            Task { await permissions.refresh() }
        }
        .sheet(item: $editorTarget) { target in
            SetAlarmView(existing: target.alarm)
        }
        .sheet(isPresented: $showingStats) { StatsView() }
        .sheet(item: $paywall) { PaywallView(context: $0) }
        .sheet(isPresented: $showingSettings) { SettingsView() }
        .sheet(isPresented: $showingCoach) { AICoachView() }
        .fullScreenCover(item: Binding(
            get: { workoutCoverUp ? nil : engine.ringingAlarm },
            set: { if !workoutCoverUp { engine.ringingAlarm = $0 } }
        )) { alarm in
            RingingView(alarm: alarm)
        }
        .fullScreenCover(isPresented: $showingWorkout,
                         onDismiss: { workoutCoverUp = false }) {
            FreeWorkoutView()
        }
        // A real alarm always wins: close the free workout so the ringing
        // challenge can take over (see `workoutCoverUp`).
        .onChange(of: engine.ringingAlarm?.id) { _, id in
            if id != nil, showingWorkout { showingWorkout = false }
            // The free alarm's celebration just closed: this is the moment
            // the product has proven itself, so make the offer NOW rather
            // than when they next tap a locked button. Small delay — the
            // full-screen cover must finish dismissing before a sheet can
            // present.
            if id == nil, engine.postAlarmUpsellDue {
                engine.postAlarmUpsellDue = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                    if paywall == nil, !storeManager.isPro { paywall = .postAlarm }
                }
            }
        }
        .fullScreenCover(isPresented: Binding(get: { !onboarded }, set: { _ in })) {
            OnboardingView {
                onboarded = true
                Analytics.log(.onboardingDone)
                Task {
                    await engine.refreshPermission()
                    await permissions.refresh()
                }
                // The onboarding paywall: free alarm explained, trial
                // offered, always closable. Once per install. Normally
                // already shown INSIDE onboarding (before the permission
                // prompts); this is the remote-config fallback placement.
                if !onboardingPaywallShown, !storeManager.isPro {
                    onboardingPaywallShown = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                        if paywall == nil { paywall = .onboarding }
                    }
                }
            }
        }
        .task {
            await engine.configure(store: store, stats: stats)
            await permissions.refresh()
            renderOrbIcon()
        }
    }

    private var mainScreen: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Pinned page title. The system LARGE navigation title is
                // tied to the List's scroll position, so rubber-banding the
                // alarm list made "Alarms" expand and overlap the header and
                // permission banners. Drawing our own title (and keeping the
                // navigation bar inline + untitled) pins the title, header,
                // and banners in place — scrolling moves ONLY the alarm rows.
                Text(L("Alarms"))
                    .font(.largeTitle.weight(.bold))
                    .tracking(-0.5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 8)
                motivationHeader
                if onboarded {
                    PermissionsBanner(permissions: permissions)
                }
                freeTierBanner
                if store.wakeAlarms.isEmpty {
                    Spacer()
                    emptyState
                    Spacer()
                } else {
                    List {
                        ForEach(store.wakeAlarms) { alarm in
                            Button {
                                gated { editorTarget = .edit(alarm) }
                            } label: {
                                AlarmRow(alarm: alarm, onToggle: {
                                    gated { store.toggle(alarm) }
                                })
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(Color.clear)
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) {
                                    store.delete(alarm)
                                } label: {
                                    Label(L("Delete"), systemImage: "trash")
                                }
                            }
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
                bedtimeRow(store.bedtimeAlarm)
            }
            .background(AppBackdrop())
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !storeManager.isPro {
                    ToolbarItem(placement: .navigationBarLeading) {
                        Button {
                            paywall = .general
                        } label: {
                            Label(L("Upgrade"), systemImage: "crown.fill")
                                .font(.subheadline.weight(.semibold))
                        }
                        .tint(.orange)
                        .accessibilityLabel(L("Upgrade to Pro"))
                    }
                }
                // ONE toolbar item holding exactly two fixed-size controls:
                // "+" (add alarm) and, directly to its right, a "•••" menu
                // with everything else. This is the ONLY trailing layout —
                // no device/zoom/text-size heuristics — so the bar looks
                // identical on every iPhone, Display Zoom setting, Dynamic
                // Type size, Bold Text, and iOS version. Two icon-only
                // controls always fit, so iOS never gets a chance to
                // collapse the group into its own overflow menu.
                ToolbarItem(placement: .navigationBarTrailing) {
                    trailingControls
                }
            }
        }
    }

    // MARK: - Toolbar

    /// Workout, "+", then a "•••" menu listing the remaining controls as
    /// icon + name rows. Both are icon-only with a fixed hit size, so their width does
    /// not change with Dynamic Type, Bold Text, Button Shapes, or Display
    /// Zoom — the pair renders the same everywhere.
    private var trailingControls: some View {
        HStack(spacing: 12) {
            // Free workout: straight into the pushup camera, no alarm needed.
            Button { gated { startWorkout() } } label: {
                Label(L("Free workout"), systemImage: "figure.strengthtraining.traditional")
                    .labelStyle(.iconOnly)
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(L("Free workout"))

            Button { addAlarmTapped() } label: {
                Label(L("Add alarm"), systemImage: "plus")
                    .labelStyle(.iconOnly)
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(L("Add alarm"))

            Menu {
                Button { gated { showingCoach = true } } label: {
                    // Menu rows can't host live views, so the orb is
                    // rendered once to a bitmap and used as the row icon.
                    Label {
                        Text(L("AI Coach"))
                    } icon: {
                        if let orbIcon {
                            Image(uiImage: orbIcon).renderingMode(.original)
                        } else {
                            Image(systemName: "circle.fill")
                        }
                    }
                }
                Button { statsTapped() } label: {
                    Label(L("Stats"), systemImage: "chart.bar.xaxis")
                }
                Button { gated { showingSettings = true } } label: {
                    Label(L("Settings"), systemImage: "gearshape")
                }
                Divider()
                Button { toggleTheme() } label: {
                    Label(themeLabel, systemImage: themeIcon)
                }
                Menu {
                    languagePicker
                } label: {
                    Label(L("Language"), systemImage: "globe")
                }
            } label: {
                Label(L("More"), systemImage: "ellipsis.circle")
                    .labelStyle(.iconOnly)
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(L("More"))
        }
        .fixedSize()
        .dynamicTypeSize(.large)
    }

    private var languagePicker: some View {
        Picker(L("Language"), selection: $l10n.language) {
            ForEach(AppLanguage.allCases) { lang in
                Text(lang.nativeName).tag(lang)
            }
        }
    }

    @MainActor private func renderOrbIcon() {
        guard orbIcon == nil else { return }
        let renderer = ImageRenderer(content: EnergyOrbView(size: 16).frame(width: 26, height: 26))
        renderer.scale = UIScreen.main.scale
        orbIcon = renderer.uiImage
    }

    /// The scheme currently on screen. When the user hasn't picked one yet
    /// (`appTheme == "system"`) that is the system's scheme, read from the
    /// environment; otherwise their explicit choice.
    private var effectiveScheme: ColorScheme {
        switch appTheme {
        case "dark": return .dark
        case "light": return .light
        default: return colorScheme
        }
    }

    /// The menu item advertises the appearance you'd SWITCH TO — the opposite
    /// of what's on screen: a sun while the app is dark, a moon while light.
    private var themeIcon: String {
        effectiveScheme == .dark ? "sun.max.fill" : "moon.fill"
    }

    private var themeLabel: String {
        effectiveScheme == .dark ? L("Light Mode") : L("Dark Mode")
    }

    private func toggleTheme() {
        appTheme = (effectiveScheme == .dark ? "light" : "dark")
    }

    // MARK: - Actions

    private func addAlarmTapped() {
        gated {
            if storeManager.canAddAlarm(currentCount: store.wakeAlarms.count) {
                editorTarget = .new
            } else {
                paywall = .secondAlarm
            }
        }
    }

    private func startWorkout() {
        guard engine.ringingAlarm == nil else { return }
        workoutCoverUp = true
        showingWorkout = true
    }

    private func statsTapped() {
        if storeManager.isStatsLocked { paywall = .locked } else { showingStats = true }
    }

    // MARK: - Free tier banner

    /// Tells free users where they stand BEFORE the lock, so the paywall is
    /// never a surprise: "Your first 2 alarms are free" → "1 free alarm
    /// left" → "Free alarms used — no alarm will ring" once they're spent
    /// (or Pro lapsed). Tapping opens the paywall. Hidden for Pro.
    @ViewBuilder
    private var freeTierBanner: some View {
        if !storeManager.isPro {
            let locked = storeManager.isLocked
            // Re-renders every second while the intro-price window is open
            // (for the countdown and so the banner changes the instant it
            // ends); otherwise a single static render.
            TimelineView(.periodic(from: .now, by: storeManager.onboardingOfferActive ? 1 : 3600)) { tl in
                let introEnds = storeManager.onboardingOfferExpiresAt.flatMap { $0 > tl.date ? $0 : nil }
                Button { paywall = locked ? .locked : .general } label: {
                    HStack(spacing: 10) {
                        Image(systemName: locked ? "lock.fill" : (introEnds != nil ? "timer" : "gift.fill"))
                            .foregroundStyle(locked ? Color.orange : (introEnds != nil ? Color.orange : Theme.accent))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(freeTierTitle)
                                .font(.subheadline.weight(.semibold))
                            if let introEnds, !locked {
                                Text(introCountdownLine(until: introEnds, now: tl.date))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.orange)
                                    .monospacedDigit()
                            } else {
                                Text(freeTierSubtitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Text(introEnds != nil ? L("Claim") : (storeManager.offersTrial ? L("Try free") : L("Upgrade")))
                            .font(.caption.weight(.bold))
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(Theme.gradient, in: Capsule())
                            .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .glassCard(cornerRadius: 14)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(locked ? Color.orange.opacity(0.6) : Color.clear, lineWidth: 1)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.plain)
                .padding(.horizontal)
                .padding(.bottom, 8)
                .accessibilityLabel(freeTierTitle + ". " + freeTierSubtitle)
            }
        }
    }

    /// "Intro price: $17.99 / yr instead of $29.99 · ends in 12:34" — every
    /// price read live from StoreKit.
    private func introCountdownLine(until ends: Date, now: Date) -> String {
        let secs = max(0, Int(ends.timeIntervalSince(now)))
        let clock = String(format: "%d:%02d", secs / 60, secs % 60)
        if let intro = storeManager.yearlyIntro, let std = storeManager.yearlyStandard {
            return L("Intro price %@ / yr instead of %@ · ends in %@", intro.displayPrice, std.displayPrice, clock)
        }
        return L("Intro price ends in %@", clock)
    }

    private var freeTierTitle: String {
        if storeManager.isLocked {
            return storeManager.hasEverBeenPro ? L("Your Pro plan has ended")
                                               : L("Free alarms used")
        }
        let n = storeManager.freeAlarmsRemaining
        if n == StoreManager.freeAlarmLimit { return L("Your first %d alarms are free", n) }
        return n == 1 ? L("1 free alarm left") : L("%d free alarms left", n)
    }

    private var freeTierSubtitle: String {
        if storeManager.isLocked {
            return L("No alarm will ring until you pick a plan.")
        }
        if let days = storeManager.trialDays {
            return L("Then %d days free with Pro — unlimited alarms, cancel anytime.", days)
        }
        return L("Unlock unlimited alarms anytime.")
    }

    // MARK: - Pieces

    /// Motivation strip on the alarm list: lifetime pushups + days completed.
    private var motivationHeader: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                motivationTile(value: stats.totalPushups,
                               label: L("total pushups"),
                               icon: "figure.strengthtraining.traditional",
                               tint: .orange)
                motivationTile(value: stats.dailyPushups().count,
                               label: L("days completed"),
                               icon: "calendar.badge.checkmark",
                               tint: .green)
            }
            // Full-width form tile, same height as the two above (M12).
            FormTile(onUnlock: { paywall = .locked })
        }
        .padding(.horizontal)
        .padding(.top, 4)
        .padding(.bottom, 8)
    }

    private func motivationTile(value: Int, label: String,
                                icon: String, tint: Color) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(value)")
                    .font(.title2.weight(.bold))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                Text(label)
                    .techLabel()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .glassCard(cornerRadius: 16)
    }

    /// The bedtime alarm lives in Settings; this quiet strip just shows it's
    /// on and opens Settings to change it.
    /// Always shown: the current bedtime when it's on, an invitation when
    /// it's off.
    private func bedtimeRow(_ alarm: Alarm?) -> some View {
        Button { gated { showingSettings = true } } label: {
            HStack(spacing: 10) {
                Image(systemName: alarm == nil ? "moon.stars" : "moon.stars.fill")
                    .foregroundStyle(Theme.violet)
                Text(alarm.map { L("Bedtime pushups · %@ · %d reps", $0.displayTime, $0.pushupCount) }
                     ?? L("Set Bedtime Pushups!"))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(alarm == nil ? .primary : .secondary)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .glassCard(cornerRadius: 14)
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .padding(.horizontal)
        .padding(.bottom, 8)
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "alarm")
                .font(.system(size: 46, weight: .light))
                .foregroundStyle(Theme.gradient)
                .padding(26)
                .glassCard(cornerRadius: 28)
            Text(L("No alarms yet"))
                .font(.headline)
                .padding(.top, 6)
            Text(L("Tap + to add one."))
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

}

private enum EditorTarget: Identifiable {
    case new
    case edit(Alarm)

    var id: String {
        switch self {
        case .new: return "new"
        case .edit(let alarm): return alarm.id.uuidString
        }
    }

    var alarm: Alarm? {
        if case .edit(let alarm) = self { return alarm }
        return nil
    }
}

private struct AlarmRow: View {
    let alarm: Alarm
    /// The switch was flipped. The list decides what that means (toggle
    /// the alarm, or open the paywall once the free alarms are gone).
    let onToggle: () -> Void

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 5) {
                Text(alarm.displayTime)
                    .font(.system(size: 40, weight: .bold))
                    .monospacedDigit()
                    .tracking(-0.5)
                    .foregroundStyle(alarm.isEnabled ? .primary : .tertiary)
                Text("\(alarm.repeatSummary) · \(alarm.pushupCount) \(alarm.exercise.noun) · \(alarm.difficulty.title)")
                    .font(.caption.weight(.medium))
                    .tracking(0.3)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("", isOn: Binding(
                get: { alarm.isEnabled },
                set: { _ in onToggle() }
            ))
            .labelsHidden()
            .tint(Theme.accent)
            .scaleEffect(1.35)
            .padding(.leading, 10)
        }
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }
}

#Preview {
    ContentView()
        .environmentObject(AlarmStore())
        .environmentObject(StatsStore())
        .environmentObject(StoreManager.shared)
        .environmentObject(AlarmEngine.shared)
        .environmentObject(L10n.shared)
}
