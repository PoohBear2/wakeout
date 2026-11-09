import SwiftUI

/// The coach's feedback, as reusable pieces.
///
///   • `CoachTile` — the glance tile on the home tab: the latest tip in a
///     few words (tapping it opens the Coach tab).
///   • `CoachReportCard` — the full review of one session: grade, the one
///     tip, what went well, and the rep-by-rep depth strip.
///
/// Everything shown comes from `FormReport`. The first few reviews are free
/// in full (`StoreManager.freeCoachReports`). After that a free user still
/// gets the grade and what went well on every session; only the CORRECTION
/// ("one thing to fix") is Pro — and praise is never held back.
struct CoachTile: View {
    @EnvironmentObject private var stats: StatsStore
    @EnvironmentObject private var storeManager: StoreManager

    private var report: FormReport? { stats.lastFormReport }
    var body: some View {
        HStack(spacing: 10) {
            EnergyOrbView(size: 20)
                .frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 0) {
                Text(headline)
                    .font(.headline.weight(.heavy))
                    .foregroundStyle(coachGradient)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(caption)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if locked { ProBadge(compact: true) }
            Image(systemName: "chevron.right")
                .font(.caption.weight(.bold))
                .foregroundStyle(.tertiary)
        }
        .frame(minHeight: 40)
        .bubbleCard(cornerRadius: 20, padding: 12)
        .contentShape(RoundedRectangle(cornerRadius: 20))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(L("Coach") + ": " + headline)
    }

    private var headline: String {
        guard let report else { return L("Your coach is ready") }
        return locked ? L("New coach tip ready") : report.tip.shortLabel
    }

    /// Praise is never held back — only a correction can be a Pro tip.
    private var locked: Bool {
        guard let report, !report.tip.isPraise else { return false }
        return storeManager.isCoachLocked(reportsOnRecord: stats.formReports.count)
    }

    private var caption: String {
        guard let report else { return L("Finish a workout to get your first review") }
        return "\(report.exercise.title) · \(CoachReportCard.relative(report.date))"
    }
}

/// One session's review.
struct CoachReportCard: View {
    let report: FormReport
    /// Cover the detail (the tip, the wins, the strip) and offer the unlock.
    var locked = false
    var onUnlock: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                ExerciseBadge(exercise: report.exercise, size: 46, animated: false)
                VStack(alignment: .leading, spacing: 1) {
                    Text(report.exercise.title)
                        .font(.headline.weight(.heavy))
                    Text(report.amountText + " · " + Self.relative(report.date))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let score = report.score {
                    VStack(spacing: 0) {
                        Text("\(score)")
                            .font(.title2.weight(.heavy))
                            .monospacedDigit()
                        Text(report.grade)
                            .font(.caption2.weight(.bold))
                    }
                    .foregroundStyle(Self.scoreTint(score))
                }
            }

