import SwiftUI

/// Form feedback UI (Milestone 12).
///
/// `FormTile` is the third glance tile on the alarm list: 2–4 words naming
/// the one thing to work on from the last session. `FormReportSection` is
/// the fuller breakdown on the Stats screen. Both are Pro only — Stats is
/// already gated as a whole; the tile blurs and routes to the paywall.
///
/// Everything shown comes from `FormReport`, which only compares reps within
/// one session (same phone, same spot), because the head-on camera can't
/// judge absolute depth or back position honestly.
struct FormTile: View {
    @EnvironmentObject private var stats: StatsStore
    @EnvironmentObject private var storeManager: StoreManager

    /// Free user tapped the locked tile.
    var onUnlock: () -> Void

    private var locked: Bool { storeManager.isFormFeedbackLocked }
    private var report: FormReport? { stats.lastFormReport }

    var body: some View {
        Group {
            if locked {
                Button(action: onUnlock) { lockedBody }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L("Form check, locked. Unlock with Pro."))
            } else {
                tile(value: report?.tip.shortLabel ?? L("Do pushups to get feedback"))
                .accessibilityLabel(L("Form check") + ": " + (report?.tip.shortLabel ?? L("no session yet")))
            }
        }
    }

    /// The blurred sample stays underneath as a teaser; a clear overlay on
    /// top says what's behind it and how to get it. The whole tile is the
    /// button, and the "Get Pro" capsule makes that obvious.
    private var lockedBody: some View {
        tile(value: L("Same depth every rep"))
            .blur(radius: 5)
            .accessibilityHidden(true)
            .overlay {
                // A light frosted wash over the whole tile keeps the blurred
                // teaser faintly visible while the centered text stays crisp.
                HStack(spacing: 8) {
                    Image(systemName: "lock.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                    Text(L("Coach feedback ready"))
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Text(L("Get Pro"))
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Theme.gradient, in: Capsule())
                }
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.thinMaterial.opacity(0.7),
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
    }


    /// Same shape as the two motivation tiles above it: the coach's energy
    /// orb as the icon, then the feedback in the bold value style.
    private func tile(value: String) -> some View {
        HStack(spacing: 8) {
            EnergyOrbView(size: 20)
                .frame(width: 30, height: 30)
            Text(value)
                .font(.title2.weight(.bold))
                .foregroundStyle(coachGradient)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity)
        // Match the two tiles above: their content is a title2 number over a
        // caption label; this reserves the same height.
        .frame(minHeight: 44)
        .padding(12)
        .glassCard(cornerRadius: 16)
    }
}

// MARK: - Stats page section

/// Compact breakdown of the last session: score, the tip, a per-rep depth
/// strip (3+ reps), and the numbers behind it.
struct FormReportSection: View {
    @EnvironmentObject private var stats: StatsStore

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("Last session form")).techLabel()
            if let report = stats.lastFormReport {
                content(report)
            } else {
                Text(L("Finish an alarm to get feedback on depth, tempo, and balance."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .glassCard(cornerRadius: 18)
    }

    private func content(_ report: FormReport) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(report.grade)
                    .font(.system(.title2, weight: .bold))
                    .tracking(-0.5)
                    .foregroundStyle(report.score.map(Self.scoreTint) ?? .primary)
                Spacer()
                Text(L("%d reps", report.repCount) + " · " + Self.relative(report.date))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            HStack(alignment: .top, spacing: 8) {
                EnergyOrbView(size: 16)
                    .frame(width: 24, height: 24)
                Text(report.tip.message)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(coachGradient)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if report.repCount >= FormAnalyzer.minRepsForDepth {
                depthStrip(report)
            }
        }
    }

    /// One bar per rep; taller = deeper, scaled to the session's own range
    /// so the *shape* of the set is what reads (fade, wobble, steady).
    private func depthStrip(_ report: FormReport) -> some View {
        let bottoms = report.reps.map(\.bottomAngle)
        let deepest = bottoms.min() ?? 0
        let span = max(8, (bottoms.max() ?? 0) - deepest)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(report.reps) { rep in
                    let depth = 0.35 + 0.65 * (1 - (rep.bottomAngle - deepest) / span)
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(Theme.gradient)
                        .frame(height: 40 * depth)
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 40)
            .accessibilityLabel(L("Depth by rep"))
            HStack {
                Text(L("Depth by rep")).font(.caption2).foregroundStyle(.tertiary)
                Spacer()
                Text(L("Rep %d", report.repCount)).font(.caption2).foregroundStyle(.tertiary)
            }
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

#Preview("Tile") {
    VStack(spacing: 12) {
        FormTile(onUnlock: {})
    }
    .padding()
    .environmentObject(StatsStore())
    .environmentObject(StoreManager.shared)
    .background(AppBackdrop())
}
