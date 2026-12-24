import SwiftUI

/// The obstacles in the flying game, one design per look of the app.
///
/// They are drawn like Wakey: chunky shapes, one dark outline, flat colour
/// with a stripe of shine. Each is a column with a wide end at the gap, and
/// each has one big thing to know it by: a wreath, a glowing pumpkin, a chick
/// in its shell, a dragon.
///
/// The art is laid out from the gap end: `d` is the distance from the mouth,
/// 0 at the gap and growing toward the screen edge, in units where the solid
/// part is 80 wide. The end is a hair wider than that and the column behind
/// it a hair narrower, so what you see is what you hit.
enum ThemedPipes {
    /// Half the solid width, in art units.
    static let half = 40.0
    /// Half the column, and half the wide end.
    private static let core = 35.0, lip = 43.0

    private static let ink = MascotArt.ink
    private static let edge = StrokeStyle(lineWidth: 2.8, lineCap: .round, lineJoin: .round)
    private static let fine = StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round)

    /// Draw the column filling `rect`. `hangs` is true for the one that
    /// comes down from the top edge.
    static func draw(in context: GraphicsContext, rect: CGRect, hangs: Bool, season: Season, time t: Double, seed: Int) {
        guard rect.height > 1, rect.width > 1 else { return }
        let unit = rect.width / (2 * half)
        var upright = context
        upright.translateBy(x: rect.midX, y: hangs ? rect.maxY : rect.minY)
        upright.scaleBy(x: unit, y: unit)
        var along = upright
        if hangs { along.scaleBy(x: 1, y: -1) }
        // Runs past the screen edge, so rounding can never leave a sliver.
        let pen = Pen(c: upright, m: along, length: rect.height / unit + 6, hangs: hangs, t: t, seed: seed)

        // A soft shadow lifts the column off the camera picture.
        along.fill(pen.shaft(from: 48).offsetBy(dx: 7, dy: 0), with: .color(.black.opacity(0.22)))

        switch season {
        case .classic:      arcade(pen)
        case .christmas:    christmas(pen)
        case .valentines:   valentine(pen)
        case .halloween:    hauntedTower(pen)
        case .easter:       paintedEgg(pen)
        case .lunarNewYear: dragonPillar(pen)
        case .newYear:      midnight(pen)
        case .winter:       glacier(pen)
        case .spring:       giantStem(pen)
        case .summer:       iceCream(pen)
        case .autumn:       oldOak(pen)
        }
    }

    // MARK: - Tools

    private struct Pen {
        /// Always the right way up; the mouth is at y = 0.
        let c: GraphicsContext
        /// Measured from the mouth: y = d, toward the screen edge.
        let m: GraphicsContext
        let length: Double
        let hangs: Bool
        let t: Double
        let seed: Int

        /// Where distance `d` from the mouth is, in the upright frame.
        func y(_ d: Double) -> Double { hangs ? -d : d }

        /// The same number for the same pipe every frame.
        func rnd(_ i: Int) -> Double {
            var x = UInt64(bitPattern: Int64(seed &* 7919 &+ i &* 104_729 &+ 13))
            x ^= x >> 33; x = x &* 0xff51afd7ed558ccd; x ^= x >> 33; x = x &* 0xc4ceb9fe1a85ec53; x ^= x >> 33
            return Double(x % 10_000) / 10_000
        }

        func shaft(from d: Double) -> Path {
            Path(CGRect(x: -core, y: d, width: 2 * core, height: max(1, length + 20 - d)))
        }
        /// The two frames again, cut to the column.
        func inside(from d: Double) -> (up: GraphicsContext, along: GraphicsContext) {
            var up = c, along = m
            up.clip(to: Path(CGRect(x: -core, y: hangs ? -length - 20 : d, width: 2 * core, height: length + 20 - d)))
            along.clip(to: shaft(from: d))
            return (up, along)
        }
        /// Distances from `first`, every `step`, to the screen edge.
        func every(_ step: Double, from first: Double, past: Double = 60) -> [(i: Int, d: Double)] {
            Array(stride(from: first, to: length + past, by: step).enumerated()).map { (i: $0.offset, d: $0.element) }
        }
    }

    private static func disc(_ x: Double, _ y: Double, _ r: Double) -> Path {
        Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
    }
    private static func oval(_ x: Double, _ y: Double, _ rx: Double, _ ry: Double) -> Path {
        Path(ellipseIn: CGRect(x: x - rx, y: y - ry, width: 2 * rx, height: 2 * ry))
    }
    private static func box(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, r: Double) -> Path {
        Path(roundedRect: CGRect(x: min(x0, x1), y: min(y0, y1), width: abs(x1 - x0), height: abs(y1 - y0)), cornerRadius: r, style: .continuous)
    }
    private static func down(_ colors: [Color], _ y0: Double, _ y1: Double) -> GraphicsContext.Shading {
        .linearGradient(Gradient(colors: colors), startPoint: CGPoint(x: 0, y: y0), endPoint: CGPoint(x: 0, y: y1))
    }
    private static func polygon(_ points: [CGPoint]) -> Path {
        var p = Path(); p.addLines(points); p.closeSubpath(); return p
    }

    /// Fill and outline, the way everything here is drawn.
    private static func shape(_ c: GraphicsContext, _ path: Path, _ fill: GraphicsContext.Shading, _ style: StrokeStyle = edge) {
        c.fill(path, with: fill)
        c.stroke(path, with: .color(ink), style: style)
    }

    /// Round lumps that read as one: outlined together, then filled.
    private static func lumps(_ c: GraphicsContext, _ all: [(x: Double, y: Double, r: Double)], fill: Color, shade: Color) {
        var outer = Path(), inner = Path(), under = Path()
        for l in all {
            outer.addPath(disc(l.x, l.y, l.r + 2.4))
            inner.addPath(disc(l.x, l.y, l.r))
            under.addPath(disc(l.x - l.r * 0.12, l.y - l.r * 0.22, l.r * 0.86))
        }
        c.fill(outer, with: .color(ink))
        c.fill(inner, with: .color(shade))
        c.fill(under, with: .color(fill))
    }

    /// The last thing on a column: its shadow side, a broken stripe of shine
    /// and the outline.
    private static func gloss(_ p: Pen, from d: Double, shine: Double = 0.5) {
        p.m.fill(Path(CGRect(x: 15, y: d, width: core - 15, height: p.length - d + 20)), with: .color(ink.opacity(0.13)))
        p.m.fill(Path(CGRect(x: 25, y: d, width: core - 25, height: p.length - d + 20)), with: .color(ink.opacity(0.13)))
        var light = Path()
        for s in p.every(150, from: d + 12) {
            light.addPath(box(-28, s.d, -21.5, s.d + 84, r: 3.2))
            light.addPath(box(-28, s.d + 92, -21.5, s.d + 104, r: 3.2))
        }
        p.m.fill(light, with: .color(.white.opacity(shine)))
        var sides = Path()
        for x in [-core, core] { sides.move(to: CGPoint(x: x, y: d)); sides.addLine(to: CGPoint(x: x, y: p.length + 10)) }
        p.m.stroke(sides, with: .color(ink), style: edge)
    }

    /// A chunky band round the column, by default the wide end of the pipe.
    private static func cap(_ p: Pen, from d0: Double = 1.4, to d1: Double, half w: Double = lip, _ light: UInt32, _ main: UInt32, _ dark: UInt32) {
        // What it throws on the column behind it.
        p.m.fill(Path(CGRect(x: -core, y: d1, width: 2 * core, height: 7)), with: .color(ink.opacity(0.22)))
        let band = box(-w, d0, w, d1, r: min(9, (d1 - d0) / 2))
        p.m.fill(band, with: .linearGradient(Gradient(stops: [
            .init(color: Color(hex: light), location: 0), .init(color: Color(hex: main), location: 0.3),
            .init(color: Color(hex: main), location: 0.68), .init(color: Color(hex: dark), location: 0.72), .init(color: Color(hex: dark), location: 1),
        ]), startPoint: CGPoint(x: -w, y: 0), endPoint: CGPoint(x: w, y: 0)))
        // Light always falls from above.
        let top = min(p.y(d0), p.y(d1))
        if d1 - d0 > 12 { p.c.fill(box(-w + 6, top + 4, w - 26, top + 8, r: 2), with: .color(.white.opacity(0.6))) }
        p.m.stroke(band, with: .color(ink), style: edge)
    }

    /// Something thick running down: slime, cream, snow. It fills from `top`
    /// to `base` and each drip runs on below; the shape wraps the column.
    private static func ooze(top: Double, base: Double, half w: Double, drips: [(x: Double, run: Double)], corner: Double = 8) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: -w, y: base))
        path.addLine(to: CGPoint(x: -w, y: top + corner))
        path.addQuadCurve(to: CGPoint(x: -w + corner, y: top), control: CGPoint(x: -w, y: top))
        path.addLine(to: CGPoint(x: w - corner, y: top))
        path.addQuadCurve(to: CGPoint(x: w, y: top + corner), control: CGPoint(x: w, y: top))
        path.addLine(to: CGPoint(x: w, y: base))
        let step = 2 * w / Double(drips.count)
        for (k, drip) in drips.reversed().enumerated() {
            let right = w - Double(k) * step, left = right - step, low = base + drip.run
            path.addCurve(to: CGPoint(x: drip.x, y: low), control1: CGPoint(x: right, y: base + 6), control2: CGPoint(x: drip.x + step * 0.42, y: low))
            path.addCurve(to: CGPoint(x: left, y: base), control1: CGPoint(x: drip.x - step * 0.42, y: low), control2: CGPoint(x: left, y: base + 6))
        }
        path.closeSubpath()
        return path
    }

    /// Wakey's own kind of face, so the characters belong to one family.
    private static func face(_ c: GraphicsContext, y: Double, apart: Double, r: Double, blink: Double = 1, blush: UInt32? = 0xFF9DB4) {
        for s in [-1.0, 1.0] {
            c.fill(oval(s * apart, y, r, max(0.9, r * 1.12 * blink)), with: .color(ink))
            if blink > 0.5 { c.fill(disc(s * apart - r * 0.3, y - r * 0.42, r * 0.36), with: .color(.white)) }
            if let blush { c.fill(oval(s * (apart + r * 2), y + r * 1.7, r * 1.25, r * 0.8), with: .color(Color(hex: blush).opacity(0.85))) }
        }
    }
    /// 1 with the eyes open; a quick shut now and then.
    private static func blink(_ p: Pen, every: Double = 3.1) -> Double {
        let k = (p.t + p.rnd(77) * every).truncatingRemainder(dividingBy: every)
        return k < 0.14 ? abs(k - 0.07) / 0.07 : 1
    }

    // MARK: - Classic: an arcade pipe with a ringing alarm clock

    private static func arcade(_ p: Pen) {
        p.m.fill(p.shaft(from: 10), with: down([Color(hex: 0xFF6FA8), Color(hex: 0xB05CF2), Color(hex: 0x6C4DF0)], 0, max(300, p.length)))
        // Arrows of light run toward the gap: this way through.
        let art = p.inside(from: 10)
        let run = (p.t * 26).truncatingRemainder(dividingBy: 48)
        var arrows = Path()
        for s in p.every(48, from: 20) {
            let d = s.d - run + 24
            arrows.move(to: CGPoint(x: -core - 6, y: d + 27)); arrows.addLine(to: CGPoint(x: 0, y: d)); arrows.addLine(to: CGPoint(x: core + 6, y: d + 27))
        }
        art.along.stroke(arrows, with: .color(.white.opacity(0.26)), style: StrokeStyle(lineWidth: 14, lineJoin: .miter))
        gloss(p, from: 10)
        for s in p.every(230, from: 88, past: 30) { alarmClock(p, at: p.y(s.d), index: s.i) }
        cap(p, from: 27, to: 39, half: 39, 0xC9B2FF, 0x8F66FF, 0x6A45DB)
        cap(p, to: 29, 0xFFB0D0, 0xFF5C97, 0xDB3A78)
        // Bulbs chase each other round the end.
        for (k, x) in stride(from: -32.0, through: 32.0, by: 16.0).enumerated() {
            let lit = (Int(p.t * 5) + k) % 3 == 0
            if lit { p.m.fill(disc(x, 17, 9), with: .color(Color(hex: 0xFFE98A).opacity(0.45))) }
            shape(p.m, disc(x, 17, 4.6), .color(Color(hex: lit ? 0xFFF7C2 : 0xFFC93C)), StrokeStyle(lineWidth: 1.8))
        }
    }

    private static func alarmClock(_ p: Pen, at y: Double, index: Int) {
        var c = p.c
        c.translateBy(x: 0, y: y)
        // It rings for a moment, then rests.
        let ringing = (p.t + Double(index) * 0.7 + p.rnd(5)).truncatingRemainder(dividingBy: 1.7) < 0.8
        c.rotate(by: .degrees(ringing ? 7 * sin(p.t * 46) : 0))
        for s in [-1.0, 1.0] {
            var leg = Path(); leg.move(to: CGPoint(x: s * 13, y: 18)); leg.addLine(to: CGPoint(x: s * 18, y: 27))
            c.stroke(leg, with: .color(ink), style: StrokeStyle(lineWidth: 7.5, lineCap: .round))
            var bell = c
            bell.translateBy(x: s * 15, y: -21); bell.rotate(by: .degrees(s * 34))
            var dome = Path()
            dome.move(to: CGPoint(x: -11, y: 5)); dome.addCurve(to: CGPoint(x: 11, y: 5), control1: CGPoint(x: -11, y: -12), control2: CGPoint(x: 11, y: -12)); dome.closeSubpath()
            shape(bell, dome, .color(Color(hex: 0xFFC93C)))
            bell.fill(oval(-4, -2, 2.6, 1.8), with: .color(.white.opacity(0.85)))
        }
        shape(c, disc(0, 0, 25), .color(Color(hex: 0xFFC93C)))
        shape(c, disc(0, 0, 19), .color(.white), StrokeStyle(lineWidth: 2.2))
        var ticks = Path()
        for k in 0..<4 {
            let a = Double(k) * .pi / 2
            ticks.move(to: CGPoint(x: sin(a) * 15.5, y: -cos(a) * 15.5)); ticks.addLine(to: CGPoint(x: sin(a) * 12.5, y: -cos(a) * 12.5))
        }
        c.stroke(ticks, with: .color(ink), style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
        var hands = Path()
        hands.move(to: CGPoint(x: -7, y: -5)); hands.addLine(to: .zero); hands.addLine(to: CGPoint(x: 0, y: -11))
        c.stroke(hands, with: .color(ink), style: StrokeStyle(lineWidth: 3.6, lineCap: .round, lineJoin: .round))
        c.fill(disc(0, 0, 3), with: .color(Color(hex: 0xFF5C97)))
    }

    // MARK: - Christmas: a candy cane, a wreath and snow

    private static func christmas(_ p: Pen) {
        p.m.fill(p.shaft(from: 8), with: .color(Color(hex: 0xFFFBF8)))
        let art = p.inside(from: 8)
        var broad = Path(), thin = Path()
        for s in p.every(56, from: -40) {
            let y = p.y(s.d)
            broad.move(to: CGPoint(x: -core - 6, y: y + 25)); broad.addLine(to: CGPoint(x: core + 6, y: y - 25))
            thin.move(to: CGPoint(x: -core - 6, y: y + 53)); thin.addLine(to: CGPoint(x: core + 6, y: y + 3))
        }
        art.up.stroke(broad, with: .color(Color(hex: 0xEE2C44)), lineWidth: 23)
        art.up.stroke(thin, with: .color(Color(hex: 0xEE2C44)), lineWidth: 4.5)
        gloss(p, from: 8, shine: 0.7)
        for s in p.every(196, from: 172, past: 30) { fairyLights(p, at: p.y(s.d), index: s.i) }
        for s in p.every(196, from: 76, past: 30) { wreath(p, at: p.y(s.d)) }
        snowCap(p)
    }

    /// A swag of fir with fairy lights in it.
    private static func fairyLights(_ p: Pen, at y: Double, index: Int) {
        func on(_ u: Double) -> CGPoint { CGPoint(x: -40 + 80 * u, y: y - 14 + 92 * u * (1 - u)) }
        var fir: [(x: Double, y: Double, r: Double)] = []
        for k in 0...10 { let q = on(Double(k) / 10); fir.append((q.x, q.y, k % 2 == 0 ? 6.6 : 5.4)) }
        lumps(p.c, fir, fill: Color(hex: 0x35B36B), shade: Color(hex: 0x1E8A4E))
        let bulbs: [UInt32] = [0xFFD84D, 0x5AD7FF, 0xFF7DB4, 0xFF9A3D]
        for k in 0..<4 {
            let q = on(0.14 + 0.24 * Double(k)), color = Color(hex: bulbs[(index + k) % 4])
            let glow = 0.5 + 0.5 * sin(p.t * 5 + Double(index * 3 + k * 2))
            p.c.fill(disc(q.x, q.y + 7, 13), with: .radialGradient(Gradient(colors: [color.opacity(0.9 * glow), color.opacity(0)]), center: CGPoint(x: q.x, y: q.y + 7), startRadius: 2, endRadius: 13))
            shape(p.c, oval(q.x, q.y + 7, 4.8, 6.2), .color(color), StrokeStyle(lineWidth: 1.8))
            p.c.fill(disc(q.x - 1.5, q.y + 5, 1.4), with: .color(.white))
        }
    }

    private static func wreath(_ p: Pen, at y: Double) {
        let c = p.c
        var ring: [(x: Double, y: Double, r: Double)] = []
        for k in 0..<12 {
            let a = Double(k) * .pi / 6
            ring.append((cos(a) * 19.5, y + sin(a) * 19.5, k % 2 == 0 ? 9.4 : 8.2))
        }
        // The hole shows the cane behind; its rim comes from the lumps.
        var cut = c
        cut.clip(to: disc(0, y, 9.5), options: .inverse)
        lumps(cut, ring, fill: Color(hex: 0x3BBF74), shade: Color(hex: 0x1E8A4E))
        c.stroke(disc(0, y, 9.5), with: .color(ink), lineWidth: 2.4)
        var needles = Path()
        for k in 0..<16 {
            let a = Double(k) * .pi / 8 + 0.2
            needles.move(to: CGPoint(x: cos(a) * 15, y: y + sin(a) * 15)); needles.addLine(to: CGPoint(x: cos(a + 0.22) * 23, y: y + sin(a + 0.22) * 23))
        }
        c.stroke(needles, with: .color(Color(hex: 0x1A7A45)), style: StrokeStyle(lineWidth: 2, lineCap: .round))
        for (k, a) in [3.5, 4.35, 5.1, 5.95].enumerated() {
            shape(c, disc(cos(a) * 19.5, y + sin(a) * 19.5, 4.2), .color(Color(hex: k % 2 == 0 ? 0xFFD84D : 0xFF4D63)), StrokeStyle(lineWidth: 1.8))
        }
        ribbonBow(c, at: CGPoint(x: 0, y: y + 21), size: 0.78, light: 0xFF6B7D, main: 0xE4263D, tails: 15)
    }

    /// A satin bow: two loops, two tails and a knot.
    private static func ribbonBow(_ context: GraphicsContext, at o: CGPoint, size: Double, light: UInt32, main: UInt32, tails: Double) {
        var c = context
        c.translateBy(x: o.x, y: o.y); c.scaleBy(x: size, y: size)
        for s in [-1.0, 1.0] {
            shape(c, polygon([CGPoint(x: s * 2, y: 3), CGPoint(x: s * 21, y: 8 + tails), CGPoint(x: s * 13, y: 6 + tails), CGPoint(x: s * 8, y: 12 + tails)]), .color(Color(hex: main)))
        }
        for s in [-1.0, 1.0] {
            var loop = Path()
            loop.move(to: .zero)
            loop.addCurve(to: CGPoint(x: s * 31, y: -13), control1: CGPoint(x: s * 9, y: -12), control2: CGPoint(x: s * 20, y: -21))
            loop.addCurve(to: CGPoint(x: s * 31, y: 13), control1: CGPoint(x: s * 40, y: -5), control2: CGPoint(x: s * 40, y: 7))
            loop.addCurve(to: .zero, control1: CGPoint(x: s * 20, y: 19), control2: CGPoint(x: s * 9, y: 11))
            shape(c, loop, .color(Color(hex: main)))
            var sheen = Path()
            sheen.move(to: CGPoint(x: s * 12, y: -6)); sheen.addQuadCurve(to: CGPoint(x: s * 28, y: -9), control: CGPoint(x: s * 21, y: -12))
            c.stroke(sheen, with: .color(Color(hex: light)), style: StrokeStyle(lineWidth: 4, lineCap: .round))
        }
        shape(c, box(-7, -8, 7, 8, r: 5), .color(Color(hex: light)))
    }

    /// Deep snow on the end: heaped on a standing pipe, clinging to a
    /// hanging one.
    private static func snowCap(_ p: Pen) {
        let snow = p.hangs
            ? ooze(top: -30, base: -12, half: lip, drips: [(-34, 8), (-17, 12), (0, 7), (17, 12), (34, 8)], corner: 11)
            : ooze(top: 0, base: 20, half: lip, drips: [(-34, 13), (-17, 22), (0, 11), (17, 24), (34, 12)], corner: 15)
        let top = p.hangs ? -30.0 : 0
        p.c.fill(snow.offsetBy(dx: 0, dy: 5), with: .color(ink.opacity(0.18)))
        shape(p.c, snow, .linearGradient(Gradient(stops: [.init(color: .white, location: 0.45), .init(color: Color(hex: 0xBFDcFA), location: 1)]),
                                         startPoint: CGPoint(x: 0, y: top), endPoint: CGPoint(x: 0, y: top + 42)))
        for (x, dy) in [(-22.0, 11.0), (6.0, 15.0), (27.0, 10.0)] {
            let k = 0.4 + 0.6 * abs(sin(p.t * 2 + x))
            p.c.fill(MascotArt.star(5.5 * k).offsetBy(dx: x, dy: top + dy), with: .color(Color(hex: 0x8CC4F5)))
        }
    }

    // MARK: - Valentine's: satin, hearts and a big bow

    private static func valentine(_ p: Pen) {
        p.m.fill(p.shaft(from: 10), with: .color(Color(hex: 0xFF7FA9)))
        let art = p.inside(from: 10)
        for x in [-21.0, 7.0] { art.along.fill(Path(CGRect(x: x, y: 0, width: 14, height: p.length + 20)), with: .color(Color(hex: 0xFFA3C1))) }
        gloss(p, from: 10)
        for s in p.every(62, from: 92, past: 20) {
            let big = s.i % 2 == 0, y = p.y(s.d)
            // Beating, one after another.
            let beat = 1 + 0.12 * pow(max(0, sin(p.t * 4.4 - Double(s.i) * 0.9)), 3)
            if big {
                heart(p.c, at: CGPoint(x: 0, y: y), size: 23 * beat, light: 0xFF7A92, main: 0xE8274F)
            } else {
                heart(p.c, at: CGPoint(x: -15, y: y - 5), size: 11 * beat, light: 0xFFFFFF, main: 0xFFF0F5)
                heart(p.c, at: CGPoint(x: 15, y: y + 7), size: 11 * beat, light: 0xFFFFFF, main: 0xFFF0F5)
            }
        }
        // Lace under a red band, tied with a bow.
        lumps(p.c, stride(from: -36.0, through: 36.0, by: 12.0).map { (x: $0, y: p.y(36), r: 7.4) }, fill: .white, shade: Color(hex: 0xFFD6E3))
        for x in stride(from: -36.0, through: 36.0, by: 12.0) { p.c.fill(disc(x, p.y(38), 2.3), with: .color(Color(hex: 0xFF7FA9))) }
        cap(p, to: 36, 0xFF6B85, 0xE8274F, 0xBF1640)
        ribbonBow(p.c, at: CGPoint(x: 0, y: p.y(19)), size: 1, light: 0xFFFFFF, main: 0xFFD3E0, tails: p.hangs ? 5 : 16)
        heart(p.c, at: CGPoint(x: 0, y: p.y(19)), size: 11, light: 0xFF7A92, main: 0xE8274F)
    }

    private static func heart(_ c: GraphicsContext, at o: CGPoint, size s: Double, light: UInt32, main: UInt32) {
        var h = Path()
        h.move(to: CGPoint(x: 0, y: s * 0.86))
        h.addCurve(to: CGPoint(x: 0, y: -s * 0.42), control1: CGPoint(x: -s * 1.72, y: -s * 0.10), control2: CGPoint(x: -s * 0.72, y: -s * 1.32))
        h.addCurve(to: CGPoint(x: 0, y: s * 0.86), control1: CGPoint(x: s * 0.72, y: -s * 1.32), control2: CGPoint(x: s * 1.72, y: -s * 0.10))
        h.closeSubpath()
        var at = c
        at.translateBy(x: o.x, y: o.y)
        shape(at, h, .color(Color(hex: main)), StrokeStyle(lineWidth: max(1.8, min(2.8, s * 0.17)), lineJoin: .round))
        if s > 14 { at.fill(oval(-s * 0.5, -s * 0.36, s * 0.2, s * 0.15), with: .color(Color(hex: light))) }
    }

    // MARK: - Halloween: a haunted tower with a pumpkin on it

    private static func hauntedTower(_ p: Pen) {
        p.m.fill(p.shaft(from: 40), with: down([Color(hex: 0x8358C9), Color(hex: 0x5B3AA0), Color(hex: 0x3E2478)], 40, max(300, p.length)))
        let art = p.inside(from: 40)
        // Big old stones, a few lighter than the rest.
        var joints = Path()
        for s in p.every(26, from: 78) {
            let odd = s.i % 2 == 0
            joints.move(to: CGPoint(x: -core, y: s.d)); joints.addLine(to: CGPoint(x: core, y: s.d))
            for x in odd ? [-12.0, 16.0] : [-24.0, 2.0, 26.0] { joints.move(to: CGPoint(x: x, y: s.d)); joints.addLine(to: CGPoint(x: x, y: s.d + 26)) }
            if p.rnd(s.i) > 0.55 { art.along.fill(box(odd ? -11 : 3, s.d + 1, odd ? 15 : 25, s.d + 25, r: 2), with: .color(.white.opacity(0.10))) }
        }
        art.along.stroke(joints, with: .color(Color(hex: 0x2C1657).opacity(0.55)), lineWidth: 2.2)
        gloss(p, from: 40, shine: 0.22)
        for s in p.every(128, from: 142, past: 40) { hauntedWindow(p, at: p.y(s.d), index: s.i + p.seed) }
        cap(p, from: 58, to: 78, 0xB18BEB, 0x7A4FC4, 0x5A35A0)

        // Slime from under the pumpkin, always running down.
        let wave = 3 * sin(p.t * 1.7 + Double(p.seed))
        let slime = p.hangs
            ? ooze(top: -82, base: -66, half: lip + 1, drips: [(-34, 10 - wave), (-17, 5), (0, 8 + wave), (17, 5), (34, 12 - wave)])
            : ooze(top: 54, base: 68, half: lip + 1, drips: [(-34, 20 + wave), (-17, 9), (0, 31 - wave), (17, 12), (34, 24 + wave)])
        shape(p.c, slime, down([Color(hex: 0xC8FF5E), Color(hex: 0x6CCB26)], p.hangs ? -82 : 54, p.hangs ? -50 : 96))
        let shineY = p.hangs ? -75.0 : 63
        for (x, r) in [(-30.0, 3.4), (-21.0, 1.9), (20.0, 2.8)] { p.c.fill(disc(x, shineY, r), with: .color(.white.opacity(0.85))) }
        pumpkin(p, y: p.y(31))
    }

    private static func pumpkin(_ p: Pen, y: Double) {
        let c = p.c
        var stalk = Path()
        stalk.move(to: CGPoint(x: 0, y: y - 24)); stalk.addQuadCurve(to: CGPoint(x: 8, y: y - 34), control: CGPoint(x: 1, y: y - 32))
        c.stroke(stalk, with: .color(ink), style: StrokeStyle(lineWidth: 12, lineCap: .round))
        c.stroke(stalk, with: .color(Color(hex: 0x6CAF35)), style: StrokeStyle(lineWidth: 7, lineCap: .round))
        var body = Path()
        for (x, rx, ry) in [(-23.0, 20.0, 27.0), (23.0, 20.0, 27.0), (0.0, 24.0, 29.0)] { body.addPath(oval(x, y, rx, ry)) }
        c.stroke(body, with: .color(ink), lineWidth: 5.6)
        c.fill(body, with: .color(Color(hex: 0xFF8A1F)))
        c.fill(oval(23, y, 20, 27), with: .color(Color(hex: 0xE96A10)))
        c.fill(oval(0, y, 24, 29), with: .color(Color(hex: 0xFF9A33)))
        var ribs = Path()
        for s in [-1.0, 1.0] { ribs.move(to: CGPoint(x: s * 15, y: y - 22)); ribs.addQuadCurve(to: CGPoint(x: s * 15, y: y + 22), control: CGPoint(x: s * 31, y: y)) }
        c.stroke(ribs, with: .color(Color(hex: 0xC9500A).opacity(0.75)), style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
        c.fill(oval(-27, y - 13, 5, 7), with: .color(.white.opacity(0.5)))
        // The candle inside flickers.
        let flicker = 0.8 + 0.2 * sin(p.t * 11) * sin(p.t * 6.3 + p.rnd(3) * 6)
        c.fill(disc(0, y + 2, 38), with: .radialGradient(Gradient(colors: [Color(hex: 0xFFF08A).opacity(0.75 * flicker), Color(hex: 0xFFD43C).opacity(0)]),
                                                         center: CGPoint(x: 0, y: y + 2), startRadius: 3, endRadius: 38))
        var cut = Path()
        for s in [-1.0, 1.0] { cut.addPath(polygon([CGPoint(x: s * 24, y: y - 1), CGPoint(x: s * 17, y: y - 15), CGPoint(x: s * 7, y: y - 1)])) }
        cut.addPath(polygon([CGPoint(x: 0, y: y - 1), CGPoint(x: 4, y: y + 5), CGPoint(x: -4, y: y + 5)]))
        cut.addPath(polygon([CGPoint(x: -26, y: y + 7), CGPoint(x: -15, y: y + 11), CGPoint(x: -10, y: y + 8), CGPoint(x: -5, y: y + 12), CGPoint(x: 5, y: y + 12), CGPoint(x: 10, y: y + 8),
                             CGPoint(x: 15, y: y + 11), CGPoint(x: 26, y: y + 7), CGPoint(x: 17, y: y + 20), CGPoint(x: 8, y: y + 18), CGPoint(x: 0, y: y + 23), CGPoint(x: -8, y: y + 18), CGPoint(x: -17, y: y + 20)]))
        shape(c, cut, down([Color(hex: 0xFFFBC4), Color(hex: 0xFFD02E)], y - 14, y + 22), fine)
    }

    private static func hauntedWindow(_ p: Pen, at y: Double, index: Int) {
        let c = p.c
        var arch = Path()
        arch.move(to: CGPoint(x: -17, y: y + 24)); arch.addLine(to: CGPoint(x: -17, y: y - 6))
        arch.addCurve(to: CGPoint(x: 17, y: y - 6), control1: CGPoint(x: -17, y: y - 30), control2: CGPoint(x: 17, y: y - 30))
        arch.addLine(to: CGPoint(x: 17, y: y + 24)); arch.closeSubpath()
        let flicker = 0.85 + 0.15 * sin(p.t * 7 + Double(index) * 2)
        c.fill(disc(0, y, 40), with: .radialGradient(Gradient(colors: [Color(hex: 0xFFC94A).opacity(0.55 * flicker), Color(hex: 0xFFC94A).opacity(0)]), center: CGPoint(x: 0, y: y), startRadius: 12, endRadius: 40))
        shape(c, arch, down([Color(hex: 0xFFF2A0), Color(hex: 0xFFB02E)], y - 24, y + 24), StrokeStyle(lineWidth: 4.4, lineJoin: .round))
        var room = c
        room.clip(to: arch)
        if index % 2 == 0 {
            // A ghost drifting past.
            let x = 5 * sin(p.t * 1.6 + Double(index))
            var ghost = Path()
            ghost.move(to: CGPoint(x: x - 11, y: y + 18)); ghost.addLine(to: CGPoint(x: x - 11, y: y - 1))
            ghost.addCurve(to: CGPoint(x: x + 11, y: y - 1), control1: CGPoint(x: x - 11, y: y - 19), control2: CGPoint(x: x + 11, y: y - 19))
            ghost.addLine(to: CGPoint(x: x + 11, y: y + 18))
            for k in 0..<3 { let r = x + 11 - Double(k) * 7.33; ghost.addQuadCurve(to: CGPoint(x: r - 7.33, y: y + 18), control: CGPoint(x: r - 3.6, y: y + (k % 2 == 0 ? 11 : 12))) }
            ghost.closeSubpath()
            shape(room, ghost, .color(.white), fine)
            for s in [-4.0, 4.0] { room.fill(oval(x + s, y - 2, 2, 2.8), with: .color(ink)) }
            room.fill(oval(x, y + 5, 2, 2.6), with: .color(ink))
        } else {
            // A cat on the sill.
            var cat = Path()
            cat.addPath(oval(0, y + 20, 12, 13))
            cat.addPath(oval(0, y + 2, 10, 9))
            for s in [-1.0, 1.0] { cat.addPath(polygon([CGPoint(x: s * 9.5, y: y), CGPoint(x: s * 9, y: y - 13), CGPoint(x: s * 1.5, y: y - 6)])) }
            room.fill(cat, with: .color(Color(hex: 0x2C1657)))
            for s in [-1.0, 1.0] { room.fill(oval(s * 4.2, y + 1, 2.2, max(0.5, 2.8 * blink(p))), with: .color(Color(hex: 0xC8FF5E))) }
        }
    }

    // MARK: - Easter: a painted egg with a chick hatching

    private static func paintedEgg(_ p: Pen) {
        let colors: [UInt32] = [0xFFA9CC, 0xFFE37D, 0x9DEAC2, 0xCDB6FF, 0xA5DDFF]
        let art = p.inside(from: 40)
        let tall = 42.0
        for s in p.every(tall, from: 40) {
            let k = s.i + p.seed, y0 = min(p.y(s.d), p.y(s.d + tall)), mid = y0 + tall / 2
            art.up.fill(Path(CGRect(x: -core, y: y0, width: 2 * core, height: tall)), with: .color(Color(hex: colors[k % 5])))
            switch k % 4 {
            case 0:
                var zig = Path()
                for j in 0...8 { let q = CGPoint(x: -40 + Double(j) * 10, y: mid + (j % 2 == 0 ? 8 : -8)); if j == 0 { zig.move(to: q) } else { zig.addLine(to: q) } }
                art.up.stroke(zig, with: .color(.white), style: StrokeStyle(lineWidth: 7.5, lineJoin: .round))
            case 1:
                for (j, x) in [-23.0, 0.0, 23.0].enumerated() { art.up.fill(disc(x, mid, 7.6), with: .color(Color(hex: j == 1 ? 0xFFFFFF : 0xFF7DB0))) }
            case 2:
                for x in [-21.0, 5.0, 31.0] { bloom(art.up, at: CGPoint(x: x, y: mid), r: 11, petal: .white, heart: Color(hex: 0xFFC93C), spin: 0.3, outline: false) }
            default:
                var wave = Path()
                wave.move(to: CGPoint(x: -40, y: mid))
                for j in 0..<4 { let x = -40 + Double(j) * 20; wave.addQuadCurve(to: CGPoint(x: x + 20, y: mid), control: CGPoint(x: x + 10, y: mid + (j % 2 == 0 ? 17 : -17))) }
                art.up.stroke(wave, with: .color(Color(hex: 0xFFF6C9)), style: StrokeStyle(lineWidth: 7, lineCap: .round))
            }
            art.up.fill(Path(CGRect(x: -core, y: y0 - 2.4, width: 2 * core, height: 4.8)), with: .color(.white))
        }
        gloss(p, from: 40)
        chick(p)
    }

    private static func chick(_ p: Pen) {
        let c = p.c
        let peek = 1.5 * sin(p.t * 2.4 + Double(p.seed))
        // Top of the head, in the upright frame.
        let top = p.hangs ? -53.0 : 2 + peek + 1.5
        let body = box(-39, top, 39, top + 66, r: 25)
        func drawBody() {
            var tuft = Path()
            for (x, dx, dy) in [(-3.0, -7.0, -6.0), (0.0, 0.0, -8.0), (3.0, 7.0, -6.0)] { tuft.move(to: CGPoint(x: x, y: top + 3)); tuft.addLine(to: CGPoint(x: x + dx, y: top + dy)) }
            if !p.hangs {
                c.stroke(tuft, with: .color(ink), style: StrokeStyle(lineWidth: 8.4, lineCap: .round))
                c.stroke(tuft, with: .color(Color(hex: 0xFFDB4D)), style: StrokeStyle(lineWidth: 3.6, lineCap: .round))
            }
            shape(c, body, .linearGradient(Gradient(stops: [.init(color: Color(hex: 0xFFE36B), location: 0.5), .init(color: Color(hex: 0xF9C233), location: 1)]),
                                           startPoint: CGPoint(x: -20, y: top), endPoint: CGPoint(x: 40, y: top + 40)))
            let eyes = top + (p.hangs ? 29 : 21)
            face(c, y: eyes, apart: 15, r: 4.6, blink: blink(p))
            let beak = polygon([CGPoint(x: -6.5, y: eyes + 4), CGPoint(x: 0, y: eyes + 0.5), CGPoint(x: 6.5, y: eyes + 4), CGPoint(x: 0, y: eyes + 11)])
            shape(c, beak, .color(Color(hex: 0xFF8E2B)), StrokeStyle(lineWidth: 2, lineJoin: .round))
        }
        // The shell: a cup below the chick, or its hat when hanging.
        var shell = Path()
        let teeth = 8
        if p.hangs {
            shell.move(to: CGPoint(x: -lip, y: -39))
            shell.addCurve(to: CGPoint(x: 0, y: -78), control1: CGPoint(x: -lip - 1, y: -64), control2: CGPoint(x: -28, y: -78))
            shell.addCurve(to: CGPoint(x: lip, y: -39), control1: CGPoint(x: 28, y: -78), control2: CGPoint(x: lip + 1, y: -64))
            for k in 1...teeth { shell.addLine(to: CGPoint(x: lip - Double(k) * 2 * lip / Double(teeth), y: k % 2 == 1 ? -29 : -39)) }
        } else {
            shell.move(to: CGPoint(x: lip, y: 39))
            shell.addCurve(to: CGPoint(x: 0, y: 80), control1: CGPoint(x: lip + 1, y: 66), control2: CGPoint(x: 28, y: 80))
            shell.addCurve(to: CGPoint(x: -lip, y: 39), control1: CGPoint(x: -28, y: 80), control2: CGPoint(x: -lip - 1, y: 66))
            for k in 1...teeth { shell.addLine(to: CGPoint(x: -lip + Double(k) * 2 * lip / Double(teeth), y: k % 2 == 1 ? 47 : 37)) }
        }
        shell.closeSubpath()
        drawBody()
        shape(c, shell, .color(Color(hex: 0xFFFDF6)))
        var paint = c
        paint.clip(to: shell)
        let mid = p.hangs ? -53.0 : 60
        for (x, dy, r, color) in [(-27.0, 0.0, 6.5, 0xFF9CC4), (-8.0, 8.0, 5.0, 0x9BD9FF), (9.0, -3.0, 6.0, 0xB79BFF), (28.0, 3.0, 5.5, 0x7FE0B0)] as [(Double, Double, Double, UInt32)] {
            paint.fill(disc(x, mid + (p.hangs ? -dy : dy), r), with: .color(Color(hex: color)))
        }
        paint.fill(Path(CGRect(x: 24, y: -90, width: 30, height: 200)), with: .color(ink.opacity(0.10)))
    }

    // MARK: - Lunar New Year: a gold dragon round a red pillar

    private static func dragonPillar(_ p: Pen) {
        let start = p.hangs ? 50.0 : 10.0
        p.m.fill(p.shaft(from: start), with: down([Color(hex: 0xE8283F), Color(hex: 0xC2142F)], 0, max(300, p.length)))
        let art = p.inside(from: start)
        // Little gold clouds on the lacquer.
        for s in p.every(92, from: 104) {
            let x = s.i % 2 == 0 ? 15.0 : -13.0, y = p.y(s.d)
            var cloud = Path()
            for (dx, dy, r) in [(-8.0, 1.0, 5.0), (0.0, -3.0, 6.5), (8.0, 1.0, 5.0)] { cloud.addPath(disc(x + dx, y + dy, r)) }
            art.up.fill(cloud, with: .color(Color(hex: 0xFFB93C).opacity(0.55)))
        }
        // The body winds round, so only the turns in front show.
        for s in p.every(92, from: 150) {
            let y = p.y(s.d)
            func on(_ u: Double) -> CGPoint { CGPoint(x: -48 + 96 * u, y: y + 34 - 68 * u + 9 * sin(u * 2 * .pi)) }
            var spine = Path()
            for k in 0...24 { let q = on(Double(k) / 24); if k == 0 { spine.move(to: q) } else { spine.addLine(to: q) } }
            // Fins along the back.
            for k in 1..<12 {
                let q = on(Double(k) / 12)
                shape(art.up, polygon([CGPoint(x: q.x - 9, y: q.y - 9), CGPoint(x: q.x - 5, y: q.y - 25), CGPoint(x: q.x + 6, y: q.y - 13)]), .color(Color(hex: 0x23B7A4)), StrokeStyle(lineWidth: 2, lineJoin: .round))
            }
            art.up.stroke(spine, with: .color(ink), lineWidth: 35.6)
            art.up.stroke(spine, with: .color(Color(hex: 0xFFC636)), lineWidth: 30)
            art.up.stroke(spine.offsetBy(dx: 0, dy: 10), with: .color(Color(hex: 0xFFEBA6)), lineWidth: 8)
            var scales = Path()
            for k in 0..<13 {
                let q = on((Double(k) + 0.5) / 13)
                for row in 0..<2 {
                    let o = CGPoint(x: q.x + (row == 0 ? 0 : 3.6), y: q.y - 9 + Double(row) * 9)
                    scales.move(to: CGPoint(x: o.x - 1, y: o.y - 5)); scales.addQuadCurve(to: CGPoint(x: o.x - 1, y: o.y + 5), control: CGPoint(x: o.x - 8, y: o.y))
                }
            }
            art.up.stroke(scales, with: .color(Color(hex: 0xD9860F)), style: StrokeStyle(lineWidth: 2, lineCap: .round))
        }
        gloss(p, from: start, shine: 0.32)
        if p.hangs { lantern(p) } else { dragonHead(p) }
    }

    private static func dragonHead(_ p: Pen) {
        cap(p, to: 20, 0xFFEFA8, 0xFFC636, 0xE09A1A)
        var key = Path()
        for x in stride(from: -34.0, through: 26.0, by: 15.0) {
            key.addLines([CGPoint(x: x, y: 15), CGPoint(x: x, y: 7), CGPoint(x: x + 9, y: 7), CGPoint(x: x + 9, y: 12), CGPoint(x: x + 4.5, y: 12)])
        }
        p.c.stroke(key, with: .color(Color(hex: 0xC2142F)), style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))

        var c = p.c
        c.translateBy(x: 0, y: 58 + 1.4 * sin(p.t * 2))
        // Mane, horns, then the face over them.
        lumps(c, [(-31, -10, 10), (-35, 5, 9.5), (-29, 18, 9), (31, -10, 10), (35, 5, 9.5), (29, 18, 9)], fill: Color(hex: 0x34CDB8), shade: Color(hex: 0x1B9C8C))
        for s in [-1.0, 1.0] {
            var horn = Path()
            horn.move(to: CGPoint(x: s * 13, y: -20)); horn.addQuadCurve(to: CGPoint(x: s * 24, y: -35), control: CGPoint(x: s * 14, y: -32))
            c.stroke(horn, with: .color(ink), style: StrokeStyle(lineWidth: 12.4, lineCap: .round))
            c.stroke(horn, with: .color(Color(hex: 0xFFF3D0)), style: StrokeStyle(lineWidth: 7, lineCap: .round))
        }
        shape(c, box(-29, -26, 29, 22, r: 21), .color(Color(hex: 0xFFC636)))
        for (x, r) in [(-6.0, 3.4), (6.0, 3.4), (0.0, 4.2)] { c.fill(disc(x, -19, r), with: .color(Color(hex: 0xE8283F))) }
        shape(c, box(-24, 2, 24, 27, r: 12), .color(Color(hex: 0xFFE9A0)))
        for s in [-1.0, 1.0] {
            c.fill(oval(s * 8, 9, 2.6, 2), with: .color(ink))
            c.fill(polygon([CGPoint(x: s * 15, y: 17), CGPoint(x: s * 9, y: 18.4), CGPoint(x: s * 12, y: 24)]), with: .color(.white))
            var whisker = Path()
            let sway = 3 * sin(p.t * 2.6 + s)
            whisker.move(to: CGPoint(x: s * 21, y: 11)); whisker.addCurve(to: CGPoint(x: s * 40, y: 28 + sway), control1: CGPoint(x: s * 33, y: 7), control2: CGPoint(x: s * 32, y: 27))
            c.stroke(whisker, with: .color(ink), style: StrokeStyle(lineWidth: 5.4, lineCap: .round))
            c.stroke(whisker, with: .color(Color(hex: 0xFFF3D0)), style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
        }
        var smile = Path()
        smile.move(to: CGPoint(x: -15, y: 16)); smile.addQuadCurve(to: CGPoint(x: 15, y: 16), control: CGPoint(x: 0, y: 22))
        c.stroke(smile, with: .color(ink), style: fine)
        face(c, y: -7, apart: 14, r: 5, blink: blink(p), blush: 0xFF8A5C)
    }

    private static func lantern(_ p: Pen) {
        let c = p.c
        let sway = 2.5 * sin(p.t * 2.2 + Double(p.seed))
        for x in stride(from: -18.0, through: 18.0, by: 9.0) {
            var tassel = Path(); tassel.move(to: CGPoint(x: x, y: -8)); tassel.addLine(to: CGPoint(x: x + sway, y: 5))
            c.stroke(tassel, with: .color(ink), style: StrokeStyle(lineWidth: 8, lineCap: .round))
            c.stroke(tassel, with: .color(Color(hex: 0xFFC636)), style: StrokeStyle(lineWidth: 4, lineCap: .round))
        }
        let glow = 0.8 + 0.2 * sin(p.t * 2.4)
        let paper = Path(roundedRect: CGRect(x: -lip, y: -78, width: 2 * lip, height: 68), cornerSize: CGSize(width: 32, height: 29), style: .continuous)
        c.fill(paper, with: .radialGradient(Gradient(stops: [.init(color: Color(hex: 0xFFE07A), location: 0), .init(color: Color(hex: 0xFF6A3C), location: 0.45 * glow + 0.1), .init(color: Color(hex: 0xEE2C44), location: 1)]),
                                            center: CGPoint(x: 0, y: -44), startRadius: 4, endRadius: 46))
        var ribs = Path()
        for x in [32.0, 17.0] { ribs.addPath(oval(0, -44, x, 34)) }
        c.stroke(ribs, with: .color(Color(hex: 0xB31029).opacity(0.7)), lineWidth: 2)
        c.fill(oval(-29, -58, 4, 8), with: .color(.white.opacity(0.6)))
        c.stroke(paper, with: .color(ink), style: edge)
        // "Good luck".
        let luck = Text(verbatim: "福").font(.system(size: 34, weight: .heavy))
        for (dx, dy) in [(-1.6, 0.0), (1.6, 0.0), (0.0, -1.6), (0.0, 1.6)] { c.draw(luck.foregroundColor(Color(hex: 0x8A0F22)), at: CGPoint(x: dx, y: -44 + dy)) }
        c.draw(luck.foregroundColor(Color(hex: 0xFFE9A0)), at: CGPoint(x: 0, y: -44))
        for y in [-80.0, -12.0] { shape(c, box(-28, y - 5, 28, y + 6, r: 5), .color(Color(hex: 0xFFC636))); c.fill(box(-22, y - 2, 4, y + 0.6, r: 1.2), with: .color(.white.opacity(0.75))) }
    }

    // MARK: - New Year: gold and midnight, with fireworks

    private static func midnight(_ p: Pen) {
        p.m.fill(p.shaft(from: 10), with: down([Color(hex: 0x4B3FB0), Color(hex: 0x241B66), Color(hex: 0x150F47)], 0, max(320, p.length)))
        let art = p.inside(from: 10)
        for i in 0..<Int(p.length / 13) + 1 {
            let k = 0.35 + 0.65 * abs(sin(p.t * 1.7 + p.rnd(i + 40) * 9))
            art.along.fill(disc(p.rnd(i) * 64 - 32, 44 + Double(i) * 13, 0.8 + 1.1 * p.rnd(i + 90)), with: .color(.white.opacity(k)))
        }
        for s in p.every(104, from: 92) { firework(art.up, at: CGPoint(x: s.i % 2 == 0 ? 4 : -5, y: p.y(s.d)), p: p, index: s.i) }
        // A gold fan between every two fireworks.
        for s in p.every(104, from: 144) {
            var fan = Path()
            for r in [35.0, 25.0, 15.0] {
                fan.move(to: CGPoint(x: -r, y: s.d + 12)); fan.addCurve(to: CGPoint(x: r, y: s.d + 12), control1: CGPoint(x: -r, y: s.d + 12 - r * 1.34), control2: CGPoint(x: r, y: s.d + 12 - r * 1.34))
            }
            for a in [-0.9, -0.45, 0.0, 0.45, 0.9] { fan.move(to: CGPoint(x: sin(a) * 15, y: s.d + 12 - cos(a) * 15)); fan.addLine(to: CGPoint(x: sin(a) * 34, y: s.d + 12 - cos(a) * 34)) }
            fan.move(to: CGPoint(x: -core, y: s.d + 12)); fan.addLine(to: CGPoint(x: core, y: s.d + 12))
            art.along.stroke(fan, with: .color(Color(hex: 0xFFCB45)), style: StrokeStyle(lineWidth: 3, lineCap: .round))
        }
        gloss(p, from: 10, shine: 0.28)
        // Fizzing over the edge.
        for (k, x) in [-26.0, 0.0, 26.0].enumerated() { sparks(p, at: CGPoint(x: x, y: 2), size: 13, phase: Double(k) * 2.2, color: Color(hex: [0xFFE27A, 0x8CF0F4, 0xFFA6CC][k])) }
        cap(p, from: 40, to: 48, half: 38, 0xFFF3C2, 0xFFCB45, 0xD9961A)
        cap(p, from: 27, to: 41, half: 40, 0xFF9CC4, 0xF0477F, 0xB92A5E)
        cap(p, to: 28, 0xFFF3C2, 0xFFCB45, 0xD9961A)
        for (k, x) in [-29.0, 0.0, 29.0].enumerated() {
            shape(p.m, MascotArt.star(k == 1 ? 12.5 : 9.5).offsetBy(dx: x, dy: 15), .color(k == 1 ? .white : Color(hex: 0x4B3FB0)), StrokeStyle(lineWidth: 2, lineJoin: .round))
        }
    }

    private static func firework(_ c: GraphicsContext, at o: CGPoint, p: Pen, index: Int) {
        let colors: [UInt32] = [0xFF6FA8, 0x5CE1E6, 0xFFD84D, 0xB79BFF]
        let k = (p.t * 0.55 + p.rnd(index + 20)).truncatingRemainder(dividingBy: 1)
        let open = 1 - pow(1 - min(1, k * 1.7), 3), fade = k < 0.6 ? 1 : max(0.25, 1 - (k - 0.6) * 1.9)
        let color = Color(hex: colors[(index + p.seed) % 4])
        c.fill(disc(o.x, o.y, 36), with: .radialGradient(Gradient(colors: [color.opacity(0.4 * fade), color.opacity(0)]), center: o, startRadius: 0, endRadius: 36))
        var rays = Path(), tips = Path()
        for j in 0..<12 {
            let a = Double(j) * .pi / 6, far = (j % 2 == 0 ? 31.0 : 21.0) * (0.35 + 0.65 * open)
            rays.move(to: CGPoint(x: o.x + cos(a) * far * 0.42, y: o.y + sin(a) * far * 0.42)); rays.addLine(to: CGPoint(x: o.x + cos(a) * far * 0.84, y: o.y + sin(a) * far * 0.84))
            tips.addPath(disc(o.x + cos(a) * far, o.y + sin(a) * far, j % 2 == 0 ? 2.6 : 2))
        }
        c.stroke(rays, with: .color(color.opacity(fade)), style: StrokeStyle(lineWidth: 3.2, lineCap: .round))
        c.fill(tips, with: .color(.white.opacity(fade)))
    }

    /// A fizzing burst; `at` is in mouth coordinates.
    private static func sparks(_ p: Pen, at o: CGPoint, size: Double, phase: Double, color: Color) {
        var rays = Path()
        for k in 0..<9 {
            let a = Double(k) * 0.7 + phase + floor(p.t * 14) * 0.9
            let r = size * (0.45 + 0.55 * abs(sin(a * 3.1 + p.t * 11)))
            rays.move(to: CGPoint(x: o.x + cos(a) * 2, y: o.y + sin(a) * 2)); rays.addLine(to: CGPoint(x: o.x + cos(a) * r, y: o.y + sin(a) * r))
        }
        p.m.stroke(rays, with: .color(color), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
    }

    // MARK: - Winter: a glacier with the northern lights inside

    private static func glacier(_ p: Pen) {
        let start = p.hangs ? 40.0 : 10.0
        p.m.fill(p.shaft(from: start), with: down([Color(hex: 0x8FE0FF), Color(hex: 0x3E9BEF), Color(hex: 0x2A5BC8)], 0, max(300, p.length)))
        let art = p.inside(from: start)
        // Northern lights, slowly waving.
        for (k, color) in ([0x6BFFD0, 0xB48CFF, 0x7DF5FF] as [UInt32]).enumerated() {
            let shift = Double(k) * 2.1
            func x(_ d: Double) -> Double { -14 + 14 * Double(k) + 13 * sin(d / 38 + p.t * 0.8 + shift) + 5 * sin(d / 17 - p.t * 1.1 + shift) }
            var band = Path()
            band.move(to: CGPoint(x: x(start), y: start))
            for d in stride(from: start, through: p.length + 24, by: 12) { band.addLine(to: CGPoint(x: x(d), y: d)) }
            art.along.stroke(band, with: .color(Color(hex: color).opacity(0.22)), style: StrokeStyle(lineWidth: 24, lineJoin: .round))
            art.along.stroke(band, with: .color(Color(hex: color).opacity(0.38)), style: StrokeStyle(lineWidth: 9, lineJoin: .round))
        }
        // Clean planes of light in the ice.
        for s in p.every(118, from: 34) {
            let lean = p.rnd(s.i) > 0.5 ? 1.0 : -1.0
            art.along.fill(polygon([CGPoint(x: -core, y: s.d + 18), CGPoint(x: core, y: s.d + 18 - 40 * lean), CGPoint(x: core, y: s.d + 32 - 40 * lean), CGPoint(x: -core, y: s.d + 44)]), with: .color(.white.opacity(0.22)))
            art.along.fill(polygon([CGPoint(x: -core, y: s.d + 50), CGPoint(x: core, y: s.d + 38 - 40 * lean), CGPoint(x: core, y: s.d + 43 - 40 * lean), CGPoint(x: -core, y: s.d + 57)]), with: .color(.white.opacity(0.22)))
        }
        // Snow falling.
        for i in 0..<Int(p.length / 24) + 1 {
            let far = p.length + 20, fall = (Double(i) * 24 + p.t * (12 + 9 * p.rnd(i))).truncatingRemainder(dividingBy: far)
            art.up.fill(disc(p.rnd(i + 30) * 60 - 30 + 3 * sin(p.t + Double(i)), p.hangs ? fall - far : fall, 1.3 + 1.3 * p.rnd(i + 60)), with: .color(.white.opacity(0.85)))
        }
        gloss(p, from: start, shine: 0.55)
        for s in p.every(116, from: 92, past: 30) { snowflake(p.c, at: CGPoint(x: 0, y: p.y(s.d)), r: s.i % 2 == 0 ? 25 : 18, spin: p.t * 0.25 + Double(s.i)) }

        if p.hangs {
            // Icicles come down to the gap from a crust of snow.
            for (x, w, h) in [(-34.0, 18.0, 34.0), (18.0, 20.0, 42.0), (-17.0, 20.0, 45.0), (34.0, 18.0, 31.0), (0.0, 20.0, 34.0)] { icicle(p.c, x: x, top: -46, width: w, height: h) }
            let crust = ooze(top: -56, base: -40, half: lip, drips: [(-34, 5), (-17, 9), (0, 5), (17, 9), (34, 5)], corner: 12)
            shape(p.c, crust, down([.white, .white, Color(hex: 0xBFDCFA)], -56, -30))
        } else {
            for (x, w, h) in [(-27.0, 15.0, 27.0), (-9.0, 15.0, 40.0), (10.0, 14.0, 25.0), (27.0, 15.0, 36.0)] { icicle(p.c, x: x, top: 20, width: w, height: h) }
            let drift = ooze(top: 0, base: 18, half: lip, drips: [(-34, 9), (-17, 15), (0, 8), (17, 15), (34, 9)], corner: 15)
            shape(p.c, drift, down([.white, .white, Color(hex: 0xBFDCFA)], 0, 34))
        }
        for (x, dy) in [(-24.0, 10.0), (4.0, 13.0), (26.0, 9.0)] {
            p.c.fill(MascotArt.star(3 + 3.5 * abs(sin(p.t * 2 + x))).offsetBy(dx: x, dy: (p.hangs ? -56 : 0) + dy), with: .color(Color(hex: 0x7FC1F7)))
        }
    }

    private static func icicle(_ c: GraphicsContext, x: Double, top: Double, width w: Double, height h: Double) {
        var i = Path()
        i.move(to: CGPoint(x: x - w / 2, y: top))
        i.addQuadCurve(to: CGPoint(x: x, y: top + h), control: CGPoint(x: x - w * 0.34, y: top + h * 0.55))
        i.addQuadCurve(to: CGPoint(x: x + w / 2, y: top), control: CGPoint(x: x + w * 0.34, y: top + h * 0.55))
        i.closeSubpath()
        shape(c, i, down([.white, Color(hex: 0x9BE0FF)], top, top + h), StrokeStyle(lineWidth: 2.4, lineJoin: .round))
        var light = Path(); light.move(to: CGPoint(x: x - w * 0.16, y: top + 8)); light.addLine(to: CGPoint(x: x - w * 0.08, y: top + h * 0.6))
        c.stroke(light, with: .color(.white), style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
    }

    private static func snowflake(_ c: GraphicsContext, at o: CGPoint, r: Double, spin: Double) {
        var f = Path()
        for k in 0..<6 {
            let a = Double(k) * .pi / 3 + spin
            f.move(to: o); f.addLine(to: CGPoint(x: o.x + cos(a) * r, y: o.y + sin(a) * r))
            for (at, arm) in [(0.5, 0.30), (0.78, 0.22)] {
                let b = CGPoint(x: o.x + cos(a) * r * at, y: o.y + sin(a) * r * at)
                for s in [-1.0, 1.0] { f.move(to: b); f.addLine(to: CGPoint(x: b.x + cos(a + s * 0.95) * r * arm, y: b.y + sin(a + s * 0.95) * r * arm)) }
            }
        }
        c.fill(disc(o.x, o.y, r * 1.5), with: .radialGradient(Gradient(colors: [.white.opacity(0.5), .white.opacity(0)]), center: o, startRadius: 0, endRadius: r * 1.5))
        c.stroke(f, with: .color(Color(hex: 0x1F4FA8)), style: StrokeStyle(lineWidth: r * 0.17 + 3.6, lineCap: .round, lineJoin: .round))
        c.stroke(f, with: .color(.white), style: StrokeStyle(lineWidth: r * 0.17, lineCap: .round, lineJoin: .round))
    }

    // MARK: - Spring: a giant flower stem in bloom

    private static func giantStem(_ p: Pen) {
        p.m.fill(p.shaft(from: 20), with: down([Color(hex: 0xB4EC7C), Color(hex: 0x6FCB5E), Color(hex: 0x3FA957)], 20, max(320, p.length)))
        let art = p.inside(from: 20)
        var veins = Path()
        for x in [-10.0, 6.0, 21.0] { veins.move(to: CGPoint(x: x, y: 20)); veins.addLine(to: CGPoint(x: x, y: p.length + 20)) }
        art.along.stroke(veins, with: .color(Color(hex: 0x2F8F4A).opacity(0.35)), lineWidth: 2.4)
        gloss(p, from: 20, shine: 0.45)
        for s in p.every(112, from: 128) {
            cap(p, from: s.d - 7, to: s.d + 7, half: 39, 0xDDF8A8, 0x9ADB62, 0x5DB64F)
            let side = (s.i + p.seed) % 2 == 0 ? -1.0 : 1.0, y = p.y(s.d)
            leaf(p.c, from: CGPoint(x: side * 4, y: y + 2), angle: side > 0 ? -0.55 : .pi + 0.55, size: 36)
            leaf(p.c, from: CGPoint(x: side * 4, y: y + 2), angle: side > 0 ? 0.35 : .pi - 0.35, size: 28)
            bloom(p.c, at: CGPoint(x: side * 2, y: y), r: 17, petal: .white, heart: Color(hex: 0xFFC93C), spin: 0.12 * sin(p.t * 1.4 + Double(s.i)))
            bee(p, near: p.y(s.d + 56), index: s.i)
        }
        // Leaves behind a thick garland.
        for (x, a) in [(-20.0, 2.5), (20.0, 0.64), (-6.0, 1.9), (6.0, 1.24)] as [(Double, Double)] {
            leaf(p.c, from: CGPoint(x: x, y: p.y(26)), angle: p.hangs ? -a : a, size: 30)
        }
        for (k, x) in [-30.0, 0.0, 30.0].enumerated() {
            bloom(p.c, at: CGPoint(x: x, y: p.y(33)), r: 16, petal: Color(hex: k == 1 ? 0xFFD9EA : 0xFFA6D0), heart: Color(hex: 0xFFC93C), spin: Double(k))
        }
        for (k, x) in [-27.0, 27.0, 0.0].enumerated() {
            bloom(p.c, at: CGPoint(x: x, y: p.y(k == 2 ? 19 : 17)), r: k == 2 ? 20 : 18, petal: Color(hex: [0xFF7DB8, 0xFFC1DD, 0xFF94C6][k]), heart: Color(hex: 0xFFC93C),
                  spin: Double(k) * 0.7 + 0.1 * sin(p.t * 1.8 + x))
        }
    }

    private static func leaf(_ context: GraphicsContext, from o: CGPoint, angle: Double, size s: Double) {
        var c = context
        c.translateBy(x: o.x, y: o.y); c.rotate(by: .radians(angle))
        var l = Path()
        l.move(to: .zero); l.addQuadCurve(to: CGPoint(x: s, y: 0), control: CGPoint(x: s * 0.42, y: -s * 0.55)); l.addQuadCurve(to: .zero, control: CGPoint(x: s * 0.42, y: s * 0.55)); l.closeSubpath()
        shape(c, l, .color(Color(hex: 0x4FBF5E)), fine)
        var rib = Path(); rib.move(to: CGPoint(x: s * 0.12, y: 0)); rib.addLine(to: CGPoint(x: s * 0.78, y: 0))
        c.stroke(rib, with: .color(Color(hex: 0x2B8443)), style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
    }

    private static func bloom(_ c: GraphicsContext, at o: CGPoint, r: Double, petal: Color, heart: Color, spin: Double, outline: Bool = true) {
        var petals = Path(), rim = Path(), creases = Path()
        for k in 0..<5 {
            let a = Double(k) * 2 * .pi / 5 + spin - .pi / 2
            petals.addPath(disc(o.x + cos(a) * r * 0.56, o.y + sin(a) * r * 0.56, r * 0.46))
            rim.addPath(disc(o.x + cos(a) * r * 0.56, o.y + sin(a) * r * 0.56, r * 0.46 + 2.2))
            creases.move(to: CGPoint(x: o.x + cos(a) * r * 0.36, y: o.y + sin(a) * r * 0.36)); creases.addLine(to: CGPoint(x: o.x + cos(a) * r * 0.66, y: o.y + sin(a) * r * 0.66))
        }
        if outline { c.fill(rim, with: .color(ink)) }
        c.fill(petals, with: .color(petal))
        c.fill(disc(o.x, o.y, r * 0.5), with: .color(petal))
        if outline { c.stroke(creases, with: .color(Color(hex: 0xD94C8E).opacity(0.4)), style: StrokeStyle(lineWidth: 1.8, lineCap: .round)) }
        c.fill(disc(o.x, o.y, r * 0.27), with: .color(heart))
        if outline { c.stroke(disc(o.x, o.y, r * 0.27), with: .color(ink), lineWidth: 1.8) }
    }

    private static func bee(_ p: Pen, near y: Double, index: Int) {
        var c = p.c
        let u = p.t * 1.1 + Double(index) * 2, going = cos(u) >= 0 ? 1.0 : -1.0
        c.translateBy(x: 13 * sin(u), y: y + 5 * sin(u * 2.3)); c.scaleBy(x: going, y: 1)
        let flap = 0.65 + 0.35 * sin(p.t * 40)
        for (x, a) in [(-3.0, -0.35), (4.0, 0.25)] {
            var w = c
            w.translateBy(x: x, y: -8); w.rotate(by: .radians(a))
            shape(w, oval(0, -7 * flap, 5.5, 9 * flap), .color(Color(hex: 0xE3F6FF)), StrokeStyle(lineWidth: 2))
        }
        let body = box(-15, -10, 14, 10, r: 10)
        c.fill(body, with: .color(Color(hex: 0xFFD23C)))
        var bands = c
        bands.clip(to: body)
        for x in [-9.0, -0.5] { bands.fill(Path(CGRect(x: x, y: -12, width: 5, height: 24)), with: .color(ink)) }
        c.stroke(body, with: .color(ink), style: fine)
        c.fill(disc(9, -2, 2.1), with: .color(ink))
        c.fill(oval(8.5, 4, 2.4, 1.5), with: .color(Color(hex: 0xFF9D7A)))
    }

    // MARK: - Summer: an ice cream in sunglasses

    private static func iceCream(_ p: Pen) {
        p.m.fill(p.shaft(from: 40), with: down([Color(hex: 0xFFC978), Color(hex: 0xF0A04B), Color(hex: 0xD98232)], 40, max(300, p.length)))
        let art = p.inside(from: 40)
        // The waffle: dark grooves with a light edge.
        var grid = Path()
        for s in p.every(24, from: -40, past: 130) {
            grid.move(to: CGPoint(x: -core, y: s.d)); grid.addLine(to: CGPoint(x: core, y: s.d + 58))
            grid.move(to: CGPoint(x: core, y: s.d)); grid.addLine(to: CGPoint(x: -core, y: s.d + 58))
        }
        art.along.stroke(grid.offsetBy(dx: 0, dy: p.hangs ? -2.4 : 2.4), with: .color(Color(hex: 0xFFE3A8).opacity(0.85)), lineWidth: 2)
        art.along.stroke(grid, with: .color(Color(hex: 0xB8631E)), lineWidth: 3)
        gloss(p, from: 40, shine: 0.35)

        let flavours: [(UInt32, UInt32, UInt32, UInt32)] = [(0xFF9CC4, 0xF0729F, 0xA8F0D2, 0x5CCDA2), (0x9BE9FF, 0x4FC3E8, 0xFFF0A8, 0xF2CB4B), (0xFFB87A, 0xF58A4B, 0xFF9CC4, 0xF0729F)]
        let f = flavours[(p.seed / 2) % flavours.count]
        let melt = 2.5 * sin(p.t * 1.5 + Double(p.seed))
        // A second scoop behind, melting down the cone.
        let back = p.hangs
            ? ooze(top: -78, base: -58, half: lip - 2, drips: [(-32, 5), (-16, 8), (0, 5), (16, 8), (32, 5)], corner: 13)
            : ooze(top: 40, base: 66, half: lip - 2, drips: [(-32, 12 + melt), (-16, 27 - melt), (0, 11), (16, 20 + melt), (32, 9)], corner: 12)
        p.c.fill(back.offsetBy(dx: 0, dy: p.hangs ? -5 : 5), with: .color(ink.opacity(0.18)))
        shape(p.c, back, down([Color(hex: f.2), Color(hex: f.2), Color(hex: f.3)], p.hangs ? -78 : 40, p.hangs ? -48 : 92))
        // The big one, wearing shades.
        let top = p.hangs ? -61.0 : 1.4
        let scoop = p.hangs
            ? ooze(top: top, base: -14, half: lip, drips: [(-34, 8), (-17, 13 + melt * 0.3), (0, 9), (17, 13 - melt * 0.3), (34, 8)], corner: 26)
            : ooze(top: top, base: 48, half: lip, drips: [(-34, 8), (-17, 14 + melt), (0, 7), (17, 18 - melt), (34, 8)], corner: 30)
        shape(p.c, scoop, down([Color(hex: f.0), Color(hex: f.0), Color(hex: f.1)], top, top + 62))
        p.c.fill(oval(-24, top + 9, 8, 3.6), with: .color(.white.opacity(0.75)))
        for (x, dy, a, color) in [(-33.0, 27.0, 0.4, 0xFFFFFF), (-6.0, 7.0, 1.2, 0xFFE27A), (12.0, 9.0, 2.6, 0xFFFFFF), (29.0, 14.0, 0.8, 0xFFE27A), (34.0, 38.0, 1.9, 0xFFFFFF), (-29.0, 43.0, 2.4, 0xFFE27A), (22.0, 46.0, 0.3, 0xFFFFFF)] as [(Double, Double, Double, UInt32)] {
            var s = Path(); s.move(to: CGPoint(x: x - cos(a) * 3, y: top + dy - sin(a) * 3)); s.addLine(to: CGPoint(x: x + cos(a) * 3, y: top + dy + sin(a) * 3))
            p.c.stroke(s, with: .color(Color(hex: color)), style: StrokeStyle(lineWidth: 3.4, lineCap: .round))
        }
        let eyes = top + 25
        for s in [-1.0, 1.0] {
            shape(p.c, box(s * 3, eyes - 8, s * 27, eyes + 8, r: 6.5), .color(ink))
            p.c.fill(polygon([CGPoint(x: s * 15 - 6, y: eyes + 4), CGPoint(x: s * 15 - 1, y: eyes - 5), CGPoint(x: s * 15 + 3, y: eyes - 5), CGPoint(x: s * 15 - 2, y: eyes + 4)]), with: .color(.white.opacity(0.65)))
        }
        var bridge = Path(); bridge.move(to: CGPoint(x: -4, y: eyes - 3)); bridge.addLine(to: CGPoint(x: 4, y: eyes - 3))
        bridge.move(to: CGPoint(x: -27, y: eyes - 3)); bridge.addLine(to: CGPoint(x: -39, y: eyes - 6)); bridge.move(to: CGPoint(x: 27, y: eyes - 3)); bridge.addLine(to: CGPoint(x: 39, y: eyes - 6))
        p.c.stroke(bridge, with: .color(ink), style: StrokeStyle(lineWidth: 4, lineCap: .round))
        var smile = Path(); smile.move(to: CGPoint(x: -8, y: eyes + 14)); smile.addQuadCurve(to: CGPoint(x: 8, y: eyes + 14), control: CGPoint(x: 0, y: eyes + 21))
        p.c.stroke(smile, with: .color(ink), style: StrokeStyle(lineWidth: 2.8, lineCap: .round))
    }

    // MARK: - Autumn: an old oak with an owl in it

    private static func oldOak(_ p: Pen) {
        p.m.fill(p.shaft(from: 16), with: down([Color(hex: 0xC98650), Color(hex: 0xA5653A), Color(hex: 0x7F4A2B)], 16, max(320, p.length)))
        let art = p.inside(from: 16)
        var bark = Path()
        for i in 0..<Int(p.length / 17) + 2 {
            let d = 40 + Double(i) * 17, x = -29 + 58 * p.rnd(i), tall = 22 + 26 * p.rnd(i + 40), bend = 8 * (p.rnd(i + 80) - 0.5)
            bark.move(to: CGPoint(x: x, y: d)); bark.addCurve(to: CGPoint(x: x + bend, y: d + tall), control1: CGPoint(x: x + bend, y: d + tall * 0.3), control2: CGPoint(x: x - bend, y: d + tall * 0.6))
        }
        art.along.stroke(bark, with: .color(Color(hex: 0x6B3A20).opacity(0.8)), style: StrokeStyle(lineWidth: 3, lineCap: .round))
        gloss(p, from: 16, shine: 0.25)
        // One leaf is always on its way down.
        let far = max(60, p.length - 40), k = (p.t * 24 + p.rnd(8) * far).truncatingRemainder(dividingBy: far)
        if !p.hangs { mapleLeaf(p.c, at: CGPoint(x: 14 * sin(p.t * 1.9), y: 44 + k), size: 11, turn: p.t * 1.6, light: 0xFFAA2E, dark: 0xE8761A) }
        for s in p.every(172, from: 184, past: 30) { mushrooms(p, at: p.y(s.d), side: (s.i + p.seed) % 2 == 0 ? -1 : 1) }
        for s in p.every(172, from: 98, past: 30) { owl(p, at: p.y(s.d)) }

        // A thick crown of leaves.
        let colors: [(UInt32, UInt32)] = [(0xFFC93C, 0xF29A1F), (0xFF8A3C, 0xE0561C), (0xF2553D, 0xC2331F), (0xFFAA2E, 0xE8761A)]
        let crown: [(Double, Double, Double)] = [(-34, 33, 15), (-12, 38, 16), (12, 38, 16), (34, 33, 15), (-24, 25, 18), (0, 28, 19), (24, 25, 18), (-34, 14, 17), (34, 14, 17), (-15, 13, 19), (15, 13, 19), (0, 15, 17)]
        for (i, spot) in crown.enumerated() {
            let (a, b) = colors[(i + p.seed) % 4]
            mapleLeaf(p.c, at: CGPoint(x: spot.0, y: p.y(spot.1)), size: spot.2, turn: p.rnd(i + 9) * 6 + 0.07 * sin(p.t * 1.7 + Double(i)), light: a, dark: b)
        }
    }

    private static func mapleLeaf(_ context: GraphicsContext, at o: CGPoint, size: Double, turn: Double, light: UInt32, dark: UInt32) {
        var c = context
        c.translateBy(x: o.x, y: o.y); c.rotate(by: .radians(turn))
        let l = MascotOutfit.mapleLeaf(size)
        shape(c, l, down([Color(hex: light), Color(hex: dark)], -size, size), StrokeStyle(lineWidth: 2.2, lineJoin: .round))
        var rib = Path(); rib.move(to: CGPoint(x: 0, y: size * 0.6)); rib.addLine(to: CGPoint(x: 0, y: -size * 0.5))
        c.stroke(rib, with: .color(Color(hex: 0x8A2F10).opacity(0.6)), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
    }

    private static func owl(_ p: Pen, at y: Double) {
        let c = p.c
        shape(c, oval(0, y, 29, 32), .color(Color(hex: 0x8A5230)))
        let hollow = oval(0, y, 23, 26)
        c.fill(hollow, with: .color(Color(hex: 0x3B1E16)))
        var nest = c
        nest.clip(to: hollow)
        let look = 2.5 * sin(p.t * 0.9 + Double(p.seed)), rise = 1.5 * sin(p.t * 2)
        nest.translateBy(x: look * 0.5, y: y + rise)
        var body = Path()
        body.move(to: CGPoint(x: -20, y: 34)); body.addQuadCurve(to: CGPoint(x: -15, y: -21), control: CGPoint(x: -21, y: -4)); body.addQuadCurve(to: CGPoint(x: 0, y: -14), control: CGPoint(x: -9, y: -14))
        body.addQuadCurve(to: CGPoint(x: 15, y: -21), control: CGPoint(x: 9, y: -14)); body.addQuadCurve(to: CGPoint(x: 20, y: 34), control: CGPoint(x: 21, y: -4)); body.closeSubpath()
        shape(nest, body, .color(Color(hex: 0xD99A5F)), fine)
        nest.fill(oval(0, 21, 11, 13), with: .color(Color(hex: 0xFFE8CC)))
        for s in [-1.0, 1.0] {
            shape(nest, disc(s * 8, 1, 8.4), .color(.white), StrokeStyle(lineWidth: 2.2))
            nest.fill(oval(s * 8 + look * 0.6, 1, 4.6, max(0.8, 5 * blink(p, every: 2.6))), with: .color(ink))
            if blink(p, every: 2.6) > 0.5 { nest.fill(disc(s * 8 + look * 0.6 - 1.5, -1, 1.6), with: .color(.white)) }
        }
        shape(nest, polygon([CGPoint(x: -3.6, y: 6), CGPoint(x: 3.6, y: 6), CGPoint(x: 0, y: 12)]), .color(Color(hex: 0xFF9A2E)), StrokeStyle(lineWidth: 1.8, lineJoin: .round))
        c.stroke(hollow, with: .color(ink), style: edge)
    }

    /// Two toadstools on the trunk, always the right way up.
    private static func mushrooms(_ p: Pen, at y: Double, side: Double) {
        for (dx, dy, s) in [(9.0, 11.0, 0.85), (24.0, 0.0, 1.25)] {
            var g = p.c
            g.translateBy(x: side * dx, y: y + dy); g.scaleBy(x: s, y: s)
            shape(g, box(-5, 0, 5, 15, r: 4.5), .color(Color(hex: 0xFFF1DC)), fine)
            var top = Path()
            top.move(to: CGPoint(x: -15, y: 3)); top.addCurve(to: CGPoint(x: 15, y: 3), control1: CGPoint(x: -14, y: -20), control2: CGPoint(x: 14, y: -20))
            top.addQuadCurve(to: CGPoint(x: -15, y: 3), control: CGPoint(x: 0, y: 8)); top.closeSubpath()
            shape(g, top, .color(Color(hex: 0xEE3F33)), fine)
            for (x, yy, r) in [(-7.0, -2.5, 2.4), (1.0, -8.0, 2.8), (8.0, -1.5, 2.1)] { g.fill(disc(x, yy, r), with: .color(.white)) }
        }
    }
}
