import SwiftUI
import AVFoundation
import UserNotifications

/// First-launch onboarding: the user builds their real first alarm, one
/// decision per screen, and is shown — with their own numbers — what it
/// changes.
///
///   INTRO      two swipeable pages: Wakey says hello → real footage of an
///              alarm being beaten.
///   ABOUT YOU  1/7  the goal            (drives what is recommended next)
///              2/7  the snooze habit
///   THE ALARM  3/7  the time
///              4/7  the days            (then: alarms + notifications)
///     · beat   for someone who snoozes: what it costs them a year (their
///              snoozes × 9 min × their mornings)
///              5/7  the sound, with a preview 
///              6/7  the wake-up workout (the goal's pick is marked and
///                                        pre-selected; tap one for its demo)
///              7/7  how many
///     · beat   for someone who never snoozes: a normal alarm against this
///              one, at their wake time
///   TOMORROW   what the morning looks like: their time, sound (playable)
///              and workout, with "Try it now" on the real camera
///              challenge (then: camera)
///   YOUR PLAN  the alarm, read back, and the hours it takes back.
///
/// That is exactly 12 screens for everyone, because each person sees one of
/// the two beats and never both. Twelve is deliberate: it is the length
/// Adapty's State of Onboarding 2026 reports for Health & Fitness apps, and
/// is past the 11-screen mark where it reports better trial-to-paid. Adding
/// a screen means taking one away.
///
/// What follows is not part of this view: the root (`ContentView`) shows
/// the paywall next, quoting the same alarm, and that alarm becomes a real
/// one when the user gets into the app (`OnboardingPlan`) — so nothing is
/// asked twice.
///
/// Every page either lets them try the thing (hear the sounds, play a
/// challenge on the real camera) or shows what it changes: the first hour of
/// their day, a year of mornings, the hours snoozing costs, the reps adding
/// up (see `OnboardingCharts`).
///
/// Honesty rules for everything persuasive in here: only arithmetic on the
/// user's own answers and plain statements of what the app does. No
/// statistics, studies, ratings, user counts or testimonials.
struct OnboardingView: View {
    /// Called when onboarding finishes (alarm made, permissions handled).
    var onDone: () -> Void

    enum Stage: Int, CaseIterable {
        case intro, goal, snooze, time, days, lost, sound, exercise, amount, contrast, preview, plan

        /// 1…7 for the questions (a beat keeps the number of the question
        /// before it, so the bar only moves on an answer).
        var step: Int? {
            switch self {
            case .goal: return 1
            case .snooze: return 2
            case .time: return 3
            case .days, .lost: return 4
            case .sound: return 5
            case .exercise: return 6
            case .amount, .contrast, .preview: return 7
            case .intro, .plan: return nil
            }
        }

        /// The `step` parameter of the `onboarding_step` analytics event.
        var analyticsName: String {
            switch self {
            case .intro: return "intro"
            case .goal: return "goal"
            case .snooze: return "snooze"
            case .time: return "time"
            case .days: return "days"
            case .lost: return "beat_lost_time"
            case .sound: return "sound"
            case .exercise: return "exercise"
            case .amount: return "amount"
            case .contrast: return "beat_contrast"
            case .preview: return "preview"
            case .plan: return "plan"
            }
        }
    }

    /// The explainer shown just before a system permission prompt.
    enum Coach: Identifiable {
        case ring, camera
        var id: Int { self == .ring ? 0 : 1 }
    }

    @State private var stage: Stage = .intro
    @State private var introPage = 0
    /// Which way the last step change went (drives the slide direction).
    @State private var forward = true

    /// The first answer. Everything after it starts from what suits it.
    @State private var goal: OnboardingQuiz.Goal?
    @State private var snoozes: OnboardingQuiz.Snoozes?

    // The alarm being built.
    @State private var repeatDays = Set(Weekday.allCases)
    @State private var wake: Date = Calendar.current.date(from: DateComponents(hour: 7, minute: 0)) ?? Date()
    @State private var soundID = AlarmSound.default.id
    @State private var exercise: Exercise = .pushup
    @State private var difficulty: Difficulty = .standard
    @State private var amount = Exercise.pushup.defaultAmount(for: .standard)

    @State private var coach: Coach?
    /// Debounces Continue while a system prompt is up.
    @State private var requesting = false
    @State private var askedRing = false
    @State private var movePreview: Exercise?
    @State private var finished = false
    /// The real camera challenge, tried from the preview.
    @State private var tryingIt = false
    /// "Try it now" on a workout's sheet: starts once the sheet is gone.
    @State private var tryAfterSheet = false
    /// Where the camera explainer leads: into the try-it, or on to the plan.
    @State private var cameraForTryIt = false

    private let introPages = 2

    private var plan: OnboardingPlan {
        let time = Calendar.current.dateComponents([.hour, .minute], from: wake)
        return OnboardingPlan(hour: time.hour ?? 7, minute: time.minute ?? 0,
                              repeatDays: repeatDays, exercise: exercise, difficulty: difficulty, amount: amount,
                              soundID: soundID)
    }

