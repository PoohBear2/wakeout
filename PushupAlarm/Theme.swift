import SwiftUI
import UIKit

/// Wakeout's shared design system — bubbly, bright, uncluttered.
///
/// One pink→violet brand gradient (the app icon's), big rounded "bubble" cards with soft
/// shadows, emoji and candy-coloured icon chips, heavy rounded numbers.
/// Each exercise has its own colour (`Exercise.tint`); the AI Coach keeps
/// its cyan "energy" orb.
enum Theme {
    /// The cool end of the brand gradient: the app icon's violet (#8F6BFF).
    /// (Named for the indigo it replaced; used for tints, shadows and edges.)
    static let indigo = Color(red: 0.561, green: 0.420, blue: 1.0)
    /// Violet — the warm end of the brand gradient.
    static let violet = Color(red: 0.65, green: 0.50, blue: 0.97)
    /// The single flat accent used app-wide.
    static let accent = Color(red: 0.56, green: 0.47, blue: 0.96)
    /// Form quality on the calendar, light → dark: Improving, Good, Amazing.
    /// Green sits opposite the purple heatmap on the wheel and reads as
    /// "quality" without competing with it.
    static let formShades: [Color] = [
        Color(red: 0.62, green: 0.93, blue: 0.75),   // mint — Improving
        Color(red: 0.20, green: 0.75, blue: 0.48),   // green — Good
        Color(red: 0.02, green: 0.42, blue: 0.27),   // emerald — Amazing
    ]

    /// Hot pink — the warm start of the brand gradient. Same two stops as
    /// the app icon and the Classic look (`Season.classic`).
    static let pink = Color(red: 1.0, green: 0.302, blue: 0.553)        // #FF4D8D
    static let brandViolet = Color(red: 0.561, green: 0.420, blue: 1.0) // #8F6BFF

    /// Primary brand gradient — buttons, selected states, hero icons.
    static let gradient = LinearGradient(
        colors: [pink, brandViolet],
        startPoint: .topLeading, endPoint: .bottomTrailing)

    /// The "deal" colours — savings stamps and the savings line on the
    /// paywall. Deliberately NOT the brand gradient: hot orange→red so a
    /// discount jumps out of the pink/violet around it.
    static let dealGradient = LinearGradient(
        colors: [Color(red: 1.0, green: 0.60, blue: 0.0), Color(red: 1.0, green: 0.22, blue: 0.27)],
        startPoint: .topLeading, endPoint: .bottomTrailing)
    static let dealShadow = Color(red: 0.93, green: 0.25, blue: 0.15)

    /// Hairline edge for glass cards.
    static let edge = LinearGradient(
        colors: [violet.opacity(0.40), indigo.opacity(0.10)],
        startPoint: .topLeading, endPoint: .bottomTrailing)
}

/// The AI Coach's own cyan "energy" palette — the orb, its chat bubbles, and
/// the coach's feedback text on the alarm list all draw from here.
enum CoachTheme {
    static let cyan    = Color(red: 0.25, green: 0.90, blue: 1.00)
    static let violet  = Color(red: 0.58, green: 0.36, blue: 1.00)
    static let magenta = Color(red: 0.98, green: 0.40, blue: 0.80)

    static let gradient = LinearGradient(
        colors: [cyan, violet, magenta],
        startPoint: .leading, endPoint: .trailing)
}

// MARK: - Backdrop

/// Clean system background with a faint aurora at the top.
/// Near-white in light mode, near-black in dark mode. The tint defaults to
/// the app's indigo; the AI Coach passes its cyan.
struct AppBackdrop: View {
    var tint: Color = Theme.indigo
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Color(.systemBackground)
            .overlay(RadialGradient(
                colors: [tint.opacity(scheme == .dark ? 0.16 : 0.06), .clear],
                center: .top, startRadius: 0, endRadius: 460))
            .ignoresSafeArea()
    }
}

// MARK: - Components

/// The app logo with the wordmark — used on the celebration screen and the
/// share card (one definition, two sizes).
struct BrandHeader: View {
    var logoSize: CGFloat = 36
    var font: Font = .title3.weight(.bold)

