import SwiftUI

/// The animated seasonal wallpaper: a soft colour wash with snow, petals,
/// leaves, hearts, eggs, bubbles, fireworks, ghosts and bats, or sky
/// lanterns rising over it, depending on `Season`.
///
/// Everything is drawn — no emoji — and everything moves. It is a wallpaper:
/// opacities stay well under full so text and cards always win. Pure
/// function of time (no per-frame state), so a `TimelineView` + `Canvas`
/// renders it cheaply. Honors Reduce Motion by freezing the scene.
struct SeasonalBackdrop: View {
    var season: Season = .current
    /// Fewer, fainter particles for busy screens (the editor, the picker).
    var subtle: Bool = false
    /// Particles only, no colour wash — for layering over a camera feed.
    var transparent: Bool = false
    /// Particles only, drawn IN FRONT of the app's own screens (a few flakes
    /// drifting over the cards), in ink that reads on the current scheme.
    var overlay: Bool = false

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Set while a full-screen cover hides this view: the particles stop
    /// ticking instead of animating, unseen, behind the alarm.
    @Environment(\.seasonalPaused) private var paused

    var body: some View {
        ZStack {
            if !transparent && !overlay {
                LinearGradient(colors: season.backdropColors(dark: scheme == .dark),
                               startPoint: .top, endPoint: .bottom)
                RadialGradient(colors: [season.accent.opacity(scheme == .dark ? 0.22 : 0.18), .clear],
                               center: .top, startRadius: 0, endRadius: 520)
            }
            if season.particles == .none {
                // The classic look: just the wash. No canvas, no timeline.
                EmptyView()
            } else if reduceMotion {
                particleCanvas(time: 0)
            } else {
                // Over the camera feed (transparent mode) run lighter: 20 fps
                // and fewer particles, so the pose detector keeps every cycle.
                TimelineView(.animation(minimumInterval: transparent ? 1.0 / 20 : 1.0 / 30,
                                        paused: paused)) { timeline in
                    particleCanvas(time: timeline.date.timeIntervalSinceReferenceDate)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)   // fill whatever frame hosts it
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    private func particleCanvas(time: TimeInterval) -> some View {
        Canvas(rendersAsynchronously: true) { ctx, size in
            let field = ParticleField(style: season.particles,
                                      count: overlay ? 10 : transparent ? 12 : (subtle ? 26 : 38),
                                      colors: season.accentColors,
                                      dark: scheme == .dark || transparent,
                                      alpha: overlay ? 0.6 : (subtle ? 0.75 : 0.95))
            field.draw(in: &ctx, size: size, time: time)
        }
    }
}

private struct SeasonalPausedKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// True while the seasonal particles should hold still (see `SeasonalBackdrop`).
    var seasonalPaused: Bool {
        get { self[SeasonalPausedKey.self] }
        set { self[SeasonalPausedKey.self] = newValue }
    }
}

// MARK: - Particle field

/// A deterministic particle system. Particle `i` gets its own lane, speed,
/// size and sway from a hash of `i`, and its position at time `t` is
/// computed directly — nothing is stored between frames.
struct ParticleField {
    let style: ParticleStyle
    let count: Int
    let colors: [Color]
    let dark: Bool
    let alpha: Double

    /// Cheap stable pseudo-random in 0..<1 for (index, salt).
    private func rnd(_ i: Int, _ salt: Int) -> Double {
        var x = UInt64(truncatingIfNeeded: i &* 374761393 &+ salt &* 668265263)
        x = (x ^ (x >> 13)) &* 1274126177
        x ^= x >> 16
        return Double(x & 0xFFFFFF) / Double(0x1000000)
    }

    func draw(in ctx: inout GraphicsContext, size: CGSize, time t: TimeInterval) {
        switch style {
        case .none:      break
        case .snow:      drawFalling(&ctx, size, t, kind: .snow,  speed: 14...34, sizes: 2.5...8,  sway: 14)
        case .petals:    drawFalling(&ctx, size, t, kind: .petal, speed: 16...34, sizes: 5...10,   sway: 28)
        case .leaves:    drawFalling(&ctx, size, t, kind: .leaf,  speed: 18...40, sizes: 8...15,   sway: 34)
        case .eggs:      drawFalling(&ctx, size, t, kind: .egg,   speed: 10...22, sizes: 7...12,   sway: 16)
        case .hearts:    drawRising(&ctx, size, t)
        case .lanterns:  drawLanterns(&ctx, size, t)
        case .bubbles:   drawBubbles(&ctx, size, t)
        case .spooky:    drawSpooky(&ctx, size, t)
        case .fireworks: drawFireworks(&ctx, size, t)
        }
    }

    private enum FallingKind { case snow, petal, leaf, egg }

    // MARK: Falling things (snow, petals, leaves, eggs)

    private func drawFalling(_ ctx: inout GraphicsContext, _ size: CGSize, _ t: TimeInterval,
                             kind: FallingKind, speed: ClosedRange<Double>,
                             sizes: ClosedRange<Double>, sway: Double) {
        for i in 0..<count {
            let s = sizes.lowerBound + rnd(i, 1) * (sizes.upperBound - sizes.lowerBound)
            let v = speed.lowerBound + rnd(i, 2) * (speed.upperBound - speed.lowerBound)
            let span = size.height + s * 4
            let y = (rnd(i, 3) * span + t * v).truncatingRemainder(dividingBy: span) - s * 2
            let phase = rnd(i, 4) * .pi * 2
            let x = rnd(i, 5) * size.width + sin(t * (0.6 + rnd(i, 6) * 0.5) + phase) * sway
            let depth = 0.35 + rnd(i, 7) * 0.65
            let a = alpha * depth
            let spin = t * (0.3 + rnd(i, 9) * 0.6) * (rnd(i, 10) > 0.5 ? 1 : -1) + phase

            var local = ctx
            local.translateBy(x: x, y: y)
            switch kind {
            case .snow:
                local.rotate(by: .radians(spin * 0.5))
                drawSnowflake(&local, radius: s * 1.9, alpha: a * 0.9)
            case .petal:
                local.rotate(by: .radians(spin))
                drawPetal(&local, size: s, alpha: a, seed: i)
            case .leaf:
                local.rotate(by: .radians(spin))
                drawLeaf(&local, size: s, alpha: a, seed: i)
            case .egg:
                local.rotate(by: .radians(sin(t * 0.8 + phase) * 0.35))
                drawEgg(&local, size: s, alpha: a, seed: i)
            }
        }
    }

    private func drawSnowflake(_ ctx: inout GraphicsContext, radius r: Double, alpha a: Double) {
        // On a light backdrop a pale flake vanishes: use a clear winter
        // blue there, white on dark.
        let ink = dark ? Color.white : Color(hex: 0x4E9BF0)
        ctx.fill(Path(ellipseIn: CGRect(x: -r, y: -r, width: r * 2, height: r * 2)),
                 with: .color((dark ? Color.white : Color(hex: 0x9CCBFF)).opacity(a * (dark ? 0.10 : 0.22))))
        let detailed = r > 7
        ctx.stroke(Self.snowflake(radius: r, branches: detailed ? 2 : 1), with: .color(ink.opacity(a)),
                   style: StrokeStyle(lineWidth: max(1.1, r * 0.16), lineCap: .round, lineJoin: .round))
        if detailed {
            ctx.fill(Path(ellipseIn: CGRect(x: -r * 0.12, y: -r * 0.12, width: r * 0.24, height: r * 0.24)),
                     with: .color(ink.opacity(a)))
        }
    }

    /// Six arms from the centre, each with `branches` pairs of short
    /// side-twigs angled 60° off the arm — the classic dendrite shape.
    static func snowflake(radius r: CGFloat, branches: Int) -> Path {
        var p = Path()
        for k in 0..<6 {
            let ang = CGFloat(k) * .pi / 3
            let dir = CGPoint(x: cos(ang), y: sin(ang))
            p.move(to: .zero)
            p.addLine(to: CGPoint(x: dir.x * r, y: dir.y * r))
            for b in 1...max(1, branches) {
                let along = r * (branches == 1 ? 0.55 : (b == 1 ? 0.42 : 0.72))
                let len = r * (branches == 1 ? 0.30 : (b == 1 ? 0.34 : 0.22))
                let base = CGPoint(x: dir.x * along, y: dir.y * along)
                for side in [-1.0, 1.0] {
                    let ta = ang + CGFloat(side) * .pi / 3
                    p.move(to: base)
                    p.addLine(to: CGPoint(x: base.x + cos(ta) * len, y: base.y + sin(ta) * len))
                }
            }
        }
        return p
    }

    /// A cherry-blossom petal: teardrop with a notch at the tip.
    private func drawPetal(_ ctx: inout GraphicsContext, size s: Double, alpha a: Double, seed: Int) {
        var p = Path()
        p.move(to: CGPoint(x: 0, y: s))
        p.addQuadCurve(to: CGPoint(x: -s * 0.15, y: -s * 0.9), control: CGPoint(x: -s * 1.1, y: 0))
        p.addQuadCurve(to: CGPoint(x: 0, y: -s * 0.6), control: CGPoint(x: -s * 0.05, y: -s * 0.75))
        p.addQuadCurve(to: CGPoint(x: s * 0.15, y: -s * 0.9), control: CGPoint(x: s * 0.05, y: -s * 0.75))
        p.addQuadCurve(to: CGPoint(x: 0, y: s), control: CGPoint(x: s * 1.1, y: 0))
        let tints = [Color(hex: 0xFFB7D5), Color(hex: 0xFFC9E0), Color(hex: 0xFFE1EC), Color(hex: 0xFF9ECD)]
        let tint = tints[seed % tints.count]
        ctx.fill(p, with: .color(tint.opacity(a)))
        ctx.stroke(p, with: .color(Color(hex: 0xFF7FB5).opacity(a * 0.5)), lineWidth: 0.6)
    }

    /// An autumn leaf: pointed oval with a midrib.
    private func drawLeaf(_ ctx: inout GraphicsContext, size s: Double, alpha a: Double, seed: Int) {
        var p = Path()
        p.move(to: CGPoint(x: 0, y: -s))
        p.addQuadCurve(to: CGPoint(x: 0, y: s), control: CGPoint(x: s * 0.9, y: 0))
        p.addQuadCurve(to: CGPoint(x: 0, y: -s), control: CGPoint(x: -s * 0.9, y: 0))
        let tints = [Color(hex: 0xE76F51), Color(hex: 0xF4A261), Color(hex: 0xE9C46A), Color(hex: 0xC8553D), Color(hex: 0xD4A017)]
        let tint = tints[seed % tints.count]
        ctx.fill(p, with: .color(tint.opacity(a)))
        var rib = Path(); rib.move(to: CGPoint(x: 0, y: -s * 0.8)); rib.addLine(to: CGPoint(x: 0, y: s * 0.95))
        ctx.stroke(rib, with: .color(Color(hex: 0x7A3E1D).opacity(a * 0.5)), lineWidth: 0.8)
    }

    /// A pastel egg with two stripes.
    private func drawEgg(_ ctx: inout GraphicsContext, size s: Double, alpha a: Double, seed: Int) {
        let tints = [Color(hex: 0xA8E6CF), Color(hex: 0xFFB7D5), Color(hex: 0xFFE28A), Color(hex: 0xB8D8FF), Color(hex: 0xD9B8FF)]
        let tint = tints[seed % tints.count]
        let rect = CGRect(x: -s * 0.75, y: -s, width: s * 1.5, height: s * 2)
        var egg = Path()
        egg.move(to: CGPoint(x: 0, y: -s))
        egg.addCurve(to: CGPoint(x: 0, y: s), control1: CGPoint(x: s * 1.0, y: -s * 0.9), control2: CGPoint(x: s * 1.0, y: s * 1.0))
        egg.addCurve(to: CGPoint(x: 0, y: -s), control1: CGPoint(x: -s * 1.0, y: s * 1.0), control2: CGPoint(x: -s * 1.0, y: -s * 0.9))
        ctx.fill(egg, with: .color(tint.opacity(a)))
        var stripes = ctx
        stripes.clip(to: egg)
        for yy in [-s * 0.25, s * 0.25] {
            stripes.fill(Path(CGRect(x: rect.minX, y: yy - s * 0.09, width: rect.width, height: s * 0.18)),
                         with: .color(Color.white.opacity(a * 0.7)))
        }
        ctx.stroke(egg, with: .color(Color.black.opacity(a * 0.08)), lineWidth: 0.6)
    }

    // MARK: Hearts (rise, gently pulse)

    private func drawRising(_ ctx: inout GraphicsContext, _ size: CGSize, _ t: TimeInterval) {
        let tints = [Color(hex: 0xFF5D8F), Color(hex: 0xFF8FAB), Color(hex: 0xFFB3C6), Color(hex: 0xE63961)]
        for i in 0..<count {
            let s = 5 + rnd(i, 1) * 9
            let v = 14 + rnd(i, 2) * 22
            let span = size.height + s * 4
            let y = size.height + s * 2 - (rnd(i, 3) * span + t * v).truncatingRemainder(dividingBy: span)
            let phase = rnd(i, 4) * .pi * 2
            let x = rnd(i, 5) * size.width + sin(t * (0.5 + rnd(i, 6) * 0.4) + phase) * 20
            let a = alpha * (0.35 + rnd(i, 7) * 0.65)
            let pulse = 1 + 0.08 * sin(t * 3 + phase)
            var local = ctx
            local.translateBy(x: x, y: y)
            local.scaleBy(x: pulse, y: pulse)
            local.rotate(by: .radians(sin(t * 0.7 + phase) * 0.25))
            local.fill(Self.heart(size: s), with: .color(tints[i % tints.count].opacity(a)))
        }
    }

    static func heart(size s: CGFloat) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: 0, y: s))
        p.addCurve(to: CGPoint(x: -s, y: -s * 0.3), control1: CGPoint(x: -s * 0.6, y: s * 0.5), control2: CGPoint(x: -s, y: s * 0.15))
        p.addArc(center: CGPoint(x: -s * 0.5, y: -s * 0.3), radius: s * 0.5, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
        p.addArc(center: CGPoint(x: s * 0.5, y: -s * 0.3), radius: s * 0.5, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
        p.addCurve(to: CGPoint(x: 0, y: s), control1: CGPoint(x: s, y: s * 0.15), control2: CGPoint(x: s * 0.6, y: s * 0.5))
        p.closeSubpath()
        return p
    }

    // MARK: Summer bubbles

    private func drawBubbles(_ ctx: inout GraphicsContext, _ size: CGSize, _ t: TimeInterval) {
        for i in 0..<count {
            let s = 6 + rnd(i, 1) * 24
            let v = 12 + rnd(i, 2) * 26
            let span = size.height + s * 2
            let y = size.height + s - (rnd(i, 3) * span + t * v).truncatingRemainder(dividingBy: span)
            let x = rnd(i, 5) * size.width + sin(t * 0.8 + rnd(i, 4) * 6.28) * 12
            let a = alpha * (0.25 + rnd(i, 7) * 0.5)
            let rect = CGRect(x: x - s / 2, y: y - s / 2, width: s, height: s)
            let tint = colors[i % 2]
            ctx.fill(Path(ellipseIn: rect), with: .color(tint.opacity(a * 0.2)))
            ctx.stroke(Path(ellipseIn: rect), with: .color(tint.opacity(a * 0.8)), lineWidth: 1.2)
            let hl = CGRect(x: x - s * 0.25, y: y - s * 0.3, width: s * 0.22, height: s * 0.14)
            ctx.fill(Path(ellipseIn: hl), with: .color(.white.opacity(a)))
        }
    }

    // MARK: Halloween — a real moon, sheet ghosts fading in and out, bats

    private func drawSpooky(_ ctx: inout GraphicsContext, _ size: CGSize, _ t: TimeInterval) {
        drawMoon(&ctx, size, t)
        // Ghosts: each lives on a slow cycle — fades in, drifts, fades out.
        let ghosts = max(3, count / 6)
        for g in 0..<ghosts {
            let period = 9.0 + rnd(g, 1) * 5
            let local = (t + rnd(g, 2) * period).truncatingRemainder(dividingBy: period)
            let cycle = floor((t + rnd(g, 2) * period) / period)
            let seed = g * 31 + Int(cycle)
            let p = local / period
            let fade = sin(p * .pi)                       // 0 → 1 → 0
            let s = 16 + rnd(seed, 3) * 14
            let x = (0.1 + rnd(seed, 4) * 0.8) * size.width + sin(t * 0.6 + rnd(seed, 5) * 6.28) * 10
            let y = (0.15 + rnd(seed, 6) * 0.7) * size.height - p * 40 + sin(t * 1.3 + Double(g)) * 5
            var local2 = ctx
            local2.translateBy(x: x, y: y)
            local2.rotate(by: .radians(sin(t * 0.9 + Double(g)) * 0.08))
            drawGhost(&local2, size: s, alpha: alpha * fade * 0.75)
        }
        // Bats crossing, wings flapping.
        let bats = max(4, count / 5)
        for b in 0..<bats {
            let s = 7 + rnd(b, 1) * 7
            let dir: Double = rnd(b, 9) > 0.5 ? 1 : -1
            let v = (18 + rnd(b, 2) * 30) * dir
            let span = size.width + s * 6
            var x = (rnd(b, 3) * span + t * v).truncatingRemainder(dividingBy: span)
            if x < 0 { x += span }
            x -= s * 3
            let y = (0.05 + rnd(b, 5) * 0.6) * size.height + sin(t * (1.2 + rnd(b, 6)) + rnd(b, 4) * 6.28) * 14
            let flap = sin(t * (9 + rnd(b, 7) * 4) + rnd(b, 8) * 6.28)
            var local = ctx
            local.translateBy(x: x, y: y)
            if dir < 0 { local.scaleBy(x: -1, y: 1) }
            local.fill(Self.bat(size: s, flap: flap), with: .color(Color(hex: 0x1A0B2E).opacity(alpha * (dark ? 0.9 : 0.6))))
        }
    }

    /// A full moon with a soft glow, subtle limb shading and a few craters,
    /// drifting slowly across the top of the sky.
    private func drawMoon(_ ctx: inout GraphicsContext, _ size: CGSize, _ t: TimeInterval) {
        let r = 34.0
        let cx = size.width * 0.78 + sin(t * 0.05) * 14
        let cy = size.height * 0.10 + cos(t * 0.04) * 6
        let center = CGPoint(x: cx, y: cy)
        let a = alpha * (dark ? 1.0 : 0.75)
        // Glow: three widening halos.
        for (k, mult) in [(0, 2.6), (1, 1.9), (2, 1.35)] {
            let rr = r * mult
            ctx.fill(Path(ellipseIn: CGRect(x: cx - rr, y: cy - rr, width: rr * 2, height: rr * 2)),
                     with: .color(Color(hex: 0xFFF1C2).opacity(a * (0.05 + Double(k) * 0.03))))
        }
        // Disc with limb darkening.
        let disc = Path(ellipseIn: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
        ctx.fill(disc, with: .radialGradient(
            Gradient(colors: [Color(hex: 0xFFF8E1).opacity(a), Color(hex: 0xF1E3B8).opacity(a), Color(hex: 0xC9B98E).opacity(a)]),
            center: CGPoint(x: cx - r * 0.25, y: cy - r * 0.3), startRadius: 0, endRadius: r * 1.15))
        // Craters: darker translucent pits with a lighter rim on one side.
        var craters = ctx
        craters.clip(to: disc)
        let spots: [(Double, Double, Double)] = [(-0.35, -0.2, 0.22), (0.25, -0.35, 0.14), (0.3, 0.3, 0.2), (-0.15, 0.4, 0.12), (-0.5, 0.15, 0.1), (0.05, 0.0, 0.08)]
        for (dx, dy, cr) in spots {
            let px = cx + dx * r, py = cy + dy * r, pr = cr * r
            craters.fill(Path(ellipseIn: CGRect(x: px - pr, y: py - pr, width: pr * 2, height: pr * 2)),
                         with: .color(Color(hex: 0x9A8B66).opacity(a * 0.35)))
            craters.fill(Path(ellipseIn: CGRect(x: px - pr * 0.8, y: py - pr * 0.8, width: pr * 1.6, height: pr * 1.6)),
                         with: .color(Color(hex: 0xB8A982).opacity(a * 0.3)))
            craters.stroke(Path(ellipseIn: CGRect(x: px - pr, y: py - pr, width: pr * 2, height: pr * 2)),
                           with: .color(Color(hex: 0xFFFBEA).opacity(a * 0.25)), lineWidth: 0.8)
        }
        // Maria: two large soft dark patches.
        craters.fill(Path(ellipseIn: CGRect(x: cx - r * 0.1, y: cy - r * 0.7, width: r * 0.7, height: r * 0.5)),
                     with: .color(Color(hex: 0xA09272).opacity(a * 0.18)))
        craters.fill(Path(ellipseIn: CGRect(x: cx - r * 0.75, y: cy + r * 0.05, width: r * 0.6, height: r * 0.45)),
                     with: .color(Color(hex: 0xA09272).opacity(a * 0.16)))
    }

    /// Classic sheet ghost: domed head, wavy hem, two eyes.
    private func drawGhost(_ ctx: inout GraphicsContext, size s: Double, alpha a: Double) {
        var p = Path()
        p.move(to: CGPoint(x: -s, y: 0))
        p.addArc(center: .zero, radius: s, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
        p.addLine(to: CGPoint(x: s, y: s * 1.1))
        // Wavy hem: three scallops.
        for k in 0..<3 {
            let x0 = s - Double(k) * (2 * s / 3), x1 = s - Double(k + 1) * (2 * s / 3)
            p.addQuadCurve(to: CGPoint(x: x1, y: s * 1.1), control: CGPoint(x: (x0 + x1) / 2, y: s * 0.8))
        }
        p.closeSubpath()
        ctx.fill(p, with: .color(Color.white.opacity(a)))
        ctx.stroke(p, with: .color(Color(hex: 0x8F4BFF).opacity(a * 0.35)), lineWidth: 1)
        for ex in [-s * 0.35, s * 0.35] {
            ctx.fill(Path(ellipseIn: CGRect(x: ex - s * 0.13, y: -s * 0.25, width: s * 0.26, height: s * 0.36)),
                     with: .color(Color(hex: 0x1A0B2E).opacity(a)))
        }
    }

    /// Bat silhouette: body, two scalloped wings whose angle follows `flap`.
    static func bat(size s: CGFloat, flap: Double) -> Path {
        var p = Path()
        let lift = CGFloat(flap) * s * 0.6
        for side in [-1.0, 1.0] {
            let d = CGFloat(side)
            p.move(to: .zero)
            p.addQuadCurve(to: CGPoint(x: d * s * 2.2, y: -s * 0.4 - lift), control: CGPoint(x: d * s * 1.0, y: -s * 1.1 - lift))
            p.addQuadCurve(to: CGPoint(x: d * s * 1.5, y: s * 0.35 - lift * 0.5), control: CGPoint(x: d * s * 1.9, y: s * 0.1 - lift * 0.6))
            p.addQuadCurve(to: CGPoint(x: d * s * 0.8, y: s * 0.45 - lift * 0.2), control: CGPoint(x: d * s * 1.15, y: s * 0.05 - lift * 0.3))
            p.addQuadCurve(to: .zero, control: CGPoint(x: d * s * 0.4, y: s * 0.1))
            p.closeSubpath()
        }
        p.addEllipse(in: CGRect(x: -s * 0.3, y: -s * 0.35, width: s * 0.6, height: s * 0.9))
        // ears
        p.move(to: CGPoint(x: -s * 0.25, y: -s * 0.3)); p.addLine(to: CGPoint(x: -s * 0.3, y: -s * 0.7)); p.addLine(to: CGPoint(x: -s * 0.05, y: -s * 0.35)); p.closeSubpath()
        p.move(to: CGPoint(x: s * 0.25, y: -s * 0.3)); p.addLine(to: CGPoint(x: s * 0.3, y: -s * 0.7)); p.addLine(to: CGPoint(x: s * 0.05, y: -s * 0.35)); p.closeSubpath()
        return p
    }

    // MARK: New Year fireworks

    private func drawFireworks(_ ctx: inout GraphicsContext, _ size: CGSize, _ t: TimeInterval) {
        let hues = [Color(hex: 0xFFD166), Color(hex: 0xEF476F), Color(hex: 0x06D6A0), Color(hex: 0x4CC9F0), Color(hex: 0xC77DFF)]
        let bursts = max(3, count / 8)
        for b in 0..<bursts {
            let period = 2.6 + rnd(b, 1) * 1.6
            let local = (t + rnd(b, 2) * period).truncatingRemainder(dividingBy: period)
            let cycle = floor((t + rnd(b, 2) * period) / period)
            let seed = b * 97 + Int(cycle)
            let cx = (0.15 + rnd(seed, 3) * 0.7) * size.width
            let cy = (0.1 + rnd(seed, 4) * 0.45) * size.height
            let p = local / period
            let radius = 20 + p * (50 + rnd(seed, 5) * 60)
            let fade = max(0, 1 - p * 1.1)
            let hue = hues[seed % hues.count]
            for r in 0..<14 {
                let ang = Double(r) / 14 * .pi * 2 + rnd(seed, 6)
                let x = cx + cos(ang) * radius, y = cy + sin(ang) * radius + p * p * 40
                let d = 2.5 + (1 - p) * 2.5
                ctx.fill(Path(ellipseIn: CGRect(x: x - d / 2, y: y - d / 2, width: d, height: d)), with: .color(hue.opacity(fade * alpha)))
                let x2 = cx + cos(ang) * radius * 0.7, y2 = cy + sin(ang) * radius * 0.7 + p * p * 30
                ctx.fill(Path(ellipseIn: CGRect(x: x2 - 1, y: y2 - 1, width: 2, height: 2)), with: .color(hue.opacity(fade * alpha * 0.5)))
            }
        }
        for i in 0..<count {
            let s = 4 + rnd(i, 1) * 6
            let v = 20 + rnd(i, 2) * 30
            let span = size.height + 20
            let y = (rnd(i, 3) * span + t * v).truncatingRemainder(dividingBy: span) - 10
            let x = rnd(i, 5) * size.width + sin(t * 1.2 + rnd(i, 4) * 6.28) * 16
            var local = ctx
            local.translateBy(x: x, y: y)
            local.rotate(by: .radians(t * 2 + rnd(i, 6) * 6.28))
            local.fill(Path(CGRect(x: -s / 2, y: -s / 4, width: s, height: s / 2)),
                       with: .color(hues[i % hues.count].opacity(alpha * (0.5 + rnd(i, 7) * 0.5))))
        }
    }

    // MARK: Lunar New Year — sky lanterns rising

    /// Paper sky lanterns drifting up into the night: a warm glowing body
    /// (brighter at the core, flame at the opening), slow sway, and a soft
    /// flicker. Far lanterns are smaller and fainter for depth.
    private func drawLanterns(_ ctx: inout GraphicsContext, _ size: CGSize, _ t: TimeInterval) {
        let n = max(6, count / 2)
        for i in 0..<n {
            let depth = 0.3 + rnd(i, 7) * 0.7                       // 0.3 far … 1 near
            let w = (9 + 13 * depth) * 1.0                           // body width
            let h = w * 1.45
            let v = 9 + rnd(i, 2) * 10 + depth * 8
            let span = size.height + h * 3
            let y = size.height + h * 1.5 - (rnd(i, 3) * span + t * v).truncatingRemainder(dividingBy: span)
            let phase = rnd(i, 4) * .pi * 2
            let x = rnd(i, 5) * size.width + sin(t * (0.25 + rnd(i, 6) * 0.2) + phase) * (8 + 10 * depth)
            let flicker = 0.85 + 0.15 * sin(t * (6 + rnd(i, 8) * 4) + phase) * sin(t * 1.7 + phase)
            let a = alpha * depth * flicker
            var local = ctx
            local.translateBy(x: x, y: y)
            local.rotate(by: .radians(sin(t * 0.4 + phase) * 0.06))
            drawLantern(&local, w: w, h: h, alpha: a)
        }
    }

    private func drawLantern(_ ctx: inout GraphicsContext, w: Double, h: Double, alpha a: Double) {
        let core = Color(hex: 0xFFE9A8), paper = Color(hex: 0xFFB24A), rim = Color(hex: 0xC2581B), flame = Color(hex: 0xFFF3C4)
        // Outer glow halo.
        let g = w * 1.6
        ctx.fill(Path(ellipseIn: CGRect(x: -g, y: -g * 1.1, width: g * 2, height: g * 2.2)), with: .color(paper.opacity(a * 0.10)))
        ctx.fill(Path(ellipseIn: CGRect(x: -g * 0.7, y: -g * 0.8, width: g * 1.4, height: g * 1.6)), with: .color(paper.opacity(a * 0.12)))
        // Body: a tapered paper shell — narrower at the top, open at the bottom.
        var body = Path()
        body.move(to: CGPoint(x: -w * 0.55, y: -h * 0.5))
        body.addQuadCurve(to: CGPoint(x: w * 0.55, y: -h * 0.5), control: CGPoint(x: 0, y: -h * 0.62))
        body.addCurve(to: CGPoint(x: w * 0.72, y: h * 0.42), control1: CGPoint(x: w * 0.80, y: -h * 0.2), control2: CGPoint(x: w * 0.80, y: h * 0.2))
        body.addQuadCurve(to: CGPoint(x: -w * 0.72, y: h * 0.42), control: CGPoint(x: 0, y: h * 0.52))
        body.addCurve(to: CGPoint(x: -w * 0.55, y: -h * 0.5), control1: CGPoint(x: -w * 0.80, y: h * 0.2), control2: CGPoint(x: -w * 0.80, y: -h * 0.2))
        body.closeSubpath()
        ctx.fill(body, with: .radialGradient(
            Gradient(colors: [core.opacity(a), paper.opacity(a * 0.95), rim.opacity(a * 0.9)]),
            center: CGPoint(x: 0, y: h * 0.12), startRadius: 0, endRadius: h * 0.75))
        // Paper seams and a darker rim at the opening.
        var seams = ctx
        seams.clip(to: body)
        for sx in [-w * 0.28, 0.0, w * 0.28] {
            var line = Path(); line.move(to: CGPoint(x: sx * 0.85, y: -h * 0.5)); line.addLine(to: CGPoint(x: sx, y: h * 0.45))
            seams.stroke(line, with: .color(rim.opacity(a * 0.35)), lineWidth: 0.7)
        }
        ctx.stroke(body, with: .color(rim.opacity(a * 0.7)), lineWidth: max(0.7, w * 0.05))
        // Opening ring + flame.
        let ring = CGRect(x: -w * 0.45, y: h * 0.34, width: w * 0.9, height: h * 0.16)
        ctx.fill(Path(ellipseIn: ring), with: .color(Color(hex: 0x6B2A0E).opacity(a * 0.8)))
        let fl = CGRect(x: -w * 0.14, y: h * 0.24, width: w * 0.28, height: h * 0.2)
        ctx.fill(Path(ellipseIn: fl.insetBy(dx: -w * 0.08, dy: -h * 0.04)), with: .color(paper.opacity(a * 0.6)))
        ctx.fill(Path(ellipseIn: fl), with: .color(flame.opacity(a)))
    }
}

#Preview("Christmas") { SeasonalBackdrop(season: .christmas) }
#Preview("Halloween") { SeasonalBackdrop(season: .halloween) }
#Preview("Lunar New Year") { SeasonalBackdrop(season: .lunarNewYear) }
#Preview("Spring") { SeasonalBackdrop(season: .spring) }
