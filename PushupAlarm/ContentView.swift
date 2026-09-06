import SwiftUI
import UIKit

/// Root screen: the list of alarms.
///
/// Milestone 6 gated the app behind Pro. Milestone 7 shows first-launch
/// onboarding (with in-context permissions).
struct ContentView: View {
    @EnvironmentObject private var store: AlarmStore
    @EnvironmentObject private var stats: StatsStore
    @EnvironmentObject private var storeManager: StoreManager
    @EnvironmentObject private var engine: AlarmEngine
    @EnvironmentObject private var l10n: L10n

    /// "system" until the user first taps the theme toggle; then "light"/"dark".
    @AppStorage(AppSettings.appTheme) private var appTheme = "system"

    /// Accessibility settings that widen toolbar controls (Settings ›
    /// Accessibility › Display & Text Size). Bold Text sets
    /// `legibilityWeight == .bold`; Larger Text raises `dynamicTypeSize`.
    /// Both feed `isCompactToolbar` so the bar switches to our own "•••"
    /// menu before iOS can crush the controls into its broken one.
    @Environment(\.legibilityWeight) private var legibilityWeight
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// Persisted: has the user completed onboarding?
    @AppStorage(AppSettings.onboarded) private var onboarded = false

    /// Standing permission status (alarms + camera). Never blocks the app:
    /// anything missing surfaces as an informational banner with the reason
    /// and, only on an explicit tap, a route to the system prompt or
    /// Settings. Notifications are optional and aren't tracked here.
    @StateObject private var permissions = PermissionsChecker()

    /// Static snapshot of the energy orb for the compact "•••" menu row.
    @State private var orbIcon: UIImage?

    @State private var editorTarget: EditorTarget?
    @State private var showingStats = false
    @State private var showingPaywall = false
    @State private var showingSettings = false
    @State private var showingCoach = false