    var body: some View {
        ZStack {
            if stage == .plan {
                OnboardingPlanScene(goal: goal ?? .stopSnoozing, plan: plan, onContinue: finish)
                    .transition(.opacity)
            } else {
                // Onboarding wears the season too (snow in December, bats in
                // October) — first impressions.
                SeasonalBackdrop(subtle: true)
                flow.fillsPad()
            }
            if let coach {
                PermissionCoachCard(coach: coach, busy: requesting) { answer(coach) }
                    .transition(.opacity)
                    .zIndex(2)
            }
        }
        .animation(.easeInOut(duration: 0.3), value: coach?.id)
        .animation(.easeInOut(duration: 0.45), value: stage == .plan)
        .sheet(item: $movePreview, onDismiss: {
            if tryAfterSheet { tryAfterSheet = false; tryIt() }
        }) { move in
            MoveSheet(exercise: move) {
                tryAfterSheet = true
                movePreview = nil
            } onNext: {
                movePreview = nil
                go(to: .amount)
            }
            .presentationDetents([.height(580)])
            .presentationBackground { Color(.systemBackground) }
            .presentationCornerRadius(34)
        }
        .fullScreenCover(isPresented: $tryingIt) {
            // The real thing, shortened: a few reps and it lets you go.
            ChallengeRouter(setup: ChallengeSetup(
                exercise: exercise,
                targetAmount: exercise.kind == .hold ? min(amount, 10) : min(amount, 3),
                difficulty: difficulty,
                showsClose: true,
                onFinished: { tryingIt = false }))
        }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: DebugHooks.showOnboarding)) { _ in applyDebugStart() }
        #endif
        .onAppear {
            applyDebugStart()
            Analytics.log(.onboardingStep, ["step": stage.analyticsName])
        }
        .onChange(of: stage) { _, stage in
            Analytics.log(.onboardingStep, ["step": stage.analyticsName])
        }
    }

    // MARK: - Layout

    private var flow: some View {
        VStack(spacing: 0) {
            if let step = stage.step {
                StepHeader(step: step, of: 7) { back() }
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .transition(.opacity)
            }

            ZStack {
                stageView
                    .id(stage)
                    .transition(.asymmetric(
                        insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
                        removal: .move(edge: forward ? .leading : .trailing).combined(with: .opacity)))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()

            Button(action: next) {
                Text(buttonTitle)
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(!canContinue)
            .opacity(canContinue ? 1 : 0.5)
            .frame(maxWidth: 460)
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
        }
    }

    @ViewBuilder private var stageView: some View {
        switch stage {
        case .intro:
            TabView(selection: $introPage) {
                IntroHelloPage(active: introPage == 0).tag(0)
                // The live demo — loops only while this page is on screen.
                OnboardingDemoPage(active: introPage == 1 && stage == .intro).tag(1)
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .indexViewStyle(.page(backgroundDisplayMode: .always))
        case .goal:
            ChoiceStep(title: L("What's your goal?"), options: OnboardingQuiz.Goal.allCases,
                       emoji: \.emoji, label: \.title, detail: \.promise, selected: goal, onPick: pick)
        case .snooze:
            ChoiceStep(title: L("How often do you snooze?"), options: OnboardingQuiz.Snoozes.allCases,
                       emoji: \.emoji, label: \.title, detail: \.cost, selected: snoozes, onPick: pick)
        case .time:
            TimeStep(wake: $wake, snoozes: snoozes ?? .once)
        case .days:
            DaysStep(days: $repeatDays)
        case .lost:
            LostTimeBeat(snoozes: snoozes ?? .once, mornings: repeatDays.count)
        case .contrast:
            ContrastBeat(goal: goal ?? .stopSnoozing, plan: plan, snoozes: snoozes ?? .once,
                         active: stage == .contrast)
        case .preview:
            TomorrowStep(plan: plan, onTryIt: tryIt)
        case .sound:
            SoundStep(soundID: $soundID)
        case .exercise:
            ExerciseStep(exercise: $exercise, recommended: goal?.recommendedExercise) { picked in
                select(picked)
                movePreview = picked
            }
        case .amount:
            AmountStep(exercise: exercise, mornings: repeatDays.count * 52, difficulty: $difficulty, amount: $amount)
        case .plan:
            EmptyView()
        }
    }

    private var canContinue: Bool {
        switch stage {
        case .goal:   return goal != nil
        case .snooze: return snoozes != nil
        case .days:   return !repeatDays.isEmpty
        default:      return true
        }
    }

    private var buttonTitle: String {
        stage == .intro && introPage == 0 ? L("Get started") : L("Next")
    }

    /// The real camera challenge, right now (asking for the camera first).
    private func tryIt() {
        if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
            cameraForTryIt = true
            coach = .camera
        } else {
            tryingIt = true
        }
    }

    // MARK: - Moving through it

    private func go(to target: Stage) {
        forward = target.rawValue > stage.rawValue
        withAnimation(.spring(response: 0.5, dampingFraction: 0.9)) { stage = target }
    }

    private func next() {
        switch stage {
        case .intro:
            if introPage < introPages - 1 {
                withAnimation { introPage += 1 }
            } else {
                go(to: .goal)
            }
        case .goal:
            if goal != nil { go(to: .snooze) }
        case .snooze:
            if snoozes != nil { go(to: .time) }
        case .time:
            OnboardingQuiz.saveWake(wake)
            go(to: .days)
        case .days:
            // The alarm now has a time and its days: this is the moment it
            // needs permission to ring. Asked once; coming back to this
            // step doesn't ask again.
            if askedRing { afterDays() } else { coach = .ring }
        case .lost:
            go(to: .sound)
        case .sound:
            RingtonePlayer.shared.stopPreview()
            go(to: .exercise)
        case .exercise:
            go(to: .amount)
        case .amount:
            go(to: showsLostTime ? .preview : .contrast)
        case .contrast:
            go(to: .preview)
        case .preview:
            // Tomorrow's alarm is turned off with the camera: ask now if
            // "Try it now" hasn't already.
            RingtonePlayer.shared.stopPreview()
            if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
                cameraForTryIt = false
                coach = .camera
            } else {
                go(to: .plan)
            }
        case .plan:
            break
        }
    }

    /// Everyone sees one beat. Someone who snoozes sees what it costs them;
    /// someone who doesn't has no number to be shown, so they get a normal
    /// alarm against this one instead.
    private var showsLostTime: Bool { (snoozes ?? .never) != .never }

    private func afterDays() {
        go(to: showsLostTime ? .lost : .sound)
    }

    private func back() {
        switch stage {
        case .goal:     go(to: .intro)
        case .snooze:   go(to: .goal)
        case .time:     go(to: .snooze)
        case .days:     go(to: .time)
        case .lost:     go(to: .days)
        case .sound:    go(to: showsLostTime ? .lost : .days)
        case .exercise: go(to: .sound)
        case .amount:   go(to: .exercise)
        case .contrast: go(to: .amount)
        case .preview:
            RingtonePlayer.shared.stopPreview()
            go(to: showsLostTime ? .amount : .contrast)
        case .intro, .plan: break
        }
    }

    /// The goal is answered: remember it, start the alarm from what suits
    /// it (a different goal re-suggests; the same one keeps any changes the
    /// user has made since), and move on.
    private func pick(_ picked: OnboardingQuiz.Goal) {
        if picked != goal {
            goal = picked
            OnboardingQuiz.saveGoal(picked)
            exercise = picked.recommendedExercise
            difficulty = picked.recommendedDifficulty
            amount = exercise.defaultAmount(for: difficulty)
        }
        // A beat to see the choice land before the page turns.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            if stage == .goal { go(to: .snooze) }
        }
    }

    private func pick(_ picked: OnboardingQuiz.Snoozes) {
        snoozes = picked
        OnboardingQuiz.saveSnoozes(picked)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            if stage == .snooze { go(to: .time) }
        }
    }

    private func select(_ picked: Exercise) {
        guard picked != exercise else { return }
        exercise = picked
        amount = picked.defaultAmount(for: difficulty)
    }

    /// Continue on a coach card: raise the system prompt(s), then move on —
    /// whatever the user answered. A denial is respected, never routed to
    /// Settings; features re-explain themselves in context.
    private func answer(_ which: Coach) {
        guard !requesting else { return }
        requesting = true
        Task {
            switch which {
            case .ring:
                await AlarmEngine.shared.refreshPermission()
                _ = await PermissionsChecker.requestNotificationsIfUndetermined()
                askedRing = true
            case .camera:
                _ = await AVCaptureDevice.requestAccess(for: .video)
            }
            requesting = false
            coach = nil
            switch which {
            case .ring:
                afterDays()
            case .camera:
                if cameraForTryIt {
                    cameraForTryIt = false
                    tryingIt = true   // without access the challenge says so itself
                } else {
                    go(to: .plan)
                }
            }
        }
    }

    // MARK: - Finishing

    /// "Continue" on the plan: keep the plan (the paywall quotes it, and the
    /// app turns it into the first alarm) and hand over to the root.
    private func finish() {
        guard !finished else { return }
        finished = true
        let plan = plan
        plan.save()
        Analytics.log(.quizAnswered, ["goal": goal?.rawValue ?? "none",
                                      "snoozes": snoozes?.rawValue ?? -1,
                                      "days": plan.repeatDays.count,
                                      "wake_hour": plan.hour,
                                      "exercise": plan.exercise.rawValue,
                                      "amount": plan.amount])
        onDone()
    }

    /// `-debugOnboardingPage N` opens onboarding somewhere specific
    /// (screenshots): 0–1 intro pages, 2 goal, 3 time, 4 sound, 5 workout,
    /// 6 amount, 7 the plan, 8 the ring explainer, 9 the camera explainer,
    /// 10 the volume sheet, 11 a workout's demo sheet, 12 snooze habit,
    /// 13 days, 14 the lost-time beat, 15 the contrast beat, 16 tomorrow.
    private func applyDebugStart() {
        #if DEBUG
        // -debugOnboardingTry <exercise>: straight to onboarding's "try it"
        // (the same camera challenge the alarm shows) for that exercise.
        if let raw = UserDefaults.standard.string(forKey: "debugOnboardingTry"),
           let move = Exercise(rawValue: raw) {
            exercise = move
            stage = .exercise
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { tryingIt = true }
            return
        }
        let n = UserDefaults.standard.integer(forKey: "debugOnboardingPage")
        coach = nil; movePreview = nil
        switch n {
        case 0: stage = .intro; introPage = 0
        case 1: stage = .intro; introPage = 1
        case 2: stage = .goal
        case 3: stage = .time
        case 4: stage = .sound
        case 5: stage = .exercise
        case 6: stage = .amount
        case 7: goal = .getFit; snoozes = .few; OnboardingQuiz.saveSnoozes(.few); stage = .plan
        case 12: stage = .snooze
        case 13: stage = .days
        case 14: snoozes = .few; stage = .lost
        case 15: goal = .stopSnoozing; snoozes = .never; stage = .contrast
        case 16: stage = .preview
        case 8: stage = .days; coach = .ring
        case 9: stage = .preview; coach = .camera
        case 10: stage = .sound
        case 11: stage = .exercise; exercise = .squat; movePreview = .squat
        default: break
        }
        #endif
    }
}

