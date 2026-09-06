import SwiftUI
import Charts
import UIKit

/// The Stats screen (M5), with a shareable card in the toolbar (M7).
struct StatsView: View {
    @EnvironmentObject private var stats: StatsStore
    @Environment(\.dismiss) private var dismiss

    @State private var shareImage: Image?

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackdrop()
                if stats.events.isEmpty {
                    emptyState
                } else {
                    ScrollView {
                        VStack(spacing: 24) {
                            SummaryGrid()
                            FormReportSection()
                            TrendChart()
                            CalendarHeatmap()
                        }
                        .padding()
                    }
                }
            }
            .navigationTitle(L("Stats"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if let shareImage {
                        ShareLink(item: shareImage,
                                  preview: SharePreview(L("My Wakeout streak"), image: shareImage)) {
                            Image(systemName: "square.and.arrow.up")
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Done")) { dismiss() }
                }
            }
            // Rendered once per presentation, AFTER the first frame is up:
            // `ImageRenderer` is synchronous main-actor work (a 1200×1200
            // card at 2×), so yield for a beat first or it runs during the
            // sheet's presentation animation.
            .task {
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled else { return }
                renderShareCard()
            }
        }
    }

    private func renderShareCard() {
        guard shareImage == nil, !stats.events.isEmpty else { return }
        shareImage = ShareCardRenderer.image(
            headline: L("My mornings"),
            streak: stats.currentStreak,
            totalPushups: stats.totalPushups)
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "chart.bar.xaxis")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(Theme.gradient)
                .padding(26)
                .glassCard(cornerRadius: 28)
            Text(L("No workouts yet"))
                .font(.headline)
                .padding(.top, 6)
            Text(L("Finish a pushup alarm and your stats will show up here."))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
        }
    }
}

// MARK: - Summary

private struct SummaryGrid: View {
    @EnvironmentObject private var stats: StatsStore

    private var columns: [GridItem] { [GridItem(.flexible()), GridItem(.flexible())] }

    var body: some View {
        LazyVGrid(columns: columns, spacing: 12) {
            StatTile(title: L("Current streak"), value: "\(stats.currentStreak)",
                     unit: stats.currentStreak == 1 ? L("day") : L("days"), systemImage: "flame.fill")
            StatTile(title: L("Best streak"), value: "\(stats.bestStreak)",
                     unit: stats.bestStreak == 1 ? L("day") : L("days"), systemImage: "trophy.fill")
            StatTile(title: L("Completion rate"), value: "\(Int((stats.completionRate * 100).rounded()))%",
                     unit: L("of alarms"), systemImage: "checkmark.circle.fill")
            StatTile(title: L("Total pushups"), value: "\(stats.totalPushups)",
                     unit: L("all time"), systemImage: "figure.strengthtraining.traditional")
        }
    }
}

private struct StatTile: View {
    let title: String
    let value: String
    let unit: String
    let systemImage: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                IconChip(systemName: systemImage, size: 26)
                Text(title)
                    .techLabel()
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
            }
            Text(value)
                .font(.system(.title, weight: .bold))
                .monospacedDigit()
                .tracking(-0.5)
            Text(unit).font(.caption2).foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .glassCard(cornerRadius: 18)
    }
}

// MARK: - Trend chart

private struct TrendChart: View {
    @EnvironmentObject private var stats: StatsStore

    var body: some View {
        let data = stats.recentDailyTotals(days: 14)
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Pushups over time")).font(.headline)
            Text(L("Last 14 days")).techLabel()

            Chart(data) { item in
                BarMark(
                    x: .value("Day", item.date, unit: .day),
                    y: .value("Pushups", item.pushups)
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
        .padding(16)
        .glassCard(cornerRadius: 18)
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
        .glassCard(cornerRadius: 18)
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
            .accessibilityLabel(formScore.map { L("%d: %d pushups, form %@", day, reps, FormReport.gradeWord(for: $0)) }
                                ?? L("%d: %d pushups", day, reps))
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
