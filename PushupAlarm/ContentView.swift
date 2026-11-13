import SwiftUI
import UIKit

/// The root of the app: five tabs, plus everything that presents over them.
///
///   ⏰ Alarms · 🤸 Exercises · ✨ Coach · 📊 Stats · ⚙️ Settings
///
/// Every full-screen presentation lives HERE, in one place, because the
/// ringing alarm must always be able to take over: onboarding, the alarm's
/// challenge, a practice session and the paywall are all owned by this view
/// and asked for through `AppRouter`.
///
/// Free vs Pro (see `StoreManager`): the free alarm always rings. Things
/// that are Pro carry a small crown and open the paywall when tapped —
/// nothing else in the app asks for money, apart from the single offer at
/// the end of onboarding and a rare one after a beaten alarm.
struct ContentView: View {
    @EnvironmentObject private var store: AlarmStore
    @EnvironmentObject private var stats: StatsStore
    @EnvironmentObject private var storeManager: StoreManager
    @EnvironmentObject private var engine: AlarmEngine

    @StateObject private var router = AppRouter()

    /// Persisted: has the user completed onboarding?
    @AppStorage(AppSettings.onboarded) private var onboarded = false
    /// The post-onboarding paywall is shown exactly once per install.
    @AppStorage(AppSettings.onboardingPaywallShown) private var onboardingPaywallShown = false

    /// Standing permission status (alarms + camera). Never blocks the app:
    /// anything missing surfaces as an informational banner with the reason
    /// and, only on an explicit tap, a route to the system prompt or
    /// Settings.
    @StateObject private var permissions = PermissionsChecker()

    /// True from the moment the practice cover is requested until its
    /// dismissal has fully COMPLETED. While it's up, an alarm that starts
    /// ringing is held back from the ringing cover — two full-screen covers
    /// can't present at once — and handed over the instant practice is gone.
    @State private var practiceCoverUp = false

    /// Read here so that pinning a season in Settings re-renders every tab
    /// (wallpaper, particles, accent) the moment it changes.
    @AppStorage(Season.overrideKey) private var seasonOverride = ""
    private var season: Season { Season.current }