    var body: some View {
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
                if store.wakeAlarms.isEmpty {
                    Spacer()
                    emptyState
                    Spacer()
                } else {
                    List {
                        ForEach(store.wakeAlarms) { alarm in
                            Button {
                                editorTarget = .edit(alarm)
                            } label: {
                                AlarmRow(alarm: alarm)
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
                            showingPaywall = true
                        } label: {
                            Label(L("Upgrade"), systemImage: "crown.fill")
                                .font(.subheadline.weight(.semibold))
                        }
                        .tint(.orange)
                        .accessibilityLabel(L("Upgrade to Pro"))
                    }
                }
                // ONE toolbar item wrapping all trailing controls in an
                // HStack. iOS 26 collapses a crowded multi-item group into a
                // "•••" overflow menu (with unreliable taps) — e.g. the
                // moment the free-tier Upgrade button widens the bar. A
                // single item can never be split, so every control always
                // renders — as long as the bar is wide enough.
                //
                // With Display Zoom (Settings › Display & Brightness › Zoomed)
                // the bar is ~320pt, so even the single item can't fit and
                // iOS crushes it into a bare "•••" whose contents render
                // badly. On those narrow bars we draw our OWN overflow menu
                // instead: "+" stays visible (the primary action) and the
                // rest become proper rows with an icon and a name.
                ToolbarItem(placement: .navigationBarTrailing) {
                    if isCompactToolbar {
                        compactTrailingControls
                    } else {
                        fullTrailingControls
                    }
                }
            }
        }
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
        .sheet(isPresented: $showingPaywall) { PaywallView() }
        .sheet(isPresented: $showingSettings) { SettingsView() }
        .sheet(isPresented: $showingCoach) { AICoachView() }
        .fullScreenCover(item: $engine.ringingAlarm) { alarm in
            RingingView(alarm: alarm)
        }
        .fullScreenCover(isPresented: Binding(get: { !onboarded }, set: { _ in })) {
            OnboardingView {
                onboarded = true
                Task {
                    await engine.refreshPermission()
                    await permissions.refresh()
                }
            }
        }
        .task {
            await engine.configure(store: store, stats: stats)
            await permissions.refresh()
            renderOrbIcon()
        }
    }

    // MARK: - Toolbar

    /// True whenever the trailing controls might not fit inline — narrow
    /// bars (Display Zoom, small phones, the free-tier Upgrade button eating
    /// the leading side) AND accessibility settings that widen every
    /// control: Bold Text, Larger Text / accessibility Dynamic Type sizes,
    /// Button Shapes. Erring on the compact side is cheap (one extra tap
    /// for secondary controls); erring the other way lets iOS collapse the
    /// bar into a system overflow menu that renders our controls badly.
    private var isCompactToolbar: Bool {
        let screen = UIScreen.main
        let zoomed = screen.nativeScale > screen.scale + 0.01
        let width = screen.bounds.width
        let boldText = legibilityWeight == .bold || UIAccessibility.isBoldTextEnabled
        let largeText = dynamicTypeSize > .large
        let buttonShapes = UIAccessibility.buttonShapesEnabled
        if zoomed || boldText || largeText || buttonShapes { return true }
        return width < 360 || (!storeManager.isPro && width < 380)
    }

    /// Every control inline. Used when the bar has room.
    ///
    /// Each control is a `Label`, not a bare `Image`: the navigation bar
    /// shows only the icon, but if iOS ever collapses the item into its own
    /// overflow menu (fonts wider than we predicted), the rows still get an
    /// icon AND a name instead of rendering blank.
    private var fullTrailingControls: some View {
        HStack(spacing: 16) {
            Menu {
                languagePicker
            } label: {
                Label(L("Language"), systemImage: "globe")
            }
            .accessibilityLabel(L("Language"))

            Button { toggleTheme() } label: {
                Label(L("Appearance"), systemImage: themeIcon)
            }
            .accessibilityLabel(L("Appearance"))

            Button { addAlarmTapped() } label: {
                Label(L("Add alarm"), systemImage: "plus")
            }
            .accessibilityLabel(L("Add alarm"))

            Button { statsTapped() } label: {
                Label(L("Stats"), systemImage: "chart.bar.xaxis")
            }
            .accessibilityLabel(L("Stats"))

            Button { showingCoach = true } label: {
                // The coach's glowing energy orb IS its button. (Wrapping it
                // in a Label let the bar drop the custom icon on wide bars.)
                EnergyOrbView(size: 18)
                    .frame(width: 28, height: 28)
            }
            .accessibilityLabel(L("AI Coach"))

            Button { showingSettings = true } label: {
                Label(L("Settings"), systemImage: "gearshape")
            }
            .accessibilityLabel(L("Settings"))
        }
    }

    /// "+" plus a "•••" menu listing the remaining controls as icon + name
    /// rows. Used on narrow bars (Display Zoom).
    private var compactTrailingControls: some View {
        HStack(spacing: 16) {
            Button { addAlarmTapped() } label: {
                Label(L("Add alarm"), systemImage: "plus")
            }
            .accessibilityLabel(L("Add alarm"))

            Menu {
                Button { showingCoach = true } label: {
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
                Button { showingSettings = true } label: {
                    Label(L("Settings"), systemImage: "gearshape")
                }
                Divider()
                Button { toggleTheme() } label: {
                    Label(L("Appearance"), systemImage: themeIcon)
                }
                Menu {
                    languagePicker
                } label: {
                    Label(L("Language"), systemImage: "globe")
                }
            } label: {
                Label(L("More"), systemImage: "ellipsis.circle")
            }
            .accessibilityLabel(L("More"))
        }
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

    private var themeIcon: String {
        appTheme == "dark" ? "moon.fill" : "sun.max.fill"
    }

    private func toggleTheme() {
        appTheme = (appTheme == "dark" ? "light" : "dark")
    }

    // MARK: - Gated actions

    private func addAlarmTapped() {
        if storeManager.canAddAlarm(currentCount: store.wakeAlarms.count) {
            editorTarget = .new
        } else {
            showingPaywall = true
        }
    }

    private func statsTapped() {
        if storeManager.isPro { showingStats = true } else { showingPaywall = true }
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
            FormTile(onUnlock: { showingPaywall = true })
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
        Button { showingSettings = true } label: {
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
    @EnvironmentObject private var store: AlarmStore
    let alarm: Alarm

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
                set: { _ in store.toggle(alarm) }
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
