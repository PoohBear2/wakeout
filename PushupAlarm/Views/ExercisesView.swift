import SwiftUI

/// The Exercises tab: the catalog of moves an alarm can ask for — Wakeout's
/// "missions". Grouped by what they wake up; each card shows the move
/// looping. Tap one to see how it's done, try it right now, or put it on
/// your alarm.
struct ExercisesView: View {
    @EnvironmentObject private var stats: StatsStore
    @State private var detail: Exercise?

    private let season = Season.current
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// Two cards across on a phone, three on an iPad (no group has more
    /// than three, so every row is full or ends a group).
    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 12), count: sizeClass == .regular ? 3 : 2)
    }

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
                .readableColumn(760)
            }
            .softTabEdges()
            .background(SeasonalBackdrop(season: Season.current))
            .toolbar(.hidden, for: .navigationBar)
            .sheet(item: $detail) { ExerciseDetailView(exercise: $0).pageSheet() }
        }
    }
}

private struct ExerciseCard: View {
    let exercise: Exercise
    let total: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ExerciseBadge(exercise: exercise, size: 64)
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
                Text(exercise.kind == .hold || exercise.isGame ? exercise.totalText(total)
                                                               : L("%d done", total))
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(exercise.tint)
            }
        }
        // As tall as the tallest card in the row ("6 done" adds a line).
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .bubbleCard(cornerRadius: 24, padding: 14)
        .contentShape(RoundedRectangle(cornerRadius: 24))
        .accessibilityElement(children: .combine)
    }
}

/// How one exercise is done, where the phone goes, and the two things you
/// can do with it: try it now, or put it on your alarm.
struct ExerciseDetailView: View {
    let exercise: Exercise

    @EnvironmentObject private var router: AppRouter
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    hero
                    howTo
                    if exercise == .hunt {
                        HuntItemsCard()
                    } else {
                        placement
                        tiers
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 150)
                .readableColumn(Layout.narrowColumn)
            }
            .softScrollEdges(tail: 112)
            .background(SeasonalBackdrop(subtle: true))
            .overlay(alignment: .bottom) { actions }
            .navigationTitle(exercise.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.body.weight(.semibold))
                    }
                    .accessibilityLabel(L("Close"))
                }
            }
        }
    }

    private var hero: some View {
        VStack(spacing: 10) {
            Group {
                if exercise.isGame {
                    GameFigure(exercise: exercise).frame(height: 214)
                } else {
                    ExerciseFigure(exercise: exercise, color: .white, lineWidth: 6)
                        .frame(height: 190)
                        .padding(.vertical, 12)
                }
            }
                .frame(maxWidth: .infinity)
                .background(exercise.gradient)
                .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                .shadow(color: exercise.tint.opacity(0.35), radius: 16, y: 8)
            Text(exercise.tagline)
                .font(.title3.weight(.heavy))
                .multilineTextAlignment(.center)
            Text(exercise.fairness)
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
                    router.practice = exercise
                }
            } label: {
                Text(L("Try it now"))
            }
            .buttonStyle(BubbleButtonStyle())

            Button {
                dismiss()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                    router.tab = .alarms
                    router.alarmPreset = exercise
                }
            } label: {
                Text(L("Use for my alarm"))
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
        .readableColumn(Layout.narrowColumn)
        .background(
            LinearGradient(colors: [.clear, Color(.systemBackground).opacity(0.92), Color(.systemBackground)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        )
    }
}

#Preview {
    ExercisesView()
        .environmentObject(StoreManager.shared)
        .environmentObject(StatsStore())
        .environmentObject(AppRouter())
}