    var body: some View {
        HStack(spacing: logoSize * 0.28) {
            Image("AppLogo")
                .resizable()
                .scaledToFit()
                .frame(width: logoSize, height: logoSize)
                .clipShape(RoundedRectangle(cornerRadius: logoSize * 0.24, style: .continuous))
                // The icon shares the brand gradient it usually sits on: a
                // light rim keeps the tile from melting into the ground.
                .overlay(RoundedRectangle(cornerRadius: logoSize * 0.24, style: .continuous)
                    .strokeBorder(.white.opacity(0.45), lineWidth: max(1, logoSize * 0.035)))
            Text("Wakeout")
                .font(font)
        }
        .foregroundStyle(.white)
    }
}

/// Icon over a big number over a small caps label, on a dark/brand ground.
/// Shared by the celebration screen and the share card.
struct BigMetric: View {
    let value: String
    let label: String
    let icon: String
    var numberSize: CGFloat = 34

    var body: some View {
        VStack(spacing: numberSize * 0.14) {
            Image(systemName: icon)
                .font(numberSize > 36 ? Font.title2 : Font.body)
                .foregroundStyle(.white.opacity(0.9))
            Text(value)
                .font(.system(size: numberSize, weight: .bold))
                .monospacedDigit()
                .tracking(-0.5)
                .foregroundStyle(.white)
            Text(label)
                .font(.caption2.weight(.semibold))
                .textCase(.uppercase)
                .tracking(1.1)
                .foregroundStyle(.white.opacity(0.8))
        }
    }
}

/// Small squircle chip holding an SF Symbol in the brand gradient —
/// the app's one consistent icon treatment.
struct IconChip: View {
    let systemName: String
    var size: CGFloat = 34

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: size * 0.42, weight: .semibold))
            .foregroundStyle(Theme.gradient)
            .frame(width: size, height: size)
            .background(Theme.accent.opacity(0.12),
                        in: RoundedRectangle(cornerRadius: size * 0.30, style: .continuous))
    }
}

/// Gradient-filled primary CTA with a soft glow and press feedback.
struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(Theme.gradient,
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .shadow(color: Theme.indigo.opacity(configuration.isPressed ? 0.15 : 0.35),
                    radius: 10, y: 4)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

extension View {
    /// Frosted-glass card: material fill, continuous corners, hairline edge.
    func glassCard(cornerRadius: CGFloat = 18) -> some View {
        self
            .background(.ultraThinMaterial,
                        in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Theme.edge, lineWidth: 1))
    }

    /// Uppercase, letter-spaced micro-label — the "technical" overline type.
    func techLabel() -> some View {
        self
            .font(.caption2.weight(.semibold))
            .textCase(.uppercase)
            .tracking(1.1)
            .foregroundStyle(.secondary)
    }
}

// MARK: - Bubbly (seasonal) components

/// Solid, rounded, softly-shadowed card — the "bubbly" surface used on the
/// home screen, the editor and the sound picker. Reads well over the
/// animated seasonal wallpaper where frosted glass gets muddy.
struct BubbleCard: ViewModifier {
    var cornerRadius: CGFloat = 24
    var padding: CGFloat = 16
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(scheme == .dark ? Color.white.opacity(0.08) : Color.white.opacity(0.82))
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.white.opacity(scheme == .dark ? 0.10 : 0.9), lineWidth: 1)
            )
            .shadow(color: .black.opacity(scheme == .dark ? 0.35 : 0.08), radius: 16, y: 6)
    }
}

extension View {
    func bubbleCard(cornerRadius: CGFloat = 24, padding: CGFloat = 16) -> some View {
        modifier(BubbleCard(cornerRadius: cornerRadius, padding: padding))
    }
}

/// Big pill CTA in the season's gradient with a springy press.
struct BubbleButtonStyle: ButtonStyle {
    var season: Season = .current
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(compact ? .subheadline.weight(.bold) : .headline.weight(.bold))
            .foregroundStyle(.white)
            .frame(maxWidth: compact ? nil : .infinity)
            .padding(.vertical, compact ? 10 : 17)
            .padding(.horizontal, compact ? 18 : 20)
            .background(season.gradient, in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.25), lineWidth: 1))
            .shadow(color: season.accent.opacity(configuration.isPressed ? 0.2 : 0.45), radius: 14, y: 6)
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