    var body: some View {
        let _ = seasonOverride
        TabView(selection: $router.tab) {
            AlarmsView(permissions: permissions, onboarded: onboarded)
                .tabItem { Label(L("Alarms"), systemImage: "alarm.fill") }
                .tag(AppTab.alarms)
            ExercisesView()
                .tabItem { Label(L("Exercises"), systemImage: "figure.jumprope") }
                .tag(AppTab.exercises)
            CoachView()
                .tabItem { Label(L("Coach"), systemImage: "sparkles") }
                .tag(AppTab.coach)
            StatsView()
                .tabItem { Label(L("Stats"), systemImage: "chart.bar.fill") }
                .tag(AppTab.stats)
            SettingsView()
                .tabItem { Label(L("Settings"), systemImage: "gearshape.fill") }
                .tag(AppTab.settings)
        }
        .tint(season.accent)
        // A few of the season's particles drift in FRONT of the screens too,
        // so the season is visible even where cards cover the wallpaper.
        .overlay {
            SeasonalBackdrop(season: season, overlay: true)
                .allowsHitTesting(false)
        }
        // Everything under a full-screen cover (alarm, practice, onboarding)
        // is hidden: stop its particles so they don't compete with the
        // screen on top. Applied BEFORE the covers, so their content is not
        // affected.
        .environment(\.seasonalPaused,
                     engine.ringingAlarm != nil || router.practice != nil || !onboarded)
        .environmentObject(router)
        .onReceive(NotificationCenter.default.publisher(
            for: UIApplication.didBecomeActiveNotification)) { _ in
            // Re-evaluate on every return to the foreground so the banner
            // appears/disappears the moment access changes in Settings.
            Task { await permissions.refresh() }
        }
        .sheet(item: $router.paywall) { PaywallView(context: $0) }
        .fullScreenCover(item: Binding(
            get: { practiceCoverUp ? nil : engine.ringingAlarm },
            set: { if !practiceCoverUp { engine.ringingAlarm = $0 } }
        )) { alarm in
            RingingView(alarm: alarm)
        }
        .fullScreenCover(item: $router.practice, onDismiss: { practiceCoverUp = false }) { exercise in
            FreeWorkoutView(exercise: exercise)
        }
        .onChange(of: router.practice) { _, exercise in
            if exercise != nil {
                // A real alarm always wins: never start practice over a ring.
                if engine.ringingAlarm != nil { router.practice = nil } else { practiceCoverUp = true }
            }
        }
        .onChange(of: engine.ringingAlarm?.id) { _, id in
            // A real alarm always wins: close practice so the ringing
            // challenge can take over (see `practiceCoverUp`).
            if id != nil, router.practice != nil { router.practice = nil }
            // A celebration just closed and this is one of the rare moments
            // the app makes an offer nobody asked for (see `StoreManager` ▸
            // Proactive offers). Small delay — the full-screen cover must
            // finish dismissing before a sheet can present.
            if id == nil, engine.postAlarmUpsellDue {
                engine.postAlarmUpsellDue = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                    guard router.paywall == nil, !storeManager.isPro else { return }
                    storeManager.noteProactiveOfferShown()
                    router.paywall = storeManager.isLocked ? .locked : .postAlarm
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
                // The onboarding offer, once per install. Normally already
                // shown INSIDE onboarding as its closing screen; this is the
                // remote-config fallback placement.
                if !onboardingPaywallShown, !storeManager.isPro {
                    onboardingPaywallShown = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                        if router.paywall == nil { router.paywall = .onboarding }
                    }
                }
            }
        }
        .task {
            await engine.configure(store: store, stats: stats)
            await permissions.refresh()
            #if DEBUG
            DebugHooks.apply(router: router, store: store, stats: stats, engine: engine)
            #endif
        }
        #if DEBUG
        .modifier(DebugScreenHost())
        #endif
    }
}

// MARK: - Alarms tab

/// The home tab: today's greeting, the next ring, your streak, your alarms.
struct AlarmsView: View {
    @EnvironmentObject private var store: AlarmStore
    @EnvironmentObject private var stats: StatsStore
    @EnvironmentObject private var storeManager: StoreManager
    @EnvironmentObject private var engine: AlarmEngine
    @EnvironmentObject private var router: AppRouter

    @ObservedObject var permissions: PermissionsChecker
    let onboarded: Bool

    @State private var editorTarget: EditorTarget?
    @State private var showingQuickAlarm = false

    /// The season in effect (re-read on every render so a preview pin in
    /// Settings takes effect at once).
    private var season: Season { Season.current }

