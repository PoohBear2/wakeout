import SwiftUI
import UIKit

/// The root of the app. It decides what is on screen from two facts —
/// has onboarding been finished, and is there an entitlement:
///
///   not onboarded            → onboarding
///   onboarded, not entitled  → the paywall (hard: it IS the screen, with
///                              nothing to close and nothing behind it)
///   entitled                 → the app: five tabs
///                              ⏰ Alarms · 🤸 Exercises · ✨ Coach · 📊 Stats · ⚙️ Settings
///
/// Wakeout has no free tier, so this is the ONLY place the entitlement is
/// checked: inside the tabs everything is simply available. The decision is
/// re-made whenever either fact changes — a purchase opens the app, a
/// lapsed or refunded plan puts the paywall back, and relaunching the app
/// part-way through lands on the same screen again. While StoreKit is still
/// answering at launch the launch screen stays up (no paywall flash for a
/// subscriber, no glimpse of the app for anyone else).
///
/// What is deliberately NOT decided here: alarms. The engine is configured
/// and the ringing alarm's window is driven from this view whatever is
/// showing, so an alarm that is set rings — and can be beaten — over the
/// paywall, over onboarding, over anything.
struct ContentView: View {
    @EnvironmentObject private var store: AlarmStore
    @EnvironmentObject private var stats: StatsStore
    @EnvironmentObject private var storeManager: StoreManager
    @EnvironmentObject private var engine: AlarmEngine
    @EnvironmentObject private var l10n: L10n

    @StateObject private var router = AppRouter()

    /// Persisted: has the user completed onboarding?
    @AppStorage(AppSettings.onboarded) private var onboarded = false

    /// Standing permission status (alarms + camera). Never blocks the app:
    /// anything missing surfaces as an informational banner with the reason
    /// and, only on an explicit tap, a route to the system prompt or
    /// Settings.
    @StateObject private var permissions = PermissionsChecker()

    /// True from the moment the practice cover is requested until its
    /// dismissal has fully COMPLETED. While it's up, an alarm that starts
    /// ringing waits for it to go (practice has the camera; the challenge
    /// needs it) and takes over the instant it is gone.
    @State private var practiceCoverUp = false

    /// Read here so that pinning a season in Settings re-renders every tab
    /// (wallpaper, particles, accent) the moment it changes.
    @AppStorage(Season.overrideKey) private var seasonOverride = ""
    private var season: Season { Season.current }

    /// What the root is showing.
    private enum Gate: Equatable {
        case loading, onboarding, paywall(PaywallContext), app
    }

    private var gate: Gate {
        #if DEBUG
        // `-debugPaywall <context>`: look at the paywall whatever the state.
        if let forced = DebugHooks.forcedPaywall { return .paywall(forced) }
        #endif
        if !onboarded { return .onboarding }
        if !storeManager.entitlementsLoaded { return .loading }
        if storeManager.isPro { return .app }
        return .paywall(storeManager.hasEverBeenPro ? .lapsed : .onboarding)
    }