// MARK: - Step header

/// Back chevron, a progress bar that fills as the steps go by, and "2/4".
private struct StepHeader: View {
    let step: Int
    let of: Int
    var onBack: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Button(action: onBack) {
                Image(systemName: "chevron.left")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.primary)
                    .frame(width: 40, height: 40)
                    .background(.ultraThinMaterial, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("Back"))

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.secondary.opacity(0.18))
                    Capsule().fill(Theme.gradient)
                        .frame(width: geo.size.width * CGFloat(step) / CGFloat(of))
                }
            }
            .frame(height: 6)
            .animation(.spring(response: 0.55, dampingFraction: 0.85), value: step)

            Text("\(step)/\(of)")
                .font(.subheadline.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .contentTransition(.numericText())
                .frame(width: 34, alignment: .trailing)
        }
        .frame(height: 44)
    }
}

/// The big centred title every step opens with.
private struct StepTitle: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.title.weight(.heavy))
            .tracking(-0.5)
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .minimumScaleFactor(0.7)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 28)
            .padding(.top, 22)
    }
}

// MARK: - Intro pages

/// Page one: Wakey waving over three laurel badges. Alarmy brags about its
/// rank; these say what mornings are like with this alarm.
private struct IntroHelloPage: View {
    let active: Bool

    var body: some View {
        // On a small phone Wakey gives way, not the words.
        ViewThatFits(in: .vertical) {
            page(wakey: 172)
            page(wakey: 136)
            page(wakey: 104)
        }
    }

    private func page(wakey: CGFloat) -> some View {
        VStack(spacing: 6) {
            Spacer(minLength: 0)
            Mascot(mood: active ? .wave : .idle, size: wakey)
            Text(L("The alarm you can't sleep through"))
                .font(.largeTitle.weight(.heavy))
                .tracking(-0.6)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 22)
                .padding(.bottom, 14)
            VStack(spacing: 16) {
                LaurelBadge(title: L("Up on time"), caption: L("On the first alarm, every morning"))
                LaurelBadge(title: L("Stronger"), caption: L("A workout done before breakfast"))
                LaurelBadge(title: L("More time"), caption: L("No more minutes lost to snooze"))
            }
            Spacer(minLength: 0)
            Spacer(minLength: 0)
        }
        .padding()
    }
}

