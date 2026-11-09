import SwiftUI

/// The Exercises tab: the catalog of moves an alarm can ask for — Wakeout's
/// "missions". Grouped by what they wake up; each card shows the move
/// looping. Tap one to see how it's done, try it right now, or put it on
/// your alarm.
struct ExercisesView: View {
    @EnvironmentObject private var storeManager: StoreManager
    @EnvironmentObject private var stats: StatsStore
    @State private var detail: Exercise?

    private let season = Season.current
    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    TabTitle(title: L("Exercises"),
                             subtitle: L("Pick the move that gets you out of bed."))
                        .padding(.horizontal, 4)

                    ForEach(Exercise.Group.allCases) { group in
                        VStack(spacing: 10) {
                            BubbleHeader(emoji: group.emoji, title: group.title)
                            LazyVGrid(columns: columns, spacing: 12) {
                                ForEach(Exercise.allCases.filter { $0.group == group }) { exercise in
                                    Button { detail = exercise } label: {
                                        ExerciseCard(exercise: exercise,
                                                     locked: storeManager.isExerciseLocked(exercise),
                                                     total: stats.totalsByExercise[exercise] ?? 0)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .background(SeasonalBackdrop(season: season, subtle: true))
            .toolbar(.hidden, for: .navigationBar)
            .sheet(item: $detail) { ExerciseDetailView(exercise: $0) }
        }
    }
}

private struct ExerciseCard: View {
    let exercise: Exercise
    let locked: Bool
    let total: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                ExerciseBadge(exercise: exercise, size: 64)
                Spacer()
                if locked { ProBadge() }
            }
            Text(exercise.title)
                .font(.headline.weight(.heavy))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(exercise.tagline)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2, reservesSpace: true)
                .multilineTextAlignment(.leading)
            if total > 0 {
                Text(exercise.kind == .hold ? Exercise.durationText(total)
                                            : L("%d done", total))
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(exercise.tint)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .bubbleCard(cornerRadius: 24, padding: 14)
        .contentShape(RoundedRectangle(cornerRadius: 24))
        .accessibilityElement(children: .combine)
    }
}

/// How one exercise is done, where the phone goes, and the two things you
/// can do with it: try it now, or put it on your alarm.
struct ExerciseDetailView: View {
    let exercise: Exercise

    @EnvironmentObject private var storeManager: StoreManager
    @EnvironmentObject private var router: AppRouter
    @Environment(\.dismiss) private var dismiss

    private var locked: Bool { storeManager.isExerciseLocked(exercise) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    hero
                    howTo
                    placement
                    tiers
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 150)
            }
            .background(SeasonalBackdrop(subtle: true))
            .overlay(alignment: .bottom) { actions }
            .navigationTitle(exercise.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.body.weight(.semibold))
                    }
                    .accessibilityLabel(L("Close"))
                }
                if locked {
                    ToolbarItem(placement: .confirmationAction) { ProBadge() }
                }
            }
        }
    }

    private var hero: some View {
        VStack(spacing: 10) {
            ExerciseFigure(exercise: exercise, color: .white, lineWidth: 6)
                .frame(height: 190)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(exercise.gradient, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
                .shadow(color: exercise.tint.opacity(0.35), radius: 16, y: 8)
            Text(exercise.tagline)
                .font(.title3.weight(.heavy))
                .multilineTextAlignment(.center)
            Text(exercise.kind == .hold ? L("Counted in seconds. Rest whenever you need to: your time is kept.")
                                        : L("Counted by the camera, rep by rep. Sloppy reps don't count."))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.top, 8)
    }

    private var howTo: some View {
        VStack(alignment: .leading, spacing: 12) {
            BubbleHeader(emoji: "📝", title: L("How to do it"))
            ForEach(Array(exercise.howTo.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .top, spacing: 12) {
                    Text("\(index + 1)")
                        .font(.subheadline.weight(.heavy))
                        .foregroundStyle(.white)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(exercise.gradient))
                    Text(step)
                        .font(.body.weight(.medium))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
            }
        }
        .bubbleCard()
    }

    private var placement: some View {
        VStack(alignment: .leading, spacing: 10) {
            BubbleHeader(emoji: "📱", title: L("Where the phone goes"))
            HStack(spacing: 14) {
                // A tiny phone, lying on its side or standing up.
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(exercise.tint, lineWidth: 3)
                    .frame(width: exercise.placement == .landscape ? 54 : 30,
                           height: exercise.placement == .landscape ? 30 : 54)
                    .frame(width: 56, height: 56)
                Text(exercise.setupLine)
                    .font(.body.weight(.medium))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .bubbleCard()
    }

    private var tiers: some View {
        VStack(alignment: .leading, spacing: 10) {
            BubbleHeader(emoji: "🎚️", title: L("Three levels"))
            ForEach(Difficulty.allCases) { tier in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(tier.title)
                        .font(.subheadline.weight(.heavy))
                        .frame(width: 96, alignment: .leading)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(exercise.amountText(exercise.defaultAmount(for: tier)))
                            .font(.subheadline.weight(.semibold))
                        Text(exercise.tierDetail(tier))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .bubbleCard()
    }

    private var actions: some View {
        VStack(spacing: 10) {
            Button {
                dismiss()
                // Let the sheet go before the full-screen cover comes up.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                    router.startPractice(exercise, store: storeManager)
                }
            } label: {
                Text(practiceTitle)
            }
            .buttonStyle(BubbleButtonStyle())

            Button {
                dismiss()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                    if locked {
                        router.paywall = .exercise
                    } else {
                        router.tab = .alarms
                        router.alarmPreset = exercise
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(L("Use for my alarm"))
                    if locked { ProBadge(compact: true) }
                }
                .font(.subheadline.weight(.bold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.primary)
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 10)
        .background(
            LinearGradient(colors: [.clear, Color(.systemBackground).opacity(0.92), Color(.systemBackground)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        )
    }

    /// "Practise now" — or, for a Pro exercise a free user can still sample,
    /// how many free tries are left.
    private var practiceTitle: String {
        guard locked else { return L("Try it now") }
        let left = storeManager.freeWorkoutsRemaining
        if left == 0 { return L("Unlock with Pro") }
        return left == 1 ? L("Try it free (1 try left)") : L("Try it free (%d tries left)", left)
    }
}

#Preview {
    ExercisesView()
        .environmentObject(StoreManager.shared)
        .environmentObject(StatsStore())
        .environmentObject(AppRouter())
}
