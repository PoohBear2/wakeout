import SwiftUI

/// The onboarding quiz's answers (Milestone 14), persisted so the first
/// alarm, the "your plan" page and the paywall headline can use them.
enum OnboardingQuiz {
    enum Goal: String, CaseIterable, Identifiable {
        case stopSnoozing, getFit, consistency, energy
        var id: String { rawValue }

        var title: String {
            switch self {
            case .stopSnoozing: return L("Stop hitting snooze")
            case .getFit:       return L("Get stronger")
            case .consistency:  return L("Wake up at the same time every day")
            case .energy:       return L("Start the day with energy")
            }
        }
        var emoji: String {
            switch self {
            case .stopSnoozing: return "😴"
            case .getFit:       return "💪"
            case .consistency:  return "📅"
            case .energy:       return "⚡️"
            }
        }
        /// The paywall headline tailored to the goal.
        var paywallHeadline: String {
            switch self {
            case .stopSnoozing: return L("Your snooze-proof plan is ready")
            case .getFit:       return L("Your get-stronger plan is ready")
            case .consistency:  return L("Your same-time-every-day plan is ready")
            case .energy:       return L("Your high-energy-morning plan is ready")
            }
        }
        /// Suggested pushups for the first alarm.
        var suggestedReps: Int {
            switch self {
            case .stopSnoozing: return 8
            case .getFit:       return 15
            case .consistency:  return 10
            case .energy:       return 10
            }
        }
    }

    enum Snoozes: Int, CaseIterable, Identifiable {
        case never = 0, once = 1, few = 3, many = 6
        var id: Int { rawValue }
        var title: String {
            switch self {
            case .never: return L("Never")
            case .once: return L("Once")
            case .few:  return L("2–4 times")
            case .many: return L("5+ (every morning is a battle)")
            }
        }
    }

    static var goal: Goal? {
        UserDefaults.standard.string(forKey: AppSettings.quizGoal).flatMap(Goal.init(rawValue:))
    }
    static var snoozes: Snoozes? {
        guard UserDefaults.standard.object(forKey: AppSettings.quizSnoozes) != nil else { return nil }
        return Snoozes(rawValue: UserDefaults.standard.integer(forKey: AppSettings.quizSnoozes))
    }
    /// (hour, minute) the user said they want to be up, if they answered.
    static var wakeTime: (hour: Int, minute: Int)? {
        let d = UserDefaults.standard
        guard d.object(forKey: AppSettings.quizWakeHour) != nil else { return nil }
        return (d.integer(forKey: AppSettings.quizWakeHour), d.integer(forKey: AppSettings.quizWakeMinute))
    }
    /// "6:30 AM" in the current locale, or nil.
    static var wakeTimeText: String? {
        guard let t = wakeTime,
              let date = Calendar.current.date(from: DateComponents(hour: t.hour, minute: t.minute)) else { return nil }
        return date.formatted(date: .omitted, time: .shortened)
    }

    static func save(wake: Date, snoozes: Snoozes, goal: Goal) {
        let d = UserDefaults.standard
        let c = Calendar.current.dateComponents([.hour, .minute], from: wake)
        d.set(c.hour ?? 7, forKey: AppSettings.quizWakeHour)
        d.set(c.minute ?? 0, forKey: AppSettings.quizWakeMinute)
        d.set(snoozes.rawValue, forKey: AppSettings.quizSnoozes)
        d.set(goal.rawValue, forKey: AppSettings.quizGoal)
        Analytics.log(.quizAnswered, ["wake_hour": c.hour ?? 7,
                                      "snoozes": snoozes.rawValue,
                                      "goal": goal.rawValue])
    }
}

// MARK: - Quiz pages

/// "What time do you want to be up?"
struct QuizWakeTimePage: View {
    @Binding var wake: Date

    var body: some View {
        VStack(spacing: 22) {
            Spacer()
            Text("⏰").font(.system(size: 56))
            Text(L("What time do you want to be up?"))
                .font(.largeTitle.weight(.bold))
                .tracking(-0.5)
                .multilineTextAlignment(.center)
            Text(L("This becomes your first alarm."))
                .font(.body)
                .foregroundStyle(.secondary)
            DatePicker("", selection: $wake, displayedComponents: .hourAndMinute)
                .datePickerStyle(.wheel)
                .labelsHidden()
                .frame(maxHeight: 190)
                .glassCard(cornerRadius: 24)
            Spacer()
            Spacer()
        }
        .padding()
    }
}

/// "How often do you hit snooze?"
struct QuizSnoozePage: View {
    @Binding var snoozes: OnboardingQuiz.Snoozes?

    var body: some View {
        QuizChoicePage(
            emoji: "😴",
            title: L("How many times do you hit snooze?"),
            subtitle: L("Be honest — no one’s watching."),
            options: OnboardingQuiz.Snoozes.allCases,
            label: { $0.title },
            selection: $snoozes)
    }
}

/// "What's the goal?"
struct QuizGoalPage: View {
    @Binding var goal: OnboardingQuiz.Goal?