private struct LaurelBadge: View {
    let title: String
    let caption: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "laurel.leading")
            VStack(spacing: 1) {
                Text(title)
                    .font(.title2.weight(.heavy))
                    .tracking(-0.3)
                    .foregroundStyle(.primary)
                Text(caption)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.secondary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .fixedSize(horizontal: false, vertical: true)
            .frame(minWidth: 196)
            Image(systemName: "laurel.trailing")
        }
        .font(.system(size: 46, weight: .regular))
        .foregroundStyle(Theme.gradient)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - 1/7 Goal · 2/7 Snooze habit

/// One question, a short list of answers. Tapping one picks it and turns
/// the page.
private struct ChoiceStep<Option: Hashable>: View {
    let title: String
    let options: [Option]
    let emoji: (Option) -> String
    let label: (Option) -> String
    /// What Wakeout does about it, or what it costs today.
    let detail: (Option) -> String
    let selected: Option?
    var onPick: (Option) -> Void

    var body: some View {
        VStack(spacing: 0) {
            StepTitle(text: title)
            Spacer(minLength: 0)
            VStack(spacing: 10) {
                ForEach(options, id: \.self) { option in
                    let on = option == selected
                    Button { onPick(option) } label: {
                        HStack(spacing: 12) {
                            EmojiIcon(emoji: emoji(option), tint: Theme.pink)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(label(option))
                                    .font(.body.weight(.bold))
                                Text(detail(option))
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(.secondary)
                            }
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .foregroundStyle(on ? AnyShapeStyle(Theme.gradient)
                                                    : AnyShapeStyle(Color.secondary.opacity(0.5)))
                        }
                        .foregroundStyle(.primary)
                        .bubbleCard(cornerRadius: 22, padding: 14)
                        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .strokeBorder(on ? AnyShapeStyle(Theme.gradient) : AnyShapeStyle(Color.clear),
                                          lineWidth: 2))
                        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .frame(maxWidth: 420)
            .padding(.horizontal, 24)
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: selected)
            Spacer(minLength: 0)
            Spacer(minLength: 0)
        }
    }
}

// MARK: - 4/7 Days

/// The alarm editor's own day bubbles, with its two shortcuts.
private struct DaysStep: View {
    @Binding var days: Set<Weekday>

    private let weekdays: Set<Weekday> = [.monday, .tuesday, .wednesday, .thursday, .friday]

    var body: some View {
        VStack(spacing: 0) {
            StepTitle(text: L("Which days?"))
            Spacer(minLength: 0)
            VStack(spacing: 16) {
                WeekdayBubbles(selection: $days)
                HStack(spacing: 8) {
                    shortcut(L("Every day"), Set(Weekday.allCases))
                    shortcut(L("Weekdays"), weekdays)
                }
            }
            .frame(maxWidth: 420)
            .bubbleCard(cornerRadius: 30, padding: 18)
            .padding(.horizontal, 24)
            YearOfMornings(days: days)
                .padding(.horizontal, 24)
                .padding(.top, 14)
            Spacer(minLength: 0)
            Spacer(minLength: 0)
        }
    }

    private func shortcut(_ title: String, _ set: Set<Weekday>) -> some View {
        Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { days = set }
        } label: {
            ChoicePill(title: title, selected: days == set)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Beat: what snoozing costs

/// The user's own sum, big: snoozes a morning × 9 minutes × their alarm
/// mornings, over a year. Nothing here but their answers multiplied.
private struct LostTimeBeat: View {
    let snoozes: OnboardingQuiz.Snoozes
    let mornings: Int

    @State private var shown = false
    @State private var drawn = 0.0

    private var hours: Int { OnboardingQuiz.snoozeHoursPerYear(snoozes, mornings: mornings) }

    var body: some View {
        VStack(spacing: 8) {
            Spacer(minLength: 0)
            Text(L("%d hours", shown ? hours : 0))
                .font(.system(size: 64, weight: .heavy, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Theme.gradient)
                .contentTransition(.numericText(value: Double(shown ? hours : 0)))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            Text(L("lost to snooze every year"))
                .font(.title2.weight(.heavy))
                .tracking(-0.4)
                .multilineTextAlignment(.center)
            Text(L("%d × 9 min of snooze, %d mornings a week", snoozes.rawValue, mornings))
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            SnoozeGraph(hours: hours, drawn: drawn)
                .frame(minHeight: 170, maxHeight: 250)
                .frame(maxWidth: 420)
                .bubbleCard(cornerRadius: 26, padding: 16)
                .padding(.top, 14)
            Text(L("Wakeout has no snooze. You get that time back."))
                .font(.body.weight(.bold))
                .multilineTextAlignment(.center)
                .padding(.top, 12)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 24)
        .accessibilityElement(children: .combine)
        .onAppear {
            withAnimation(.easeOut(duration: 0.9).delay(0.2)) { shown = true }
            withAnimation(.easeInOut(duration: 1.5).delay(0.35)) { drawn = 1 }
        }
    }
}

// MARK: - Beat: a normal alarm against this one

/// The user's own morning, twice: a normal alarm at their time, snoozed the
/// way they said they snooze, next to the one alarm they just built.
private struct ContrastBeat: View {
    let goal: OnboardingQuiz.Goal
    let plan: OnboardingPlan
    let snoozes: OnboardingQuiz.Snoozes
    let active: Bool

    /// Their alarm, then one ring per snooze (9 minutes apart; three shown
    /// at most, at least one — the picture is "snooze, back to sleep").
    private var normalRings: [String] {
        let extra = min(max(snoozes.rawValue, 1), 3)
        return (0...extra).map { n in
            let total = plan.hour * 60 + plan.minute + n * OnboardingQuiz.snoozeMinutes
            return Alarm(hour: (total / 60) % 24, minute: total % 60).displayTime
        }
    }

    var body: some View {
        VStack(spacing: 22) {
            Spacer(minLength: 0)
            VStack(spacing: 6) {
                Text(goal.title)
                    .font(.footnote.weight(.heavy))
                    .textCase(.uppercase)
                    .tracking(1.2)
                    .foregroundStyle(Theme.gradient)
                Text(L("No more snoozing"))
                    .font(.largeTitle.weight(.heavy))
                    .tracking(-0.6)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 20)

            HStack(alignment: .top, spacing: 12) {
                VStack(spacing: 0) {
                    Text(L("A normal alarm"))
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .padding(.bottom, 10)
                    ForEach(Array(normalRings.enumerated()), id: \.offset) { index, time in
                        HStack {
                            Text(time)
                                .font(.title3.weight(.medium))
                                .monospacedDigit()
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                            Spacer(minLength: 4)
                            FakeSwitch(fill: AnyShapeStyle(Color.green))
                        }
                        .padding(.vertical, 9)
                        .opacity(index == normalRings.count - 1 && index > 0 ? 0.35 : 1)
                    }
                    Spacer(minLength: 8)
                    caption(L("Snooze. Back to sleep."))
                }
                .padding(14)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .bubbleCard(cornerRadius: 26, padding: 0)
                .opacity(0.85)

                VStack(spacing: 0) {
                    Text("Wakeout")
                        .font(.footnote.weight(.heavy))
                        .foregroundStyle(Theme.gradient)
                        .padding(.bottom, 10)
                    HStack {
                        Text(plan.timeText)
                            .font(.title3.weight(.bold))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                        Spacer(minLength: 4)
                        FakeSwitch(fill: AnyShapeStyle(Theme.gradient))
                    }
                    .padding(.vertical, 9)
                    Mascot(mood: active ? .jacks : .idle, size: 96)
                        .padding(.top, 4)
                    Spacer(minLength: 8)
                    caption(L("Out of bed and moving before it stops."))
                }
                .padding(14)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .bubbleCard(cornerRadius: 26, padding: 0)
                .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .strokeBorder(Theme.gradient, lineWidth: 2))
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 420)
            .padding(.horizontal, 8)

            Text(L("One alarm. One workout. You're up."))
                .font(.body.weight(.semibold))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
            Spacer(minLength: 0)
            Spacer(minLength: 0)
        }
        .padding()
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.bold))
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
    }
}