    /// Alarms that count toward the free tier's single slot (quick alarms
    /// are throwaway and don't).
    private var slotAlarms: Int { store.wakeAlarms.filter { !$0.isQuick }.count }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottomTrailing) {
                VStack(spacing: 0) {
                    // Pinned header: the greeting, the glance tiles and any
                    // banner stay put; only the alarm cards scroll.
                    greetingHeader
                    lockedNotice
                    WakeCheckCard()
                    glanceTiles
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
                                    AlarmCard(alarm: alarm, season: season,
                                              fallsBack: storeManager.effective(alarm).exercise != alarm.exercise,
                                              onToggle: { store.toggle(alarm) })
                                }
                                .buttonStyle(.plain)
                                .listRowBackground(Color.clear)
                                .listRowSeparator(.hidden)
                                .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                    Button(role: .destructive) {
                                        store.delete(alarm)
                                    } label: {
                                        Label(L("Delete"), systemImage: "trash")
                                    }
                                }
                            }
                            if let bedtime = store.bedtimeAlarm, !storeManager.isBedtimeLocked {
                                Button { router.tab = .settings } label: { bedtimeRow(bedtime) }
                                    .buttonStyle(.plain)
                                    .listRowBackground(Color.clear)
                                    .listRowSeparator(.hidden)
                                    .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                            }
                            // Room to scroll the last card clear of the "+".
                            Color.clear.frame(height: 76)
                                .listRowBackground(Color.clear)
                                .listRowSeparator(.hidden)
                        }
                        .listStyle(.plain)
                        .scrollContentBackground(.hidden)
                    }
                }

                addButton
                    .padding(.trailing, 20)
                    .padding(.bottom, 16)
            }
            .background(SeasonalBackdrop(season: season))
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                if !storeManager.isPro {
                    // The one standing mention of Pro on this screen: a
                    // small crown. No banner, no countdown.
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button {
                            router.paywall = .general
                        } label: {
                            ProBadge()
                        }
                        .accessibilityLabel(L("Upgrade to Pro"))
                    }
                }
            }
            .sheet(item: $editorTarget) { target in
                SetAlarmView(existing: target.alarm, presetExercise: target.preset)
            }
            .sheet(isPresented: $showingQuickAlarm) {
                QuickAlarmSheet()
                    .presentationDetents([.height(430)])
            }
            .onChange(of: router.alarmPreset) { _, exercise in
                // "Use this for my alarm" from the catalog: edit the user's
                // alarm if they have one, otherwise start a new one.
                guard let exercise else { return }
                router.alarmPreset = nil
                if let first = store.wakeAlarms.first(where: { !$0.isQuick }) {
                    editorTarget = .edit(first, preset: exercise)
                } else {
                    editorTarget = .new(preset: exercise)
                }
            }
        }
    }

    // MARK: - Header

    /// The page title is a wish for today — "Good morning!", "Happy
    /// Friday! 🎉", "Merry Christmas! 🎄" — with a small live "Rings in
    /// 7h 12m" line under it. Re-evaluated every 30 s.
    private var greetingHeader: some View {
        TimelineView(.periodic(from: .now, by: 30)) { tl in
            VStack(alignment: .leading, spacing: 3) {
                Text(Greeting.text(for: tl.date))
                    .font(.largeTitle.weight(.heavy))
                    .tracking(-0.5)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                if let next = nextRing(after: tl.date) {
                    HStack(spacing: 4) {
                        Image(systemName: "bell.fill").font(.caption2)
                        Text(L("Rings in %@", countdown(from: tl.date, to: next)))
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(season.accent)
                } else {
                    Text(L("Your AI exercise alarm"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
    }

    /// The soonest enabled wake-up alarm.
    private func nextRing(after date: Date) -> Date? {
        store.wakeAlarms
            .filter(\.isEnabled)
            .compactMap { $0.nextFireDate(after: date) }
            .min()
    }

    /// "23h 47m" / "47m" / "less than a minute".
    private func countdown(from: Date, to: Date) -> String {
        let minutes = max(0, Int(to.timeIntervalSince(from) / 60))
        let h = minutes / 60, m = minutes % 60
        if h == 0 && m == 0 { return L("less than a minute") }
        if h == 0 { return L("%dm", m) }
        return L("%dh %dm", h, m)
    }

    /// LEGACY hard-lock model only (`RemoteConfig.hardLockAfterFreeAlarms`):
    /// alarms are off until the user subscribes, and the screen must say so
    /// plainly. Never shown in the default freemium model.
    @ViewBuilder
    private var lockedNotice: some View {
        if storeManager.isLocked {
            Button { router.paywall = .locked } label: {
                HStack(spacing: 10) {
                    Image(systemName: "lock.fill").foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(storeManager.hasEverBeenPro ? L("Pro plan ended") : L("Free alarms used"))
                            .font(.subheadline.weight(.semibold))
                        Text(L("Alarms off until you pick a plan."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.tertiary)
                }
                .bubbleCard(cornerRadius: 18, padding: 12)
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.orange.opacity(0.6), lineWidth: 1))
                .contentShape(RoundedRectangle(cornerRadius: 18))
            }
            .buttonStyle(.plain)
            .padding(.horizontal)
            .padding(.bottom, 8)
        }
    }

    /// The bedtime wind-down lives in Settings; when it is on, this quiet
    /// row under the alarms shows it and jumps there.
    private func bedtimeRow(_ alarm: Alarm) -> some View {
        HStack(spacing: 8) {
            Text("🌙")
            Text(L("Bedtime wind-down · %@ · %@", alarm.displayTime, alarm.challengeText))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .bubbleCard(cornerRadius: 16, padding: 12)
        .contentShape(RoundedRectangle(cornerRadius: 16))
    }

    // MARK: - Glance tiles

    /// Streak, lifetime reps, and the coach's latest word — each a doorway
    /// to its tab.
    private var glanceTiles: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Button { router.tab = .stats } label: {
                    glanceTile(emoji: "🔥", value: stats.currentStreak, label: L("day streak"))
                }
                .buttonStyle(.plain)
                Button { router.tab = .stats } label: {
                    glanceTile(emoji: "💪", value: stats.totalReps, label: L("total reps"))
                }
                .buttonStyle(.plain)
            }
            Button { router.tab = .coach } label: { CoachTile() }
                .buttonStyle(.plain)
        }
        .padding(.horizontal)
        .padding(.bottom, 8)
    }

    private func glanceTile(emoji: String, value: Int, label: String) -> some View {
        HStack(spacing: 10) {
            Text(emoji).font(.title2)
            VStack(alignment: .leading, spacing: 0) {
                Text("\(value)")
                    .font(.title2.weight(.heavy))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                Text(label)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            Spacer(minLength: 0)
        }
        .bubbleCard(cornerRadius: 20, padding: 12)
        .contentShape(RoundedRectangle(cornerRadius: 20))
    }

    // MARK: - Add

    /// Big round "+": a new alarm, or a quick one that rings in a few
    /// minutes (naps, timers, "wake me in 20").
    private var addButton: some View {
        Menu {
            Button { addAlarmTapped() } label: {
                Label(L("New alarm"), systemImage: "alarm")
            }
            Button { showingQuickAlarm = true } label: {
                Label(L("Quick alarm"), systemImage: "bolt.fill")
            }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 26, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 64, height: 64)
                .background(Circle().fill(season.gradient))
                .overlay(Circle().strokeBorder(.white.opacity(0.3), lineWidth: 1))
                .shadow(color: season.accent.opacity(0.5), radius: 16, y: 8)
        } primaryAction: {
            addAlarmTapped()
        }
        .accessibilityLabel(L("Add alarm"))
    }

    private func addAlarmTapped() {
        if storeManager.canAddAlarm(currentCount: slotAlarms) {
            editorTarget = .new(preset: nil)
        } else {
            router.paywall = .secondAlarm
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            ExerciseBadge(exercise: .jumpingJack, size: 92)
            Text(L("No alarms yet"))
                .font(.title3.weight(.heavy))
                .padding(.top, 4)
            Text(L("Set one and move before you snooze."))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button { addAlarmTapped() } label: {
                Text(L("Set my first alarm"))
            }
            .buttonStyle(BubbleButtonStyle(season: season, compact: true))
            .padding(.top, 4)
        }
        .padding(.horizontal, 26)
        .padding(.vertical, 24)
        .bubbleCard(cornerRadius: 28)
        .padding(.horizontal, 36)
    }
}

private enum EditorTarget: Identifiable {
    case new(preset: Exercise?)
    case edit(Alarm, preset: Exercise? = nil)

    var id: String {
        switch self {
        case .new: return "new"
        case .edit(let alarm, _): return alarm.id.uuidString
        }
    }

    var alarm: Alarm? {
        if case .edit(let alarm, _) = self { return alarm }
        return nil
    }

    var preset: Exercise? {
        switch self {
        case .new(let preset): return preset
        case .edit(_, let preset): return preset
        }
    }
}

// MARK: - Alarm card

/// One alarm as a bubbly card: the week as little day dots, the time big,
/// the exercise and its colour, and a chunky toggle.
private struct AlarmCard: View {
    let alarm: Alarm
    let season: Season
    /// The alarm asks for a Pro exercise the user no longer has; it will
    /// ring with push-ups instead.
    let fallsBack: Bool
    let onToggle: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                dayDots
                Spacer()
                Toggle("", isOn: Binding(
                    get: { alarm.isEnabled },
                    set: { _ in onToggle() }
                ))
                .labelsHidden()
                .tint(season.accent)
                .scaleEffect(1.15)
                .padding(.trailing, 4)
            }
            Text(alarm.displayTime)
                .font(.system(size: 46, weight: .heavy))
                .monospacedDigit()
                .tracking(-1)
                .foregroundStyle(alarm.isEnabled ? .primary : .tertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            if !alarm.label.isEmpty {
                Text(alarm.label)
                    .font(.subheadline.weight(.bold))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                if alarm.surprise {
                    Text("🎲").font(.title3)
                } else {
                    ExerciseBadge(exercise: alarm.exercise, size: 30, animated: false)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(alarm.challengeText) · \(alarm.difficulty.title)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if fallsBack {
                        Text(L("Rings with push-ups on Basic"))
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.orange)
                    }
                }
                Spacer()
                if alarm.wakeCheckMinutes > 0 { Text("👀").font(.caption) }
                if alarm.gentleWakeSeconds > 0 { Text("🌅").font(.caption) }
                Text("\(AlarmSound.resolve(alarm.sound).category.emoji)")
                    .font(.caption)
            }
        }
        .bubbleCard(cornerRadius: 24, padding: 18)
        .opacity(alarm.isEnabled ? 1 : 0.7)
        .contentShape(RoundedRectangle(cornerRadius: 24))
    }

    /// S M T W T F S, with the alarm's days lit in the season's accent.
    /// A one-off alarm shows "Once" (or "Quick") instead.
    @ViewBuilder
    private var dayDots: some View {
        if alarm.repeatDays.isEmpty {
            Text(alarm.isQuick ? "⚡️ " + L("Quick") : L("Once"))
                .font(.caption.weight(.heavy))
                .tracking(1)
                .foregroundStyle(.secondary)
                .padding(.top, 4)
        } else {
            HStack(spacing: 6) {
                ForEach(Weekday.allCases) { day in
                    let on = alarm.repeatDays.contains(day)
                    Text(day.veryShortLabel)
                        .font(.caption2.weight(.heavy))
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(on ? AnyShapeStyle(season.gradient) : AnyShapeStyle(Color.secondary.opacity(0.10))))
                        .foregroundStyle(on ? Color.white : Color.secondary)
                }
            }
        }
    }
}