    var body: some View {
        QuizChoicePage(
            emoji: "🎯",
            title: L("What do you want out of this?"),
            subtitle: L("We’ll shape your plan around it."),
            options: OnboardingQuiz.Goal.allCases,
            label: { $0.emoji + "  " + $0.title },
            selection: $goal)
    }
}

private struct QuizChoicePage<Option: Identifiable & Equatable>: View {
    let emoji: String
    let title: String
    let subtitle: String
    let options: [Option]
    let label: (Option) -> String
    @Binding var selection: Option?

    var body: some View {
        VStack(spacing: 18) {
            Spacer()
            Text(emoji).font(.system(size: 56))
            Text(title)
                .font(.title.weight(.bold))
                .tracking(-0.5)
                .multilineTextAlignment(.center)
            Text(subtitle)
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            VStack(spacing: 10) {
                ForEach(options) { option in
                    let on = selection == option
                    Button {
                        withAnimation(.easeOut(duration: 0.15)) { selection = option }
                    } label: {
                        HStack {
                            Text(label(option))
                                .font(.headline)
                                .multilineTextAlignment(.leading)
                            Spacer()
                            Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(on ? Theme.accent : Color.secondary)
                        }
                        .padding(.horizontal, 16).padding(.vertical, 14)
                        .frame(maxWidth: .infinity)
                        .background(.ultraThinMaterial,
                                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(on ? AnyShapeStyle(Theme.gradient) : AnyShapeStyle(Theme.edge),
                                          lineWidth: on ? 2 : 1))
                        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            Spacer()
            Spacer()
        }
        .padding()
    }
}

// MARK: - "Building your plan"

/// A few seconds of visible work, then the personalised plan. The pause is
/// the point: it turns three taps into an investment, and the summary
/// shows the user their own answers back before the offer.
struct QuizPlanPage: View {
    /// True while this page is on screen; the build animation runs then.
    let active: Bool
    let wake: Date
    let snoozes: OnboardingQuiz.Snoozes?
    let goal: OnboardingQuiz.Goal?
    /// Fires once the plan is revealed (enables Continue).
    var onReady: () -> Void

    @State private var progress: Double = 0
    @State private var step = 0
    @State private var revealed = false

    private let steps = [
        L("Reading your answers…"),
        L("Picking your first exercise…"),
        L("Tuning the alarm…"),
        L("Building your plan…"),
    ]

    var body: some View {
        VStack(spacing: 22) {
            Spacer()
            if revealed {
                plan.transition(.scale(scale: 0.96).combined(with: .opacity))
            } else {
                building.transition(.opacity)
            }
            Spacer()
            Spacer()
        }
        .padding()
        .task(id: active) { if active { await run() } }
    }

    private var building: some View {
        VStack(spacing: 20) {
            ProgressView(value: progress)
                .progressViewStyle(.linear)
                .tint(Theme.accent)
                .frame(maxWidth: 260)
            Text(steps[min(step, steps.count - 1)])
                .font(.headline)
                .foregroundStyle(.secondary)
                .contentTransition(.opacity)
        }
    }

    private var plan: some View {
        VStack(spacing: 18) {
            Text("✅").font(.system(size: 56))
            Text(goal?.paywallHeadline ?? L("Your plan is ready"))
                .font(.title.weight(.bold))
                .tracking(-0.5)
                .multilineTextAlignment(.center)
            VStack(spacing: 12) {
                PlanRow(icon: "alarm.fill", title: L("Wake-up"),
                        value: wake.formatted(date: .omitted, time: .shortened))
                PlanRow(icon: "figure.strengthtraining.traditional", title: L("To turn it off"),
                        value: Exercise.pushup.amountText(goal?.suggestedReps ?? 10))
                PlanRow(icon: "hand.raised.fill", title: L("Snooze"),
                        value: snoozeValue)
            }
            .padding(16)
            .glassCard(cornerRadius: 22)
            .padding(.horizontal, 8)
            Text(L("You can change any of this later."))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var snoozeValue: String {
        switch snoozes {
        case nil, .never?:        return L("Off")
        case .once?:              return L("Off — was 1×")
        case .few?:               return L("Off — was 2–4×")
        case .many?:              return L("Off — was 5+×")
        }
    }

    @MainActor private func run() async {
        guard !revealed else { return }
        for i in 0..<steps.count {
            step = i
            withAnimation(.easeInOut(duration: 0.6)) { progress = Double(i + 1) / Double(steps.count) }
            try? await Task.sleep(nanoseconds: 650_000_000)
            if Task.isCancelled { return }
        }
        try? await Task.sleep(nanoseconds: 300_000_000)
        withAnimation(.spring(response: 0.5, dampingFraction: 0.8)) { revealed = true }
        Analytics.log(.planBuilt)
        onReady()
    }
}

private struct PlanRow: View {
    let icon: String
    let title: String
    let value: String
    var body: some View {
        HStack(spacing: 12) {
            IconChip(systemName: icon, size: 30)
            Text(title).font(.subheadline)
            Spacer()
            Text(value).font(.subheadline.weight(.bold)).monospacedDigit()
        }
    }
}