/// A picture of a switch in the ON position (not a control).
private struct FakeSwitch: View {
    let fill: AnyShapeStyle

    var body: some View {
        Capsule()
            .fill(fill)
            .frame(width: 44, height: 27)
            .overlay(alignment: .trailing) {
                Circle().fill(.white).padding(2.5)
                    .shadow(color: .black.opacity(0.15), radius: 1.5, y: 1)
            }
            .accessibilityHidden(true)
    }
}

// MARK: - Tomorrow morning

/// What the alarm they just built looks and sounds like when it goes off:
/// the time, their sound (playable), their workout looping, and a way to
/// try the real camera challenge right now.
private struct TomorrowStep: View {
    let plan: OnboardingPlan
    var onTryIt: () -> Void

    @State private var playing = false

    var body: some View {
        VStack(spacing: 0) {
            StepTitle(text: L("Tomorrow at %@", plan.timeText))
            Spacer(minLength: 0)
            VStack(spacing: 12) {
                ExerciseBadge(exercise: plan.exercise, size: 132)
                Text(plan.challengeText)
                    .font(.title.weight(.heavy))
                    .tracking(-0.5)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(L("To turn it off"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)

                Button {
                    if playing {
                        RingtonePlayer.shared.stopPreview()
                        playing = false
                    } else {
                        playing = RingtonePlayer.shared.preview(fileName: AlarmSound.resolve(plan.soundID).fileName)
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: playing ? "stop.circle.fill" : "play.circle.fill")
                            .font(.title2)
                            .foregroundStyle(Theme.gradient)
                        Text(plan.soundName)
                            .font(.body.weight(.bold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        Spacer(minLength: 4)
                        if playing { PlayingBars() }
                    }
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 14).padding(.vertical, 12)
                    .background(Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(playing ? L("Stop") : L("Preview"))

                Button {
                    RingtonePlayer.shared.stopPreview()
                    playing = false
                    onTryIt()
                } label: {
                    TryItLabel()
                }
                .buttonStyle(.plain)
            }
            .frame(maxWidth: 420)
            .bubbleCard(cornerRadius: 30, padding: 20)
            .padding(.horizontal, 24)
            Spacer(minLength: 0)
            Spacer(minLength: 0)
        }
        .onAppear { RingtonePlayer.shared.beginPreviewSession() }
        .onDisappear {
            RingtonePlayer.shared.stopPreview()
            RingtonePlayer.shared.endPreviewSession()
        }
        .task {
            // Back to "play" once the preview finishes on its own.
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(400))
                if playing, !RingtonePlayer.shared.isPreviewing { playing = false }
            }
        }
    }
}

// MARK: - 3/7 Time

private struct TimeStep: View {
    @Binding var wake: Date
    let snoozes: OnboardingQuiz.Snoozes

    var body: some View {
        VStack(spacing: 0) {
            StepTitle(text: L("Set your alarm time"))
            Spacer(minLength: 0)
            DatePicker("", selection: $wake, displayedComponents: .hourAndMinute)
                .datePickerStyle(.wheel)
                .labelsHidden()
                .frame(maxWidth: 444, maxHeight: 190)
                .bubbleCard(cornerRadius: 30, padding: 4)
                .padding(.horizontal, 24)
            FirstHourChart(wake: wake, snoozes: snoozes)
                .padding(.horizontal, 24)
                .padding(.top, 14)
            Spacer(minLength: 0)
            Spacer(minLength: 0)
        }
    }
}

// MARK: - 5/7 Sound

/// The sound library, trimmed to what a first choice needs: the shelves as
/// chips, the shelf's sounds as a list. Tapping a row plays it and picks it.
private struct SoundStep: View {
    @Binding var soundID: String

    private let season = Season.current
    @State private var category: SoundCategory = .default
    @State private var previewingID: String?

    /// What the calendar says today. The look (`season`) starts on Classic
    /// for a new install, and Classic has no holiday sounds.
    private let today = Season.forDate(Date())
    private let holidays = Season.holidayShelves()

    private var shelves: [SoundCategory] {
        // The shelf the default sound lives on leads, so the first thing
        // on screen is the selected chip over the selected sound. Today's
        // holiday shelves come straight after it (Christmas in December).
        let rest = SoundCategory.yearRound.filter { $0 != .current && $0 != .default }
        return [.default] + holidays + rest
    }