    var body: some View {
        let _ = seasonOverride
        ZStack {
            switch gate {
            case .loading:
                // Indistinguishable from the system launch screen it follows.
                Color(.systemBackground).ignoresSafeArea()
            case .onboarding:
                OnboardingView(onDone: finishOnboarding)
            case .paywall(let context):
                PaywallView(context: context)
            case .app:
                tabs
            }
        }
        .animation(.easeInOut(duration: 0.3), value: gate)
        .environmentObject(router)
        .onReceive(NotificationCenter.default.publisher(
            for: UIApplication.didBecomeActiveNotification)) { _ in
            // Re-evaluate on every return to the foreground so the banner
            // appears/disappears the moment access changes in Settings.
            Task { await permissions.refresh() }
        }
        // The ringing alarm is NOT a cover here: it lives in its own window
        // above everything (see `AlarmWindowPresenter`), so it comes up no
        // matter what is showing when the alarm fires — the paywall included.
        //
        // Practice exists only inside the app: the binding reads nil behind
        // any other gate, so a lapsed plan closes a session in progress.
        .fullScreenCover(item: Binding(get: { gate == .app ? router.practice : nil },
                                       set: { router.practice = $0 }),
                         onDismiss: {
            practiceCoverUp = false
            syncAlarmWindow()
        }) { exercise in
            FreeWorkoutView(exercise: exercise)
        }
        .onChange(of: router.practice) { _, exercise in
            if exercise != nil {
                // A real alarm always wins: never start practice over a ring.
                if engine.ringingAlarm != nil || gate != .app {
                    router.practice = nil
                } else {
                    practiceCoverUp = true
                }
            }
        }
        .onChange(of: engine.ringingAlarm?.id) { _, id in
            // A real alarm always wins: close practice so the ringing
            // challenge can take over (see `practiceCoverUp`).
            if id != nil, router.practice != nil { router.practice = nil }
            syncAlarmWindow()
        }
        // A new ring while the last one's screen is still up (same alarm or
        // another): the id may not change, the ring does.
        .onChange(of: engine.ringToken) { _, _ in syncAlarmWindow() }
        .onChange(of: gate) { _, gate in entered(gate) }
        .onChange(of: practiceCoverUp) { _, up in AlarmWindowPresenter.shared.heldForPractice = up }
        .task {
            // First, before anything is awaited: a ring that began before
            // this view existed (the stop intent rings behind the lock
            // screen) is waiting for a screen to appear on.
            syncAlarmWindow()
            await engine.configure(store: store, stats: stats)
            syncAlarmWindow()   // a challenge resumed at launch
            await permissions.refresh()
            entered(gate)
            #if DEBUG
            DebugHooks.apply(router: router, store: store, stats: stats, engine: engine)
            #endif
        }
        #if DEBUG
        .modifier(DebugScreenHost())
        #endif
    }

    private var tabs: some View {
        TabView(selection: $router.tab) {
            AlarmsView(permissions: permissions)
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
        // Everything under a full-screen cover (alarm, practice) is hidden:
        // stop its particles so they don't compete with the screen on top.
        .environment(\.seasonalPaused,
                     engine.ringingAlarm != nil || router.practice != nil)
        .transition(.opacity)
    }

    // MARK: - Moving between gates

    private func finishOnboarding() {
        onboarded = true
        Analytics.log(.onboardingDone)
        Task {
            await engine.refreshPermission()
            await permissions.refresh()
        }
    }

    private func entered(_ gate: Gate) {
        if gate == .app {
            adoptOnboardingPlan()
        } else if practiceCoverUp || router.practice != nil {
            router.practice = nil
        }
    }

    /// First time inside the app: the alarm the user designed in onboarding
    /// becomes a real one, so they land on it instead of an empty list. It
    /// was held back until now on purpose (see `OnboardingPlan`).
    private func adoptOnboardingPlan() {
        guard let plan = OnboardingPlan.pending else { return }
        OnboardingPlan.clearPending()
        guard !store.wakeAlarms.contains(where: { !$0.isQuick }) else { return }
        let alarm = plan.alarm
        store.add(alarm)
        Analytics.logOnce(.firstAlarmSet, ["reps": alarm.amount, "exercise": alarm.exercise.rawValue])
    }

    /// Put the ringing alarm's window up or take it down to match the
    /// engine (see `AlarmWindowPresenter.reconcile`, which also runs on its
    /// own whenever the ring or the scene changes). This view's part is to
    /// supply the challenge screen with its environment, and to hold the
    /// window back while practice — which has the camera — is on its way out.
    private func syncAlarmWindow() {
        let presenter = AlarmWindowPresenter.shared
        // Captured as objects, not as this view: the presenter calls the
        // builder long after this value of the view is gone.
        let store = store, stats = stats, storeManager = storeManager
        let engine = engine, router = router, l10n = l10n
        presenter.makeContent = { alarm in
            AnyView(
                RingingView(alarm: alarm)
                    .id(alarm.id)
                    .environmentObject(store)
                    .environmentObject(stats)
                    .environmentObject(storeManager)
                    .environmentObject(engine)
                    .environmentObject(router)
                    .environmentObject(l10n)
                    .environmentObject(RemoteConfig.shared)
                    .environment(\.locale, l10n.language.locale)
            )
        }
        presenter.heldForPractice = practiceCoverUp
        presenter.reconcile()
    }
}

// MARK: - Alarms tab

/// The home tab: today's greeting, the next ring, your streak, your alarms.
struct AlarmsView: View {
    @EnvironmentObject private var store: AlarmStore
    @EnvironmentObject private var stats: StatsStore
    @EnvironmentObject private var engine: AlarmEngine
    @EnvironmentObject private var router: AppRouter