            if locked {
                lockedBody
            } else {
                detail
            }
        }
        .bubbleCard(cornerRadius: 24, padding: 16)
    }

    private var detail: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 8) {
                Text(report.tip.isPraise ? "🌟" : "🎯")
                VStack(alignment: .leading, spacing: 2) {
                    Text(report.tip.isPraise ? L("Nice work") : L("Focus next time"))
                        .font(.caption.weight(.heavy))
                        .textCase(.uppercase)
                        .tracking(0.8)
                        .foregroundStyle(.secondary)
                    Text(report.message)
                        .font(.subheadline.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if !report.wins.isEmpty {
                // Wraps onto a second line rather than truncating.
                FlowChips(items: report.wins.map(\.label))
            }
            if !report.depthBars.isEmpty {
                depthStrip
            }
            if let hold = report.hold {
                holdStrip(hold)
            }
        }
    }

    /// A Pro review for a free user: the grade and what went well are
    /// shown as they are — only the correction is held back, under one
    /// clear line saying it is there.
    private var lockedBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !report.wins.isEmpty {
                FlowChips(items: report.wins.map(\.label))
            }
            Button { onUnlock?() } label: {
                HStack(spacing: 10) {
                    Text("🎯")
                    VStack(alignment: .leading, spacing: 1) {
                        Text(L("One thing to fix next time"))
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.primary)
                        Text(L("See your coach's tip"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    ProBadge()
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
                .frame(maxWidth: .infinity)
                .background(Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 16))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("Coach tip, locked. Unlock with Pro."))
        }
    }

    /// One bar per rep; taller = deeper, scaled to the session's own range
    /// so the *shape* of the set is what reads (fade, wobble, steady).
    private var depthStrip: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(Array(report.depthBars.enumerated()), id: \.offset) { _, height in
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(report.exercise.gradient)
                        .frame(height: 40 * height)
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 40, alignment: .bottom)
            .accessibilityLabel(L("Depth by rep"))
            HStack {
                Text(L("Depth by rep")).font(.caption2).foregroundStyle(.tertiary)
                Spacer()
                Text(L("Rep %d", report.repCount)).font(.caption2).foregroundStyle(.tertiary)
            }
        }
    }

    /// A hold as its stretches: one block per unbroken hold, sized by length.
    private func holdStrip(_ hold: HoldForm) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            GeometryReader { geo in
                let total = max(1, hold.segments.reduce(0, +))
                let gaps = CGFloat(max(0, hold.segments.count - 1)) * 4
                HStack(spacing: 4) {
                    ForEach(Array(hold.segments.enumerated()), id: \.offset) { _, seconds in
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(report.exercise.gradient)
                            .frame(width: max(6, (geo.size.width - gaps) * seconds / total))
                            .overlay(Text("\(Int(seconds.rounded()))s")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.white)
                                .minimumScaleFactor(0.5)
                                .lineLimit(1)
                                .padding(.horizontal, 2))
                    }
                }
            }
            .frame(height: 22)
            Text(hold.breaks == 0 ? L("One unbroken hold")
                                  : L("%d holds · longest %d sec", hold.segments.count, Int(hold.longest.rounded())))
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
    }

    /// Tint follows the grade word exactly (see `FormReport.gradeLevel`).
    static func scoreTint(_ score: Int) -> Color {
        switch FormReport.gradeLevel(for: score) {
        case 2: return .green
        case 1: return Theme.accent
        default: return .orange
        }
    }

    /// One formatter per language, built on first use (formatters are
    /// expensive to create and this runs on every card render).
    private static var relativeFormatters: [AppLanguage: RelativeDateTimeFormatter] = [:]

    static func relative(_ date: Date) -> String {
        let language = AppLanguage.current
        let f: RelativeDateTimeFormatter
        if let cached = relativeFormatters[language] {
            f = cached
        } else {
            f = RelativeDateTimeFormatter()
            f.unitsStyle = .short
            f.locale = language.locale
            relativeFormatters[language] = f
        }
        return f.localizedString(for: date, relativeTo: Date())
    }
}

/// Green "what went well" chips that wrap.
struct FlowChips: View {
    let items: [String]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { chips }
            VStack(alignment: .leading, spacing: 6) { chips }
        }
    }

    @ViewBuilder
    private var chips: some View {
        ForEach(items, id: \.self) { item in
            Label(item, systemImage: "checkmark.circle.fill")
                .font(.caption.weight(.bold))
                .foregroundStyle(.green)
                .padding(.horizontal, 9).padding(.vertical, 5)
                .background(Color.green.opacity(0.13), in: Capsule())
                .lineLimit(1)
        }
    }
}

#Preview {
    ScrollView {
        VStack(spacing: 12) {
            CoachReportCard(report: FormReport(date: Date(), exercise: .squat, reps: [], score: 82,
                                               tip: .goDeeper, wins: [.controlled, .evenDepth]))
            CoachReportCard(report: FormReport(date: Date(), exercise: .plank, reps: [],
                                               hold: HoldForm(total: 45, segments: [20, 15, 10], sagSeconds: 12, pikeSeconds: 0),
                                               score: 71, tip: .hipsSagging), locked: true)
        }
        .padding()
    }
}