    private var rows: [AlarmSound] {
        AlarmSound.sounds(in: category, season: today, selectedID: soundID)
    }

    var body: some View {
        VStack(spacing: 0) {
            StepTitle(text: L("Choose your alarm sound"))
            Text(L("Tap one to hear it"))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.top, 4)
                .padding(.bottom, 12)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(shelves) { shelf in
                        Button {
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) { category = shelf }
                        } label: {
                            EmojiChip(emoji: shelf.emoji, title: shelf.title,
                                      selected: shelf == category, season: season)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 6)
            }
            .softScrollEdges(.horizontal, start: 32)

            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, sound in
                        if index > 0 { Divider().padding(.leading, 50) }
                        row(sound)
                    }
                }
                .bubbleCard(cornerRadius: 26, padding: 6)
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 36)
                .readableColumn(Layout.narrowColumn)
            }
            .softScrollEdges()
        }
        .onAppear { RingtonePlayer.shared.beginPreviewSession() }
        .onDisappear {
            RingtonePlayer.shared.stopPreview()
            RingtonePlayer.shared.endPreviewSession()
        }
        .task {
            // Clear the bouncing bars once a preview finishes on its own.
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(400))
                if previewingID != nil, !RingtonePlayer.shared.isPreviewing { previewingID = nil }
            }
        }
    }

    private func row(_ sound: AlarmSound) -> some View {
        let on = sound.id == soundID
        return Button {
            if previewingID == sound.id {
                RingtonePlayer.shared.stopPreview()
                previewingID = nil
            } else {
                RingtonePlayer.shared.preview(fileName: sound.fileName)
                previewingID = sound.id
            }
            withAnimation(.easeOut(duration: 0.15)) { soundID = sound.id }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: on ? "largecircle.fill.circle" : "circle")
                    .font(.title3)
                    .foregroundStyle(on ? AnyShapeStyle(Theme.gradient) : AnyShapeStyle(Color.secondary.opacity(0.6)))
                Text(sound.displayName)
                    .font(.body.weight(on ? .bold : .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 8)
                if previewingID == sound.id { PlayingBars() }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 6/7 Workout

/// Wakeout's "missions": every exercise, looping, two to a row. The one
/// that suits the user's goal is marked and already selected. Tapping one
/// picks it and opens its demo sheet.
private struct ExerciseStep: View {
    @Binding var exercise: Exercise
    /// The goal's pick ("For you").
    let recommended: Exercise?
    var onPick: (Exercise) -> Void

    /// Three across, so that every one of them is in sight on most phones.
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 3)

    var body: some View {
        VStack(spacing: 0) {
            StepTitle(text: L("Choose your workout"))
                .padding(.bottom, 6)
            ScrollView {
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(Exercise.allCases) { move in
                        let on = move == exercise
                        Button { onPick(move) } label: {
                            VStack(spacing: 8) {
                                ExerciseBadge(exercise: move, size: 58)
                                Text(move.title)
                                    .font(.footnote.weight(.bold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.6)
                            }
                            .frame(maxWidth: .infinity)
                            .bubbleCard(cornerRadius: 22, padding: 10)
                            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .strokeBorder(on ? AnyShapeStyle(Theme.gradient) : AnyShapeStyle(Color.clear),
                                              lineWidth: 2.5))
                            // Sits on the card's edge, clear of the picture.
                            .overlay(alignment: .top) {
                                if move == recommended {
                                    Text(L("For you"))
                                        .font(.caption2.weight(.heavy))
                                        .lineLimit(1)
                                        .padding(.horizontal, 8).padding(.vertical, 3)
                                        .background(Theme.gradient, in: Capsule())
                                        .foregroundStyle(.white)
                                        .fixedSize()
                                        .offset(y: -9)
                                }
                            }
                            .scaleEffect(on ? 1.02 : 1)
                            .animation(.spring(response: 0.3, dampingFraction: 0.65), value: on)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 14)
                .padding(.bottom, 40)
                .readableColumn(Layout.narrowColumn)
            }
            .softScrollEdges()
        }
    }
}

/// One workout's demo — Alarmy's mission sheet: a name pill, the pitch in
/// one line, the move itself, a go at it on the real camera, Next.
private struct MoveSheet: View {
    let exercise: Exercise
    var onTry: () -> Void
    var onNext: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Text(exercise.title)
                .font(.footnote.weight(.heavy))
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(exercise.tint.opacity(0.18), in: Capsule())
                .padding(.top, 26)
            Text(exercise.tagline)
                .font(.title2.weight(.heavy))
                .tracking(-0.4)
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .minimumScaleFactor(0.7)
            ExerciseBadge(exercise: exercise, size: 190)
                .padding(.vertical, 6)
            Text(exercise.isGame ? exercise.fairness : L("The camera counts every rep. No snooze."))
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Spacer(minLength: 0)
            Button(action: onTry) { TryItLabel() }
                .buttonStyle(.plain)
            Button(action: onNext) { Text(L("Next")) }
                .buttonStyle(PrimaryButtonStyle())
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 20)
        .frame(maxWidth: 460)
    }
}

