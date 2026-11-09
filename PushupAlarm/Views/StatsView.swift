import SwiftUI
import Charts
import UIKit

/// The Stats tab: streaks and totals for everyone; the 14-day trend and the
/// calendar are Pro (shown blurred, with one line to unlock — no popups).
/// A shareable card sits next to the title.
struct StatsView: View {
    @EnvironmentObject private var stats: StatsStore
    @EnvironmentObject private var storeManager: StoreManager
    @EnvironmentObject private var router: AppRouter

    @State private var shareImage: Image?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    HStack(alignment: .top) {
                        TabTitle(title: L("Stats"), subtitle: L("Every rep you've banked."))
                        if let shareImage {
                            ShareLink(item: shareImage,
                                      preview: SharePreview(L("My Wakeout streak"), image: shareImage)) {
                                Image(systemName: "square.and.arrow.up")
                                    .font(.body.weight(.bold))
                                    .frame(width: 42, height: 42)
                                    .background(Circle().fill(Color.secondary.opacity(0.12)))
                            }
                            .accessibilityLabel(L("Share"))
                        }
                    }
                    .padding(.horizontal, 4)

                    if stats.events.isEmpty {
                        emptyState
                    } else {
                        SummaryGrid()
                        ExerciseBreakdown()
                        TrendChart()
                            .proLocked(storeManager.isStatsLocked, title: L("14-day trend")) {
                                router.paywall = .stats
                            }
                        CalendarHeatmap()
                            .proLocked(storeManager.isStatsLocked, title: L("Your calendar")) {
                                router.paywall = .stats
                            }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .background(SeasonalBackdrop(subtle: true))
            .toolbar(.hidden, for: .navigationBar)
            // Rendered AFTER the first frame is up: `ImageRenderer` is
            // synchronous main-actor work (a 1200×1200 card at 2×).
            .task(id: stats.events.count) {
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled else { return }
                renderShareCard()
            }
        }
    }

    private func renderShareCard() {
        guard !stats.events.isEmpty else { return }
        shareImage = ShareCardRenderer.image(
            headline: L("My mornings"),
            streak: stats.currentStreak,
            totalPushups: stats.totalPushups)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Text("📊").font(.system(size: 50))
            Text(L("No workouts yet"))
                .font(.title3.weight(.heavy))
            Text(L("Beat an alarm or try an exercise and your streak starts here."))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button { router.tab = .exercises } label: {
                Text(L("Browse exercises"))
            }
            .buttonStyle(BubbleButtonStyle(compact: true))
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .bubbleCard(cornerRadius: 28, padding: 24)
    }
}

// MARK: - By exercise

/// All-time amount per exercise, as coloured bars — which moves you
/// actually do.
private struct ExerciseBreakdown: View {
    @EnvironmentObject private var stats: StatsStore

    var body: some View {
        let totals = stats.totalsByExercise
        let done = Exercise.allCases.filter { (totals[$0] ?? 0) > 0 }
            .sorted { (totals[$0] ?? 0) > (totals[$1] ?? 0) }
        let top = Double(done.compactMap { totals[$0] }.max() ?? 1)
        if !done.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                BubbleHeader(emoji: "🏅", title: L("By exercise"))
                ForEach(done) { exercise in
                    let amount = totals[exercise] ?? 0
                    HStack(spacing: 10) {
                        ExerciseBadge(exercise: exercise, size: 30, animated: false)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(exercise.title).font(.subheadline.weight(.bold))
                                Spacer()
                                Text(exercise.kind == .hold ? Exercise.durationText(amount) : "\(amount)")
                                    .font(.subheadline.weight(.heavy))
                                    .monospacedDigit()
                            }
                            GeometryReader { geo in
                                Capsule().fill(Color.secondary.opacity(0.12))
                                    .overlay(alignment: .leading) {
                                        Capsule().fill(exercise.gradient)
                                            .frame(width: max(6, geo.size.width * Double(amount) / top))
                                    }
                            }
                            .frame(height: 7)
                        }
                    }
                }
            }
            .bubbleCard()
        }
    }
}

// MARK: - Summary

private struct SummaryGrid: View {
    @EnvironmentObject private var stats: StatsStore