/// Emoji + label pill — the sound picker's shelf tabs and the editor's
/// quick-pick chips. Selected = season gradient; otherwise a soft bubble.
struct EmojiChip: View {
    let emoji: String
    let title: String
    var selected: Bool
    var season: Season = .current
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 6) {
            Text(emoji)
            Text(title)
                .font(.subheadline.weight(.bold))
                .lineLimit(1)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(
            Capsule().fill(selected ? AnyShapeStyle(season.gradient)
                                    : AnyShapeStyle(scheme == .dark ? Color.white.opacity(0.10) : Color.white.opacity(0.85)))
        )
        .overlay(Capsule().strokeBorder(selected ? Color.white.opacity(0.35) : Color.black.opacity(0.05), lineWidth: 1))
        .foregroundStyle(selected ? Color.white : Color.primary)
        .shadow(color: selected ? season.accent.opacity(0.35) : .black.opacity(0.05), radius: selected ? 10 : 4, y: 3)
        .scaleEffect(selected ? 1.04 : 1)
        .animation(.spring(response: 0.3, dampingFraction: 0.65), value: selected)
    }
}

/// Four little bars that bounce while a sound previews.
struct PlayingBars: View {
    var color: Color = Theme.accent

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            HStack(alignment: .bottom, spacing: 2.5) {
                ForEach(0..<4, id: \.self) { i in
                    let h = 6 + 10 * (0.5 + 0.5 * sin(t * (7 + Double(i) * 1.7) + Double(i)))
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(color)
                        .frame(width: 3, height: h)
                }
            }
            .frame(height: 16, alignment: .bottom)
        }
    }
}

// MARK: - Bubbly building blocks (tabs, settings, catalog)

/// A round, candy-coloured chip holding an emoji — the icon style for
/// settings rows and section headers.
struct EmojiIcon: View {
    let emoji: String
    var tint: Color = Theme.accent
    var size: CGFloat = 40

    var body: some View {
        Text(emoji)
            .font(.system(size: size * 0.5))
            .frame(width: size, height: size)
            .background(tint.opacity(0.16), in: RoundedRectangle(cornerRadius: size * 0.34, style: .continuous))
    }
}

/// One tappable row inside a bubble card: icon chip, title, optional
/// subtitle, optional trailing value, chevron.
struct BubbleRow<Trailing: View>: View {
    let emoji: String
    var tint: Color = Theme.accent
    let title: String
    var subtitle: String? = nil
    var showsChevron = true
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 12) {
            EmojiIcon(emoji: emoji, tint: tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            trailing()
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }
}

extension BubbleRow where Trailing == EmptyView {
    init(emoji: String, tint: Color = Theme.accent, title: String, subtitle: String? = nil,
         showsChevron: Bool = true) {
        self.init(emoji: emoji, tint: tint, title: title, subtitle: subtitle,
                  showsChevron: showsChevron, trailing: { EmptyView() })
    }
}

/// A big friendly section title: "🎯 Wake your core".
struct BubbleHeader: View {
    let emoji: String
    let title: String
    var subtitle: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(emoji) \(title)")
                .font(.title3.weight(.heavy))
                .tracking(-0.3)
            if let subtitle {
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 4)
    }
}

