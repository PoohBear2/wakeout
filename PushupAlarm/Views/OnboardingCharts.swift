import SwiftUI

// What the alarm changes, drawn from the user's own answers while they give
// them. Every number here is their input multiplied out (days × 52 weeks,
// snoozes × 9 minutes, reps × mornings): nothing is a claim about anyone else.

/// Pops up a number when it changes and says what it counts.
struct BigSum: View {
    let number: String
    let caption: String
    var value: Double = 0
    var size: CGFloat = 40

    var body: some View {
        VStack(spacing: 1) {
            Text(number)
                .font(.system(size: size, weight: .heavy, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Theme.gradient)
                .contentTransition(.numericText(value: value))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            Text(caption)
                .font(.subheadline.weight(.bold))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// The first hour of the day, twice: with a normal alarm and the snoozes
/// they told us about, and with this one.
struct FirstHourChart: View {
    let wake: Date
    let snoozes: OnboardingQuiz.Snoozes

    private var lost: Int { min(60, snoozes.rawValue * OnboardingQuiz.snoozeMinutes) }

    private func clock(_ minutes: Int) -> String {
        let c = Calendar.current.dateComponents([.hour, .minute], from: wake)
        let total = (c.hour ?? 7) * 60 + (c.minute ?? 0) + minutes
        return Alarm(hour: (total / 60) % 24, minute: total % 60).displayTime
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("Your first hour"))
                .font(.headline.weight(.heavy))
            if lost > 0 {
                row(name: L("A normal alarm"), up: clock(lost), lost: lost, caption: L("%d min gone to snooze", lost))
            }
            row(name: "Wakeout", up: clock(0), lost: 0, caption: L("All 60 minutes are yours"))
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: wake)
        .frame(maxWidth: 420)
        .bubbleCard(cornerRadius: 26, padding: 16)
    }

    private func row(name: String, up: String, lost: Int, caption: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(name)
                    .foregroundStyle(lost > 0 ? AnyShapeStyle(Color.secondary) : AnyShapeStyle(Theme.gradient))
                Spacer(minLength: 6)
                Text(L("Up at %@", up))
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
            .font(.subheadline.weight(.heavy))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            GeometryReader { geo in
                let gone = geo.size.width * CGFloat(lost) / 60
                HStack(spacing: lost > 0 ? 3 : 0) {
                    if lost > 0 {
                        Capsule().fill(Color(red: 0.96, green: 0.36, blue: 0.40))
                            .overlay { Text("💤").font(.system(size: 12)).opacity(gone > 26 ? 1 : 0) }
                            .frame(width: max(8, gone - 3))
                    }
                    Capsule().fill(lost > 0 ? AnyShapeStyle(Color.secondary.opacity(0.28)) : AnyShapeStyle(Theme.gradient))
                        .overlay { if lost == 0 { Text("☀️").font(.system(size: 12)) } }
                }
            }
            .frame(height: 20)
            Text(caption)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A year of mornings, one square each: the days they pick light up.
struct YearOfMornings: View {
    let days: Set<Weekday>

    private var mornings: Int { days.count * 52 }

    var body: some View {
        VStack(spacing: 14) {
            Canvas { context, size in
                let step = size.width / 52, side = step * 0.78, tall = min(step * 1.9, size.height / 7)
                let colours = Gradient(colors: [Theme.pink, Theme.brandViolet])
                for (row, day) in Weekday.allCases.enumerated() {
                    var squares = Path()
                    for week in 0..<52 {
                        squares.addRoundedRect(in: CGRect(x: CGFloat(week) * step, y: CGFloat(row) * tall, width: side, height: tall * 0.8),
                                               cornerSize: CGSize(width: side * 0.35, height: side * 0.35))
                    }
                    context.fill(squares, with: days.contains(day)
                                 ? .linearGradient(colours, startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0))
                                 : .color(.secondary.opacity(0.16)))
                }
            }
            .frame(height: 84)
            .accessibilityHidden(true)
            BigSum(number: "\(mornings)", caption: L("mornings a year, up on the first alarm"), value: Double(mornings))
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: mornings)
        .frame(maxWidth: 420)
        .bubbleCard(cornerRadius: 26, padding: 18)
    }
}

/// Hours in bed on snooze, piling up over a year with a normal alarm; flat
/// on the floor with this one, where Wakey stands.
struct SnoozeGraph: View {
    let hours: Int
    /// 0 … 1: how much of the year is drawn.
    let drawn: Double

    private static let months: (first: String, last: String) = {
        let f = DateFormatter()
        f.locale = AppLanguage.current.locale
        let all = f.shortStandaloneMonthSymbols ?? ["Jan", "Dec"]
        return (all.first ?? "", all.last ?? "")
    }()

    /// The climb: a small step up every month.
    private struct Climb: Shape {
        var closed = false
        func path(in r: CGRect) -> Path {
            var p = Path()
            p.move(to: CGPoint(x: r.minX, y: r.maxY))
            for m in 1...12 {
                let from = CGPoint(x: r.minX + r.width * CGFloat(m - 1) / 12, y: r.maxY - r.height * CGFloat(m - 1) / 12)
                let to = CGPoint(x: r.minX + r.width * CGFloat(m) / 12, y: r.maxY - r.height * CGFloat(m) / 12)
                p.addCurve(to: to, control1: CGPoint(x: from.x + r.width / 26, y: from.y), control2: CGPoint(x: to.x - r.width / 26, y: to.y))
            }
            if closed { p.addLine(to: CGPoint(x: r.maxX, y: r.maxY)); p.closeSubpath() }
            return p
        }
    }

    private let lost = Color(red: 0.96, green: 0.36, blue: 0.40)

    var body: some View {
        VStack(spacing: 6) {
            GeometryReader { geo in
                let plot = CGRect(x: 0, y: 30, width: geo.size.width - 34, height: geo.size.height - 52)
                ZStack(alignment: .topLeading) {
                    // Faint lines to read it by.
                    ForEach(0..<4) { i in
                        Rectangle().fill(Color.secondary.opacity(0.14)).frame(width: geo.size.width, height: 1)
                            .offset(y: plot.minY + plot.height * CGFloat(i) / 3)
                    }
                    Climb(closed: true)
                        .fill(LinearGradient(colors: [lost.opacity(0.34), lost.opacity(0.04)], startPoint: .top, endPoint: .bottom))
                        .frame(width: plot.width, height: plot.height)
                        .mask(alignment: .leading) { Rectangle().frame(width: plot.width * drawn) }
                        .offset(x: plot.minX, y: plot.minY)
                    Climb()
                        .trim(from: 0, to: drawn)
                        .stroke(lost, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                        .frame(width: plot.width, height: plot.height)
                        .offset(x: plot.minX, y: plot.minY)
                    Capsule().fill(Theme.gradient)
                        .frame(width: max(5, plot.width * drawn), height: 6)
                        .offset(x: plot.minX, y: plot.maxY - 3)

                    label(L("A normal alarm"), AnyShapeStyle(lost))
                        .offset(x: 2, y: plot.minY + 6)
                    label("Wakeout", AnyShapeStyle(Theme.gradient))
                        .offset(x: 2, y: plot.maxY - 28)
                        .opacity(drawn > 0.4 ? 1 : 0)
                    Mascot(mood: .cheer, size: 58)
                        .position(x: plot.maxX + 4, y: plot.maxY - 24)
                        .opacity(drawn > 0.95 ? 1 : 0)
                        .scaleEffect(drawn > 0.95 ? 1 : 0.6, anchor: .bottomTrailing)
                    Text(L("%d hours", hours))
                        .font(.caption.weight(.heavy))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .background(lost, in: Capsule())
                        .fixedSize()
                        .position(x: plot.maxX - 14, y: plot.minY - 17)
                        .opacity(drawn > 0.95 ? 1 : 0)
                }
            }
            HStack {
                Text(Self.months.first)
                Spacer()
                Text(Self.months.last)
            }
            .font(.caption2.weight(.bold))
            .foregroundStyle(.secondary)
            .padding(.trailing, 34)
        }
        .accessibilityHidden(true)   // the sum above it says the same
    }

    private func label(_ text: String, _ style: AnyShapeStyle) -> some View {
        Text(text)
            .font(.caption.weight(.heavy))
            .foregroundStyle(style)
            .lineLimit(1)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(Color(.systemBackground).opacity(0.75), in: Capsule())
    }
}

/// What the amount they chose adds up to: twelve months of bars, growing.
struct YearTotalChart: View {
    let exercise: Exercise
    let amount: Int
    let mornings: Int
    /// Without the bars where there is no room for them.
    var bars = true

    private var total: Int { amount * mornings }

    private var sum: (number: String, caption: String) {
        if exercise == .flight { return ("\(mornings)", L("mornings a year start with a game, not a snooze")) }
        if exercise.kind == .hold {
            return (total >= 7200 ? L("%d hours", total / 3600) : Exercise.durationText(total / 60 * 60), L("in one year"))
        }
        return (total.formatted(.number.locale(AppLanguage.current.locale)) + " " + exercise.noun, L("in one year"))
    }

    var body: some View {
        VStack(spacing: 12) {
            BigSum(number: sum.number, caption: sum.caption, value: Double(total), size: 32)
            if bars {
                HStack(alignment: .bottom, spacing: 5) {
                    ForEach(1...12, id: \.self) { month in
                        // The tallest is a year at the most they could pick; a
                        // floor keeps small amounts from vanishing.
                        let most = Double(max(1, exercise.defaultAmount(for: .advanced) * 364))
                        let k = 0.35 + 0.65 * min(1, Double(total) / most)
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(Theme.gradient)
                            .opacity(0.45 + 0.55 * Double(month) / 12)
                            .frame(height: 6 + 54 * k * Double(month) / 12)
                    }
                }
                .frame(height: 60, alignment: .bottom)
                .accessibilityHidden(true)
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.75), value: total)
        .frame(maxWidth: 420)
        .bubbleCard(cornerRadius: 26, padding: 16)
    }
}