    private var columns: [GridItem] { [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)] }

    var body: some View {
        LazyVGrid(columns: columns, spacing: 10) {
            StatTile(emoji: "🔥", value: "\(stats.currentStreak)",
                     title: stats.currentStreak == 1 ? L("day streak") : L("days streak"))
            StatTile(emoji: "🏆", value: "\(stats.bestStreak)", title: L("best streak"))
            StatTile(emoji: "💪", value: "\(stats.totalReps)", title: L("total reps"))
            if stats.completionRate > 0 {
                StatTile(emoji: "✅", value: "\(Int((stats.completionRate * 100).rounded()))%",
                         title: L("alarms beaten"))
            } else {
                StatTile(emoji: "📅", value: "\(stats.dailyPushups().count)", title: L("days completed"))
            }
        }
    }
}

private struct StatTile: View {
    let emoji: String
    let value: String
    let title: String

    var body: some View {
        HStack(spacing: 10) {
            Text(emoji).font(.title)
            VStack(alignment: .leading, spacing: 0) {
                Text(value)
                    .font(.title.weight(.heavy))
                    .monospacedDigit()
                    .tracking(-0.5)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .bubbleCard(cornerRadius: 22, padding: 14)
    }
}

// MARK: - Trend chart

private struct TrendChart: View {
    @EnvironmentObject private var stats: StatsStore

    var body: some View {
        let data = stats.recentDailyTotals(days: 14)
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Activity over time")).font(.headline)
            Text(L("Last 14 days")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)

            Chart(data) { item in
                BarMark(
                    x: .value("Day", item.date, unit: .day),
                    y: .value("Reps", item.pushups)
                )
                .foregroundStyle(Theme.accent.gradient)
                .cornerRadius(4)
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: .day, count: 3)) { _ in
                    AxisGridLine()
                    AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                }
            }
            .chartYAxis { AxisMarks(position: .leading) }
            .frame(height: 200)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .bubbleCard(cornerRadius: 24, padding: 16)
    }
}

// MARK: - Calendar heatmap

private struct CalendarHeatmap: View {
    @EnvironmentObject private var stats: StatsStore
    @State private var monthAnchor: Date = Calendar.current.startOfDay(for: Date())

    private let cal = Calendar.current

    /// DateFormatters are expensive to build and `body` re-evaluates often,
    /// so cache one per (locale, format) — the language can change at runtime.
    private static var formatterCache: [String: DateFormatter] = [:]
    private static func formatter(format: String? = nil) -> DateFormatter {
        let locale = AppLanguage.current.locale
        let key = locale.identifier + "|" + (format ?? "")
        if let cached = formatterCache[key] { return cached }
        let f = DateFormatter()
        f.locale = locale
        if let format { f.dateFormat = format }
        formatterCache[key] = f
        return f
    }

    /// Localized one-letter weekday headers (Sunday-first, like the grid).
    private var weekdaySymbols: [String] {
        Self.formatter().veryShortWeekdaySymbols
    }

    var body: some View {
        let totals = stats.dailyPushups()
        let formScores = stats.dailyFormScore()
        let monthMax = maxInMonth(totals)

        VStack(alignment: .leading, spacing: 12) {
            header

            HStack(spacing: 6) {
                ForEach(weekdaySymbols.indices, id: \.self) { i in
                    Text(weekdaySymbols[i])
                        .font(.caption2).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
            }

            let cells = monthCells()
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 7), spacing: 6) {
                ForEach(cells.indices, id: \.self) { i in
                    if let date = cells[i] {
                        let day = cal.startOfDay(for: date)
                        let reps = totals[day] ?? 0
                        DayCell(day: cal.component(.day, from: date),
                                reps: reps,
                                intensity: intensity(reps: reps, max: monthMax),
                                formScore: formScores[day],
                                isToday: cal.isDateInToday(date))
                    } else {
                        Color.clear.frame(height: 38)
                    }
                }
            }

            legend
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .bubbleCard(cornerRadius: 24, padding: 0)
    }

    private var header: some View {
        HStack {
            Text(monthTitle).font(.headline)
            Spacer()
            Button { shiftMonth(-1) } label: { Image(systemName: "chevron.left") }
                .padding(.horizontal, 6)
            Button { shiftMonth(1) } label: { Image(systemName: "chevron.right") }
                .disabled(isCurrentMonth)
                .padding(.horizontal, 6)
        }
    }