// MARK: - Wake-up check

/// Shown on the home tab while a wake-up check is pending: a quiet countdown
/// until the question, then a big "I'm up!" button with the seconds left.
struct WakeCheckCard: View {
    @EnvironmentObject private var engine: AlarmEngine

    var body: some View {
        if let check = engine.wakeCheck, engine.ringingAlarm == nil {
            TimelineView(.periodic(from: .now, by: 1)) { tl in
                let now = tl.date
                if now < check.dueAt {
                    HStack(spacing: 10) {
                        Text("👀").font(.title3)
                        Text(L("Wake-up check in %@. Stay up!", clock(check.dueAt.timeIntervalSince(now))))
                            .font(.subheadline.weight(.semibold))
                        Spacer(minLength: 0)
                    }
                    .bubbleCard(cornerRadius: 18, padding: 12)
                } else if now < check.deadline {
                    VStack(spacing: 10) {
                        Text(L("Still up?"))
                            .font(.title2.weight(.heavy))
                        Text(L("Your alarm rings again in %@", clock(check.deadline.timeIntervalSince(now))))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                        Button { engine.confirmAwake() } label: {
                            Text(L("I’m up!"))
                        }
                        .buttonStyle(BubbleButtonStyle())
                    }
                    .frame(maxWidth: .infinity)
                    .bubbleCard(cornerRadius: 24, padding: 16)
                    .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .strokeBorder(Color.orange, lineWidth: 2))
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 8)
        }
    }