/// "Try it now": the second button wherever the real challenge can be played.
private struct TryItLabel: View {
    var body: some View {
        Label(L("Try it now"), systemImage: "camera.fill")
            .font(.headline)
            .foregroundStyle(Theme.accent)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(Theme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

// MARK: - 7/7 Amount

private struct AmountStep: View {
    let exercise: Exercise
    /// Alarm mornings in a year.
    let mornings: Int
    @Binding var difficulty: Difficulty
    @Binding var amount: Int

    private var number: String {
        exercise.kind == .hold ? Exercise.durationText(amount) : "\(amount)"
    }

    var body: some View {
        VStack(spacing: 0) {
            StepTitle(text: exercise.amountQuestion)
            if exercise == .hunt { huntItems } else { amountCard }
        }
    }

    /// The hunt has no amount: this screen asks what there is to find.
    private var huntItems: some View {
        ScrollView {
            Text(L("You can't take the photo from bed. By the time you find it, you're up."))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
                .padding(.top, 8)
            HuntItemsGrid()
                .padding(.horizontal, 20)
                .padding(.top, 14)
                .padding(.bottom, 40)
                .readableColumn(Layout.narrowColumn)
        }
        .softScrollEdges()
    }

    private var amountCard: some View {
        ViewThatFits(in: .vertical) {
            amountPage(badge: 72, bars: true)
            amountPage(badge: 60, bars: false)
            amountPage(badge: 40, bars: false)
        }
    }

    private func amountPage(badge: CGFloat, bars: Bool) -> some View {
        VStack(spacing: 0) {
            Spacer(minLength: 12)

            VStack(spacing: 14) {
                ExerciseBadge(exercise: exercise, size: badge)
                HStack(spacing: 22) {
                    stepButton("minus") {
                        amount = max(exercise.amountRange.lowerBound, amount - exercise.amountStep)
                    }
                    VStack(spacing: 0) {
                        Text(number)
                            .font(.system(size: exercise.kind == .hold ? 44 : 68, weight: .heavy, design: .rounded))
                            .monospacedDigit()
                            .contentTransition(.numericText(value: Double(amount)))
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                        Text(exercise.kind == .hold ? exercise.title : exercise.noun)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.secondary)
                    }
                    .frame(minWidth: 130)
                    .animation(.spring(response: 0.3, dampingFraction: 0.8), value: amount)
                    stepButton("plus") {
                        amount = min(exercise.amountRange.upperBound, amount + exercise.amountStep)
                    }
                }
                HStack(spacing: 8) {
                    ForEach(Difficulty.allCases) { tier in
                        Button {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) {
                                difficulty = tier
                                amount = exercise.defaultAmount(for: tier)
                            }
                        } label: {
                            ChoicePill(title: tier.title, selected: tier == difficulty)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(maxWidth: 420)
            .bubbleCard(cornerRadius: 30, padding: 18)
            .padding(.horizontal, 24)
            YearTotalChart(exercise: exercise, amount: amount, mornings: mornings, bars: bars)
                .padding(.horizontal, 24)
                .padding(.top, 14)

            Spacer(minLength: 12)
            Spacer(minLength: 0)
        }
    }

    private func stepButton(_ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.title3.weight(.heavy))
                .foregroundStyle(.white)
                .frame(width: 50, height: 50)
                .background(Theme.gradient, in: Circle())
                .shadow(color: Theme.indigo.opacity(0.3), radius: 8, y: 4)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .buttonRepeatBehavior(.enabled)
    }
}

// MARK: - Permission explainer

/// What Alarmy shows before its system prompts: a dimmed screen, one card,
/// what is about to be asked and why. The button is a neutral "Continue" —
/// App Review guideline 5.1.1(iv): a custom screen shown before a
/// permission request must not use "Allow" (or similar); the system alert
/// is where the user decides.
private struct PermissionCoachCard: View {
    let coach: OnboardingView.Coach
    let busy: Bool
    var onContinue: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            VStack(spacing: 14) {
                Mascot(mood: coach == .ring ? .ring : .look, size: 118)
                    .padding(.top, -6)
                Text(coach == .ring ? L("Make sure your alarm rings") : L("Let the camera count"))
                    .font(.title2.weight(.heavy))
                    .tracking(-0.4)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                if coach == .ring {
                    HStack(spacing: 10) {
                        chip("⏰", L("Alarms"))
                        chip("🔔", L("Notifications"))
                    }
                    Text(L("So it rings when your phone is locked or silent."))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                } else {
                    chip("📷", L("Camera"))
                    Text(L("The camera counts your reps to turn off the alarm. Everything stays on your phone. Nothing is recorded."))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                Button(action: onContinue) { Text(L("Continue")) }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(busy)
                    .opacity(busy ? 0.6 : 1)
                    .padding(.top, 6)
            }
            .padding(22)
            .frame(maxWidth: 380)
            .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 32, style: .continuous))
            .shadow(color: .black.opacity(0.3), radius: 30, y: 12)
            .padding(.horizontal, 24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .fillsPad()
        }
    }

    private func chip(_ emoji: String, _ title: String) -> some View {
        HStack(spacing: 6) {
            Text(emoji)
            Text(title).font(.subheadline.weight(.bold))
        }
        .lineLimit(1)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Theme.accent.opacity(0.14), in: Capsule())
    }
}

// MARK: - Your plan

/// The answers, read back: Wakey cheering under the spotlight over the plan
/// the user just made — their goal, then the alarm in four lines. A stage in
/// either theme: a lit one in light mode (the app's default), the night
/// one in dark mode.
private struct OnboardingPlanScene: View {
    let goal: OnboardingQuiz.Goal
    let plan: OnboardingPlan
    var onContinue: () -> Void

    @State private var shown = false
    @Environment(\.colorScheme) private var scheme

    private var night: Bool { scheme == .dark }
    private var ink: Color { night ? .white : Color(red: 0.11, green: 0.09, blue: 0.22) }
    private var soft: Color { ink.opacity(night ? 0.7 : 0.62) }
    private var hairline: Color { ink.opacity(night ? 0.12 : 0.08) }

    private var hoursBack: Int { plan.snoozeHoursPerYear }

    private var rows: [(emoji: String, title: String, detail: String)] {
        [("⏰", plan.timeText, plan.daysText),
         (plan.exercise.emoji, plan.challengeText, L("To turn it off")),
         ("🔔", plan.soundName, L("Full volume"))]
    }

    /// What a year of it adds up to.
    private var year: [(number: String, label: String)] {
        func text(_ n: Int) -> String { n.formatted(.number.locale(AppLanguage.current.locale)) }
        let mornings = plan.repeatDays.count * 52
        var all: [(String, String)] = [(text(mornings), L("mornings up on time"))]
        if hoursBack > 0 { all.append((text(hoursBack), L("hours back from snooze"))) }
        if plan.exercise.kind == .reps, !plan.exercise.isGame { all.append((text(plan.amount * mornings), plan.exercise.noun)) }
        return all
    }