    private var legend: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(L("Less")).font(.caption2).foregroundStyle(.secondary)
                ForEach([0.0, 0.25, 0.5, 0.75, 1.0], id: \.self) { level in
                    RoundedRectangle(cornerRadius: 3)
                        .fill(color(for: level))
                        .frame(width: 16, height: 16)
                }
                Text(L("More")).font(.caption2).foregroundStyle(.secondary)
            }
            // Form (M12): a gold dot under the day, brighter = better form.
            HStack(spacing: 10) {
                Text(L("Form")).font(.caption2).foregroundStyle(.secondary)
                ForEach(0..<3, id: \.self) { level in
                    HStack(spacing: 4) {
                        FormDot(level: level)
                        Text(FormReport.gradeWord(for: FormReport.levelScores[level]))
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(.top, 4)
    }

    private struct DayCell: View {
        let day: Int
        let reps: Int
        /// Volume, 0…1 relative to the month's best day → purple fill.
        let intensity: Double
        /// Average form score that day, if any → gold dot.
        let formScore: Int?
        let isToday: Bool

        var body: some View {
            VStack(spacing: 3) {
                Text("\(day)")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(intensity > 0.5 ? .white : .primary)
                if let formScore {
                    FormDot(level: FormReport.gradeLevel(for: formScore))
                } else {
                    Color.clear.frame(width: 8, height: 8)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 38)
            .background(RoundedRectangle(cornerRadius: 6).fill(fillColor))
            .overlay(RoundedRectangle(cornerRadius: 6)
                .strokeBorder(isToday ? Theme.accent : .clear, lineWidth: 2))
            .accessibilityLabel(formScore.map { L("%d: %d reps, form %@", day, reps, FormReport.gradeWord(for: $0)) }
                                ?? L("%d: %d reps", day, reps))
        }


        private var fillColor: Color {
            intensity <= 0 ? Color.gray.opacity(0.15)
                           : Theme.accent.opacity(0.25 + 0.75 * intensity)
        }
    }

    /// Form marker for a day: a dark-outlined dot filled with a shade of
    /// green — lighter = Improving, darker = Amazing. The outline keeps it
    /// legible on the grey, light purple, and deep purple cells alike.
    private struct FormDot: View {
        let level: Int

        var body: some View {
            Circle()
                .fill(Theme.formShades[max(0, min(2, level))])
                .frame(width: 8, height: 8)
                .overlay(Circle().strokeBorder(Color.black.opacity(0.6), lineWidth: 1))
        }
    }

    private func color(for level: Double) -> Color {
        level <= 0 ? Color.gray.opacity(0.15) : Theme.accent.opacity(0.25 + 0.75 * level)
    }

    private func intensity(reps: Int, max: Int) -> Double {
        guard reps > 0, max > 0 else { return 0 }
        return Double(reps) / Double(max)
    }

    private func maxInMonth(_ totals: [Date: Int]) -> Int {
        let comps = cal.dateComponents([.year, .month], from: monthAnchor)
        return totals
            .filter { cal.dateComponents([.year, .month], from: $0.key) == comps }
            .map(\.value).max() ?? 0
    }

    private func monthCells() -> [Date?] {
        guard let range = cal.range(of: .day, in: .month, for: monthAnchor),
              let first = cal.date(from: cal.dateComponents([.year, .month], from: monthAnchor))
        else { return [] }
        let leading = cal.component(.weekday, from: first) - 1
        var cells: [Date?] = Array(repeating: nil, count: leading)
        for day in range {
            if let date = cal.date(byAdding: .day, value: day - 1, to: first) { cells.append(date) }
        }
        return cells
    }

    private var monthTitle: String {
        Self.formatter(format: "LLLL yyyy").string(from: monthAnchor)
    }

    private var isCurrentMonth: Bool {
        cal.dateComponents([.year, .month], from: monthAnchor)
            == cal.dateComponents([.year, .month], from: Date())
    }

    private func shiftMonth(_ delta: Int) {
        if let next = cal.date(byAdding: .month, value: delta, to: monthAnchor) { monthAnchor = next }
    }
}

#Preview {
    StatsView().environmentObject(StatsStore())
}