    @ObservedObject var permissions: PermissionsChecker

    @State private var editorTarget: EditorTarget?
    @State private var showingQuickAlarm = false

    /// The season in effect (re-read on every render so a preview pin in
    /// Settings takes effect at once).
    private var season: Season { Season.current }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottomTrailing) {
                VStack(spacing: 0) {
                    // Pinned header: the greeting, the glance tiles and any
                    // banner stay put; only the alarm cards scroll.
                    greetingHeader
                    WakeCheckCard()
                    glanceTiles
                    PermissionsBanner(permissions: permissions)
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
                            if let bedtime = store.bedtimeAlarm {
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
                        .softScrollEdges(start: 20, end: Layout.isPad ? 40 : 60, tail: Layout.isPad ? 0 : 32, reaching: .bottom)
                    }
                }
                .readableColumn()

                addButton
                    .padding(.trailing, 20)
                    .padding(.bottom, 16)
            }
            .background(SeasonalBackdrop(season: season))
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .sheet(item: $editorTarget) { target in
                SetAlarmView(existing: target.alarm, presetExercise: target.preset)
                    .pageSheet()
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

    private func greeting(_ date: Date, _ size: Font) -> some View {
        Text(Greeting.text(for: date)).font(size.weight(.heavy)).tracking(-0.5)
    }

    /// The page title is a wish for today — "Good morning!", "Happy
    /// Friday! 🎉", "Merry Christmas! 🎄" — with a small live "Rings in
    /// 7h 12m" line under it. Re-evaluated every 30 s.
    private var greetingHeader: some View {
        TimelineView(.periodic(from: .now, by: 30)) { tl in
            VStack(alignment: .leading, spacing: 3) {
                // One line if any size of it fits: a greeting that is a hair
                // too wide used to drop just its emoji onto a second line.
                ViewThatFits(in: .horizontal) {
                    greeting(tl.date, .largeTitle).lineLimit(1)
                    greeting(tl.date, .title).lineLimit(1)
                    greeting(tl.date, .title2).lineLimit(1)
                    greeting(tl.date, .largeTitle).lineLimit(2).minimumScaleFactor(0.7)
                }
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
            // A one-off waiting for its wake-up check has rung: no "in 23h 59m".
            .filter { !($0.repeatDays.isEmpty && engine.wakeCheck?.alarmID == $0.id) }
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
            Button { editorTarget = .new(preset: nil) } label: {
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
            editorTarget = .new(preset: nil)
        }
        .accessibilityLabel(L("Add alarm"))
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
            Button { editorTarget = .new(preset: nil) } label: {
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
                Text("\(alarm.challengeText) · \(alarm.difficulty.title)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                // On the left: the + button floats over the right corner.
                Text("\(AlarmSound.resolve(alarm.sound).category.emoji)")
                    .font(.caption)
                if alarm.wakeCheckMinutes > 0 { Text("👀").font(.caption) }
                Spacer(minLength: 40)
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
    @Environment(\.dismiss) private var dismiss

    @State private var minutes = 20
    private let choices = [1, 5, 10, 15, 20, 30, 45, 60, 90]
    private let season = Season.current

    /// The alarm's exercise: whatever the user's main alarm uses, otherwise
    /// push-ups — at the gentlest tier, it's a nap.
    private var exercise: Exercise {
        store.wakeAlarms.first { !$0.isQuick && !$0.surprise }?.exercise ?? .pushup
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