    private func clock(_ seconds: TimeInterval) -> String {
        Exercise.clockText(max(0, seconds.rounded(.up)))
    }
}

// MARK: - Quick alarm

/// "Wake me in 20 minutes." A one-off alarm a few minutes out, with the
/// usual challenge. It removes itself once it has rung.
struct QuickAlarmSheet: View {
    @EnvironmentObject private var store: AlarmStore
    @EnvironmentObject private var storeManager: StoreManager
    @Environment(\.dismiss) private var dismiss

    @State private var minutes = 20
    private let choices = [1, 5, 10, 15, 20, 30, 45, 60, 90]
    private let season = Season.current

    /// The alarm's exercise: whatever the user's main alarm uses (if they
    /// may use it), otherwise push-ups — at the gentlest tier, it's a nap.
    private var exercise: Exercise {
        let wanted = store.wakeAlarms.first { !$0.isQuick && !$0.surprise }?.exercise ?? .pushup
        return storeManager.isExerciseLocked(wanted) ? .pushup : wanted
    }

    private var fireDate: Date {
        // Alarms ring on the minute: round up so "in 5 minutes" is never 4.
        let raw = Date().addingTimeInterval(TimeInterval(minutes * 60))
        let cal = Calendar.current
        let floor = cal.date(from: cal.dateComponents([.year, .month, .day, .hour, .minute], from: raw)) ?? raw
        return floor < raw ? floor.addingTimeInterval(60) : floor
    }