/// The large page title used at the top of every tab.
struct TabTitle: View {
    let title: String
    var subtitle: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.largeTitle.weight(.heavy))
                .tracking(-0.5)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
            if let subtitle {
                Text(subtitle)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A selectable pill ("Beginner", "30s", "Weekdays").
struct ChoicePill: View {
    let title: String
    let selected: Bool
    var season: Season = .current

    var body: some View {
        Text(title)
            .font(.subheadline.weight(.bold))
            .lineLimit(1)
            .minimumScaleFactor(0.55)
            .padding(.horizontal, 7)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(Capsule().fill(selected ? AnyShapeStyle(season.gradient)
                                                : AnyShapeStyle(Color.secondary.opacity(0.12))))
            .foregroundStyle(selected ? Color.white : Color.primary)
    }
}

// MARK: - Wide screens (iPad)

/// Layout numbers for screens wider than a phone. The app is one column of
/// bubbly cards; on an iPad that column is capped and centred instead of
/// stretching edge to edge, and sheets open at page size.
enum Layout {
    /// The widest a column of cards gets.
    static let column: CGFloat = 700
    /// A narrower column for forms and single-purpose screens.
    static let narrowColumn: CGFloat = 560
    static var isPad: Bool {
        #if DEBUG
        if DebugHooks.phone != nil { return false }
        #endif
        return UIDevice.current.userInterfaceIdiom == .pad
    }
}

extension View {
    /// Cap this content at a readable width and centre it. No effect on a
    /// phone, where the screen is narrower than the cap.
    func readableColumn(_ maxWidth: CGFloat = Layout.column) -> some View {
        frame(maxWidth: maxWidth).frame(maxWidth: .infinity)
    }

    /// Nothing that scrolls is sliced off at an edge: where there is more to
    /// scroll to, it fades out instead. At rest, nothing is faded.
    /// - Parameters:
    ///   - start: how long the fade is at the top (or leading side).
    ///   - end: how long it is at the bottom (or trailing side).
    ///   - tail: what a floating button takes up at the bottom: kept clear.
    ///   - reaching: the sides where the content runs on under the bars.
    func softScrollEdges(_ axis: Axis = .vertical, start: CGFloat = 36, end: CGFloat = 36, tail: CGFloat = 0,
                         reaching: Edge.Set = []) -> some View {
        modifier(SoftScrollEdges(axis: axis, start: start, end: end, tail: tail, reaching: reaching))
    }

    /// The same for a tab's page: gone below the clock, and by the time it is
    /// under the tab bar.
    func softTabEdges() -> some View {
        softScrollEdges(end: Layout.isPad ? 40 : 60, tail: Layout.isPad ? 0 : 32, reaching: .bottom)
    }

    /// A page made for a phone, made bigger to fill an iPad instead of
    /// sitting small in the middle of it: text, pictures and buttons alike.
    /// Never tighter than a phone; no effect on one. Backgrounds go outside.
    func fillsPad(most: CGFloat = 1.5) -> some View {
        modifier(FillsPad(most: most))
    }

    /// A sheet that holds a whole screen (editor, paywall, exercise detail):
    /// page-sized on iPad instead of the small default form. No effect on a
    /// phone.
    func pageSheet() -> some View {
        presentationSizing(.page)
    }
}

/// See `fillsPad`.
private struct FillsPad: ViewModifier {
    let most: CGFloat
    /// The room the page keeps, in its own points.
    private static let room = CGSize(width: 600, height: 820)
    @Environment(\.displayScale) private var pixels

    func body(content: Content) -> some View {
        if Layout.isPad {
            GeometryReader { g in
                let k = max(1, min(most, g.size.width / Self.room.width, g.size.height / Self.room.height))
                content
                    // Drawn at the size it is shown at: enlarged, not blurred.
                    .environment(\.displayScale, pixels * k)
                    .frame(width: g.size.width / k, height: g.size.height / k)
                    .scaleEffect(k, anchor: .topLeading)
                    .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
            }
        } else {
            content
        }
    }
}

/// See `softScrollEdges`.
private struct SoftScrollEdges: ViewModifier {
    let axis: Axis
    let start: CGFloat
    let end: CGFloat
    let tail: CGFloat
    let reaching: Edge.Set
    /// Whether there is anything to scroll to on either side.
    @State private var before = false
    /// (Until the first measurement arrives, assume there is more below.)
    @State private var after = true

    private struct More: Equatable { var before: Bool, after: Bool }

    func body(content: Content) -> some View {
        content
            .scrollClipDisabled(axis == .horizontal)   // glows stay whole
            .scrollEdgeEffectHidden(true, for: .all)   // this one does that job, without a line
            .onScrollGeometryChange(for: More.self) { g in
                axis == .horizontal
                    ? More(before: g.contentOffset.x + g.contentInsets.leading > 2,
                           after: g.contentOffset.x + g.containerSize.width < g.contentSize.width + g.contentInsets.trailing - 2)
                    : More(before: g.contentOffset.y + g.contentInsets.top > 2,
                           after: g.contentOffset.y + g.containerSize.height < g.contentSize.height + g.contentInsets.bottom - 2)
            } action: { _, more in
                withAnimation(.easeOut(duration: 0.2)) { before = more.before; after = more.after }
            }
            .mask {
                Group {
                    if axis == .horizontal {
                        HStack(spacing: 0) {
                            fade(before, from: .leading, to: .trailing).frame(width: start)
                            Color.black
                            fade(after, from: .trailing, to: .leading).frame(width: end)
                        }
                        .padding(.vertical, -24)
                    } else {
                        VStack(spacing: 0) {
                            fade(before, from: .top, to: .bottom).frame(height: start)
                            Color.black
                            fade(after, from: .bottom, to: .top).frame(height: end)
                            Color.black.opacity(after ? 0 : 1).frame(height: tail)
                        }
                    }
                }
                .ignoresSafeArea(.container, edges: reaching)
            }
    }

    private func fade(_ on: Bool, from: UnitPoint, to: UnitPoint) -> some View {
        LinearGradient(colors: [.black.opacity(on ? 0 : 1), .black], startPoint: from, endPoint: to)
    }
}
