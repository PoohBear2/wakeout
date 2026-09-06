import SwiftUI

/// Wakeout's shared design system — sharp, technical, minimal.
///
/// One electric indigo→violet accent (lifted from the brand's celebration
/// screen and share card), glassy cards with hairline gradient edges,
/// uppercase tracked micro-labels, and monospaced digits for every number.
/// The AI Coach keeps its own cyan "energy" identity, independent of this.
enum Theme {
    /// Electric indigo — the cool end of the brand gradient.
    static let indigo = Color(red: 0.46, green: 0.43, blue: 0.94)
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

    /// Primary brand gradient — buttons, selected states, hero icons.
    static let gradient = LinearGradient(
        colors: [indigo, violet],
        startPoint: .topLeading, endPoint: .bottomTrailing)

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