    var body: some View {
        VStack(spacing: 18) {
            Text("⚡️ " + L("Quick alarm"))
                .font(.title2.weight(.heavy))
                .padding(.top, 22)
            Text(L("Rings at %@", fireDate.formatted(.dateTime.hour().minute().locale(AppLanguage.current.locale))))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(season.accent)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(choices, id: \.self) { m in
                    Button {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { minutes = m }
                    } label: {
                        ChoicePill(title: m < 60 ? L("%d min", m) : Exercise.durationText(m * 60),
                                   selected: m == minutes, season: season)
                    }
                    .buttonStyle(.plain)
                }
            }
            HStack(spacing: 8) {
                ExerciseBadge(exercise: exercise, size: 30, animated: false)
                Text(exercise.amountText(exercise.defaultAmount(for: .beginner)))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            Button { create() } label: {
                Text(L("Start"))
            }
            .buttonStyle(BubbleButtonStyle(season: season))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .background(SeasonalBackdrop(season: season, subtle: true))
    }

    private func create() {
        let c = Calendar.current.dateComponents([.hour, .minute], from: fireDate)
        var alarm = Alarm(hour: c.hour ?? 0, minute: c.minute ?? 0,
                          difficulty: .beginner, exercise: exercise)
        alarm.isQuick = true
        alarm.label = "⚡️ " + L("Quick alarm")
        store.add(alarm)
        dismiss()
    }
}

#Preview {
    ContentView()
        .environmentObject(AlarmStore())
        .environmentObject(StatsStore())
        .environmentObject(StoreManager.shared)
        .environmentObject(AlarmEngine.shared)
        .environmentObject(L10n.shared)
        .environmentObject(RemoteConfig.shared)
}