    var body: some View {
        ZStack {
            LinearGradient(colors: night
                               ? [Color(red: 0.07, green: 0.05, blue: 0.16), Color(red: 0.03, green: 0.02, blue: 0.08)]
                               : [Color(red: 0.98, green: 0.96, blue: 1.0), Color(red: 0.93, green: 0.90, blue: 1.0)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                Spotlight(lit: shown)
                    .overlay(alignment: .bottom) {
                        Mascot(mood: shown ? .cheer : .look, size: 124)
                            .padding(.bottom, 22)
                    }
                    .frame(maxWidth: 420)
                    .frame(minHeight: 112, maxHeight: 250)
                    .layoutPriority(-1)

                Text(L("Your plan") + " · " + goal.title)
                    .font(.footnote.weight(.heavy))
                    .textCase(.uppercase)
                    .tracking(1.2)
                    .foregroundStyle(soft)
                    .multilineTextAlignment(.center)
                    .padding(.top, 10)
                    .padding(.horizontal, 24)
                Text(plan.readyLine)
                    .font(.title2.weight(.heavy))
                    .tracking(-0.4)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .minimumScaleFactor(0.7)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
                    .padding(.horizontal, 28)

                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                        if index > 0 { Divider().overlay(hairline).padding(.leading, 52) }
                        HStack(spacing: 12) {
                            EmojiIcon(emoji: row.emoji, tint: night ? .white : Theme.accent, size: 36)
                            Text(row.title)
                                .font(.body.weight(.bold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                            Spacer(minLength: 8)
                            Text(row.detail)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(soft)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                        }
                        // Whole lines, whatever the page is short of: the
                        // spotlight gives way, not the text.
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, 9)
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 4)
                .background(Color.white.opacity(night ? 0.08 : 0.78), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(hairline, lineWidth: 1))
                .frame(maxWidth: 420)
                .padding(.horizontal, 24)
                .padding(.top, 18)

                Text(L("One year from now"))
                    .font(.headline.weight(.heavy))
                    .padding(.top, 16)
                HStack(alignment: .top, spacing: 8) {
                    ForEach(Array(year.enumerated()), id: \.offset) { _, item in
                        VStack(spacing: 2) {
                            Text(item.number)
                                .font(.system(size: 27, weight: .heavy, design: .rounded))
                                .foregroundStyle(Theme.gradient)
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                            Text(item.label)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(soft)
                                .multilineTextAlignment(.center)
                                .lineLimit(2, reservesSpace: true)
                                .minimumScaleFactor(0.75)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10).padding(.horizontal, 6)
                        .background(Color.white.opacity(night ? 0.08 : 0.78), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(hairline, lineWidth: 1))
                        .scaleEffect(shown ? 1 : 0.7)
                        .opacity(shown ? 1 : 0)
                        .accessibilityElement(children: .combine)
                    }
                }
                .frame(maxWidth: 420)
                .padding(.horizontal, 24)
                .padding(.top, 8)

                Spacer(minLength: 12)

                Button(action: onContinue) { Text(L("Continue")) }
                    .buttonStyle(PrimaryButtonStyle())
                    .frame(maxWidth: 460)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 24)
            }
            .foregroundStyle(ink)
            .padding(.top, 8)
            .fillsPad()
        }
        .onAppear {
            withAnimation(.spring(response: 0.5, dampingFraction: 0.7).delay(0.25)) { shown = true }
            Analytics.log(.planBuilt, ["goal": goal.rawValue])
        }
    }
}

/// A cone of light from above, a lit patch of floor, and dust drifting
/// through the beam.
private struct Spotlight: View {
    /// Brighter (and warmer) once the alarm is ready.
    let lit: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date()

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { timeline in
            let t = reduceMotion ? 0 : timeline.date.timeIntervalSince(start)
            Canvas { context, size in
                let mid = size.width / 2
                let floorY = size.height - 34
                let reach = min(size.width * 0.42, 170)
                let glow = lit ? 1.0 : 0.72 + 0.06 * sin(t * 1.3)

                // The beam.
                var beam = Path()
                beam.move(to: CGPoint(x: mid - 34, y: 0))
                beam.addLine(to: CGPoint(x: mid + 34, y: 0))
                beam.addLine(to: CGPoint(x: mid + reach, y: floorY))
                beam.addLine(to: CGPoint(x: mid - reach, y: floorY))
                beam.closeSubpath()
                context.fill(beam, with: .linearGradient(
                    // (Out of nowhere at the top, not from a sliced-off edge.)
                    Gradient(stops: [.init(color: Color(red: 0.62, green: 0.52, blue: 1).opacity(0), location: 0),
                                     .init(color: Color(red: 0.62, green: 0.52, blue: 1).opacity(0.32 * glow), location: 0.34),
                                     .init(color: Color(red: 0.45, green: 0.36, blue: 0.95).opacity(0.10 * glow), location: 1)]),
                    startPoint: CGPoint(x: mid, y: 0), endPoint: CGPoint(x: mid, y: floorY)))

                // The floor it lands on.
                let pool = CGRect(x: mid - reach, y: floorY - 26, width: reach * 2, height: 52)
                context.fill(Path(ellipseIn: pool), with: .radialGradient(
                    Gradient(colors: [Color(red: 0.72, green: 0.58, blue: 1).opacity(0.55 * glow),
                                      Color(red: 0.36, green: 0.27, blue: 0.80).opacity(0.30 * glow)]),
                    center: CGPoint(x: mid, y: floorY), startRadius: 0, endRadius: reach))

                // Dust: each mote drifts up through the beam on its own
                // period and fades in and out at the ends of its path.
                for i in 0..<14 {
                    let seed = Double(i) * 12.9898
                    let period = 5.5 + 3.0 * (sin(seed) * 0.5 + 0.5)
                    let phase = ((t / period) + (sin(seed * 1.7) * 0.5 + 0.5)).truncatingRemainder(dividingBy: 1)
                    let y = floorY - 20 - phase * (floorY - 40)
                    let spread = 34 + (reach - 34) * (y / floorY)
                    let x = mid + spread * 0.85 * sin(seed * 3.1) + 7 * sin(t * 0.6 + seed)
                    let fade = sin(.pi * phase)
                    let r = 1.3 + 1.4 * (sin(seed * 2.3) * 0.5 + 0.5)
                    context.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                                 with: .color(.white.opacity(0.5 * fade * glow)))
                }
            }
        }
        .animation(.easeInOut(duration: 0.6), value: lit)
        .accessibilityHidden(true)
    }
}

#Preview {
    OnboardingView(onDone: {})
}
