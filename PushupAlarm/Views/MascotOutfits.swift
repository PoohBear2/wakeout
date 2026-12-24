import SwiftUI

/// What Wakey wears for each of the app's looks: the colours of its bells,
/// boots and eyes, what its wings are made of, and what is on its head and
/// around its neck. One entry per `Season`; the drawing is below.
struct MascotLook {
    enum Wings { case feather, bat, leaf, crystal }
    enum Hat { case none, santa, bow, bunnyEars, witch, silkCap, party, beanie, flowerCrown, straw, beret }
    enum Neck { case none, scarf(Color, Color), medal, bowTie(Color) }
    enum Glasses { case none, sun }

    var bellLight = Color(hex: 0xFFC1DA)
    var bell = Color(hex: 0xFF5C97)
    var bellShade = Color(hex: 0xC22C70)
    var boot = Color(hex: 0xA98BFF)
    var bootShade = Color(hex: 0x6E4CE0)
    var wings: Wings = .feather
    var wingTint = Color(hex: 0xF2D9F2)
    var wingLine = Color(hex: 0xB889BE)
    var hat: Hat = .none
    var neck: Neck = .none
    var glasses: Glasses = .none
    var cuff: Color? = nil

    static func of(_ season: Season) -> MascotLook {
        var l = MascotLook()
        switch season {
        case .classic:
            break
        case .christmas:
            l.bellLight = Color(hex: 0xFFF0B8); l.bell = Color(hex: 0xF5B92E); l.bellShade = Color(hex: 0xB67A10)
            l.boot = Color(hex: 0xE8384F); l.bootShade = Color(hex: 0xA31B30)
            l.hat = .santa; l.neck = .scarf(Color(hex: 0x1F9D6B), Color(hex: 0xFFFFFF)); l.cuff = .white
        case .valentines:
            l.bellLight = Color(hex: 0xFFC9D6); l.bell = Color(hex: 0xF0315F); l.bellShade = Color(hex: 0x9E1238)
            l.boot = Color(hex: 0xFF8FB0); l.bootShade = Color(hex: 0xD94A78)
            l.wingTint = Color(hex: 0xFFC4D8); l.wingLine = Color(hex: 0xE0779C)
            l.hat = .bow
        case .halloween:
            l.bellLight = Color(hex: 0xFFC887); l.bell = Color(hex: 0xFF7A1A); l.bellShade = Color(hex: 0xA83F06)
            l.boot = Color(hex: 0x6B3FA8); l.bootShade = Color(hex: 0x351A5C)
            l.wings = .bat; l.hat = .witch; l.neck = .bowTie(Color(hex: 0xFF7A1A))
        case .easter:
            l.bellLight = Color(hex: 0xE3FFF2); l.bell = Color(hex: 0x7ADBB8); l.bellShade = Color(hex: 0x35977A)
            l.boot = Color(hex: 0xFFD977); l.bootShade = Color(hex: 0xDDA22F)
            l.wingTint = Color(hex: 0xD7F7E9); l.wingLine = Color(hex: 0x74BFA4)
            l.hat = .bunnyEars; l.neck = .bowTie(Color(hex: 0xFF9CC4))
        case .lunarNewYear:
            l.bellLight = Color(hex: 0xFFF0B0); l.bell = Color(hex: 0xF7B52C); l.bellShade = Color(hex: 0xAF7108)
            l.boot = Color(hex: 0xD7263D); l.bootShade = Color(hex: 0x8C1022)
            l.wingTint = Color(hex: 0xFFE3A8); l.wingLine = Color(hex: 0xD39A35)
            l.hat = .silkCap; l.neck = .medal; l.cuff = Color(hex: 0xD7263D)
        case .newYear:
            l.bellLight = Color(hex: 0xFFF3C2); l.bell = Color(hex: 0xFFC93C); l.bellShade = Color(hex: 0xB67E0C)
            l.boot = Color(hex: 0x3A3170); l.bootShade = Color(hex: 0x1B1544)
            l.wingTint = Color(hex: 0xFFEBB5); l.wingLine = Color(hex: 0xD6A93B)
            l.hat = .party; l.neck = .bowTie(Color(hex: 0x2A2358))
        case .winter:
            l.bellLight = Color(hex: 0xF0FAFF); l.bell = Color(hex: 0x7CC4F5); l.bellShade = Color(hex: 0x3A7FB8)
            l.boot = Color(hex: 0x8FB4F2); l.bootShade = Color(hex: 0x4C73BD)
            l.wings = .crystal; l.wingTint = Color(hex: 0xA9DBFF); l.wingLine = Color(hex: 0x5AA5DE)
            l.hat = .beanie; l.neck = .scarf(Color(hex: 0x7E8CF0), Color(hex: 0xDCE3FF)); l.cuff = Color(hex: 0xDCE3FF)
        case .spring:
            l.bellLight = Color(hex: 0xFFE2F0); l.bell = Color(hex: 0xFF94C6); l.bellShade = Color(hex: 0xC8518B)
            l.boot = Color(hex: 0x9ADF9F); l.bootShade = Color(hex: 0x4FA55C)
            l.wings = .leaf; l.wingTint = Color(hex: 0xC5F0B8); l.wingLine = Color(hex: 0x62B067)
            l.hat = .flowerCrown
        case .summer:
            l.bellLight = Color(hex: 0xFFF1B8); l.bell = Color(hex: 0xFFB703); l.bellShade = Color(hex: 0xBC7A00)
            l.boot = Color(hex: 0x27C3DE); l.bootShade = Color(hex: 0x0A829B)
            l.wingTint = Color(hex: 0xFFE6B0); l.wingLine = Color(hex: 0xE0AE4B)
            l.hat = .straw; l.glasses = .sun
        case .autumn:
            l.bellLight = Color(hex: 0xFFD9AC); l.bell = Color(hex: 0xE9803C); l.bellShade = Color(hex: 0x9C4412)
            l.boot = Color(hex: 0xA8683A); l.bootShade = Color(hex: 0x683A18)
            l.wings = .leaf; l.wingTint = Color(hex: 0xF9B05A); l.wingLine = Color(hex: 0xC85A24)
            l.hat = .beret; l.neck = .scarf(Color(hex: 0xC4452C), Color(hex: 0xF6C667))
        }
        return l
    }
}

/// The clothes, in the body's own frame (origin between the feet, y up is
/// negative, the crown of the head at −148).
enum MascotOutfit {
    // MARK: Behind the body

    static func drawBehind(_ b: GraphicsContext, _ p: MascotPose, _ t: Double, _ look: MascotLook) {
        // A scarf's loose end streams out behind in the air.
        if case let .scarf(main, stripe) = look.neck, p.airborne > 0.05 {
            var s = b
            s.opacity = min(1, p.airborne)
            var tail = Path()
            let wave = 6 * sin(t * 12)
            tail.move(to: CGPoint(x: -44, y: -66))
            tail.addCurve(to: CGPoint(x: -98, y: -60 + wave),
                          control1: CGPoint(x: -62, y: -78 - wave * 0.6), control2: CGPoint(x: -80, y: -44 + wave))
            s.stroke(tail, with: .color(main), style: StrokeStyle(lineWidth: 14, lineCap: .butt))
            s.stroke(tail, with: .color(stripe), style: StrokeStyle(lineWidth: 14, lineCap: .butt, dash: [5, 11], dashPhase: 3))
        }
    }

    // MARK: On the body

    static func drawOnBody(_ b: GraphicsContext, _ p: MascotPose, _ t: Double, _ look: MascotLook) {
        let shift = p.turn * 6
        switch look.neck {
        case .none:
            break
        case let .scarf(main, stripe):
            drawScarf(b, main: main, stripe: stripe, shift: shift, airborne: p.airborne)
        case .medal:
            // A red cord with gold thread.
            var cord = Path()
            cord.move(to: CGPoint(x: -52, y: -66))
            cord.addQuadCurve(to: CGPoint(x: 52, y: -66), control: CGPoint(x: shift, y: -52))
            b.stroke(cord, with: .color(Color(hex: 0xD7263D)), style: StrokeStyle(lineWidth: 6, lineCap: .round))
            b.stroke(cord, with: .color(Color(hex: 0xFFD45C)), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, dash: [3, 4]))
        case let .bowTie(color):
            var k = b
            k.translateBy(x: shift * 1.6, y: -61)
            for side in [-1.0, 1.0] {
                var wing = Path()
                wing.move(to: .zero)
                wing.addCurve(to: CGPoint(x: side * 18, y: -8), control1: CGPoint(x: side * 6, y: -3), control2: CGPoint(x: side * 13, y: -10))
                wing.addQuadCurve(to: CGPoint(x: side * 18, y: 8), control: CGPoint(x: side * 21, y: 0))
                wing.addCurve(to: .zero, control1: CGPoint(x: side * 13, y: 10), control2: CGPoint(x: side * 6, y: 3))
                k.fill(wing, with: .color(color))
                k.stroke(wing, with: .color(.black.opacity(0.28)), style: StrokeStyle(lineWidth: 1.3, lineJoin: .round))
                var fold = Path()
                fold.move(to: CGPoint(x: side * 4, y: 0)); fold.addLine(to: CGPoint(x: side * 11, y: -2))
                k.stroke(fold, with: .color(.black.opacity(0.2)), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
            }
            let knot = Path(roundedRect: CGRect(x: -4.5, y: -5.5, width: 9, height: 11), cornerRadius: 3.5)
            k.fill(knot, with: .color(color))
            k.fill(knot, with: .color(.white.opacity(0.22)))
            k.stroke(knot, with: .color(.black.opacity(0.28)), lineWidth: 1.2)
        }
    }

    private static func drawScarf(_ b: GraphicsContext, main: Color, stripe: Color, shift: Double, airborne: Double) {
        // Wrapped round just under the face, and never wider than the body.
        var b = b
        let hanging = b
        b.clip(to: MascotArt.bodyPath)
        var wrap = Path()
        wrap.move(to: CGPoint(x: -58, y: -72))
        wrap.addQuadCurve(to: CGPoint(x: 58, y: -72), control: CGPoint(x: shift, y: -50))
        wrap.addLine(to: CGPoint(x: 59, y: -59))
        wrap.addQuadCurve(to: CGPoint(x: -59, y: -59), control: CGPoint(x: shift, y: -36))
        wrap.closeSubpath()
        b.fill(wrap, with: .color(main))
        var stripes = b
        stripes.clip(to: wrap)
        var bars = Path()
        for i in 0..<9 {
            let x = -52.0 + Double(i) * 13
            bars.move(to: CGPoint(x: x, y: -80)); bars.addLine(to: CGPoint(x: x + 3, y: -36))
        }
        stripes.stroke(bars, with: .color(stripe), lineWidth: 4.6)
        stripes.fill(Path(CGRect(x: -62, y: -58, width: 124, height: 24)), with: .linearGradient(
            Gradient(colors: [.black.opacity(0), .black.opacity(0.20)]), startPoint: CGPoint(x: 0, y: -58), endPoint: CGPoint(x: 0, y: -44)))
        b.stroke(wrap, with: .color(.black.opacity(0.25)), style: StrokeStyle(lineWidth: 1.4, lineJoin: .round))
        // The hanging end (only while standing: in the air it streams back).
        if airborne < 0.95 {
            var e = hanging
            e.opacity = 1 - airborne
            e.translateBy(x: -31 + shift, y: -56)
            e.rotate(by: .degrees(8))
            let end = Path(roundedRect: CGRect(x: -8, y: 0, width: 16, height: 30), cornerRadius: 3)
            e.fill(end, with: .color(main))
            for y in [6.0, 15.0, 24.0] { e.fill(Path(CGRect(x: -8, y: y, width: 16, height: 4)), with: .color(stripe)) }
            var fringe = Path()
            for x in stride(from: -6.0, through: 6.0, by: 4.0) { fringe.move(to: CGPoint(x: x, y: 30)); fringe.addLine(to: CGPoint(x: x, y: 35)) }
            e.stroke(fringe, with: .color(main), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
            e.stroke(end, with: .color(.black.opacity(0.25)), lineWidth: 1.3)
        }
    }

    // MARK: On the head

    static func drawOnHead(_ b: GraphicsContext, _ p: MascotPose, _ t: Double, _ look: MascotLook) {
        var h = b
        h.translateBy(x: p.turn * 3, y: 0)
        switch look.hat {
        case .none:        break
        case .santa:       santa(h, p, t)
        case .bow:         heartBow(h)
        case .bunnyEars:   bunnyEars(h, p, t)
        case .witch:       witchHat(h, p, t)
        case .silkCap:     silkCap(h, p, t)
        case .party:       partyHat(h, p, t)
        case .beanie:      beanie(h, p, t)
        case .flowerCrown: flowerCrown(h)
        case .straw:       strawHat(h)
        case .beret:       beret(h, p, t)
        }
    }

    private static let edge = StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round)

    /// A soft, lumpy band of fur or wool along the brim of a hat.
    private static func fluff(_ c: GraphicsContext, from x0: Double, to x1: Double, y: Double, sag: Double,
                              r: Double, color: Color = .white) {
        let n = 8
        var shade = Path(), puffs = Path()
        for i in 0...n {
            let k = Double(i) / Double(n)
            let x = x0 + (x1 - x0) * k
            let yy = y + sag * (1 - pow(2 * k - 1, 2))
            let rr = r * (i % 2 == 0 ? 1.0 : 0.86)
            shade.addEllipse(in: CGRect(x: x - rr, y: yy - rr + 1.8, width: 2 * rr, height: 2 * rr))
            puffs.addEllipse(in: CGRect(x: x - rr, y: yy - rr, width: 2 * rr, height: 2 * rr))
        }
        c.fill(shade, with: .color(Color(hex: 0xC5CBE4)))
        c.fill(puffs, with: .color(color))
    }

    private static func santa(_ c: GraphicsContext, _ p: MascotPose, _ t: Double) {
        let swing = 3 * sin(t * 2.4) - p.tilt * 0.4
        let tip = CGPoint(x: 45 + swing, y: -151)
        var cone = Path()
        cone.move(to: CGPoint(x: -36, y: -137))
        cone.addCurve(to: CGPoint(x: 18, y: -182), control1: CGPoint(x: -30, y: -166), control2: CGPoint(x: -8, y: -184))
        cone.addCurve(to: tip, control1: CGPoint(x: 38, y: -181), control2: CGPoint(x: 47 + swing, y: -168))
        cone.addCurve(to: CGPoint(x: 36, y: -137), control1: CGPoint(x: 38, y: -160), control2: CGPoint(x: 33, y: -158))
        cone.addQuadCurve(to: CGPoint(x: -36, y: -137), control: CGPoint(x: 0, y: -146))
        c.fill(cone, with: .linearGradient(Gradient(colors: [Color(hex: 0xFF5468), Color(hex: 0xC3172F)]),
                                           startPoint: CGPoint(x: -14, y: -180), endPoint: CGPoint(x: 26, y: -138)))
        var fold = Path()
        fold.move(to: CGPoint(x: 27, y: -172)); fold.addQuadCurve(to: CGPoint(x: 24, y: -154), control: CGPoint(x: 21, y: -164))
        c.stroke(fold, with: .color(Color(hex: 0x8E0C20).opacity(0.6)), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
        c.stroke(cone, with: .color(Color(hex: 0x8E0C20)), style: edge)
        c.fill(Path(ellipseIn: CGRect(x: tip.x - 9, y: tip.y - 7, width: 18, height: 18)), with: .color(Color(hex: 0xC5CBE4)))
        c.fill(Path(ellipseIn: CGRect(x: tip.x - 9, y: tip.y - 9, width: 18, height: 18)), with: .color(.white))
        fluff(c, from: -34, to: 34, y: -134, sag: -7, r: 8)
        // A sprig of holly.
        for (a, x) in [(-28.0, -20.0), (24.0, -11.0)] {
            var leaf = Path()
            leaf.addEllipse(in: CGRect(x: -8, y: -3.6, width: 16, height: 7.2))
            c.fill(leaf.applying(CGAffineTransform(translationX: x, y: -140).rotated(by: a * .pi / 180)), with: .color(Color(hex: 0x1F9D6B)))
        }
        for (x, y) in [(-17.5, -143.0), (-13.0, -141.0), (-16.0, -138.0)] {
            c.fill(Path(ellipseIn: CGRect(x: x - 2.6, y: y - 2.6, width: 5.2, height: 5.2)), with: .color(Color(hex: 0xE8384F)))
        }
    }

    static func heart(_ s: Double) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: 0, y: s * 0.9))
        p.addCurve(to: CGPoint(x: -s, y: -s * 0.25), control1: CGPoint(x: -s * 0.55, y: s * 0.5), control2: CGPoint(x: -s, y: s * 0.2))
        p.addCurve(to: CGPoint(x: 0, y: -s * 0.45), control1: CGPoint(x: -s, y: -s * 0.95), control2: CGPoint(x: -s * 0.2, y: -s * 0.95))
        p.addCurve(to: CGPoint(x: s, y: -s * 0.25), control1: CGPoint(x: s * 0.2, y: -s * 0.95), control2: CGPoint(x: s, y: -s * 0.95))
        p.addCurve(to: CGPoint(x: 0, y: s * 0.9), control1: CGPoint(x: s, y: s * 0.2), control2: CGPoint(x: s * 0.55, y: s * 0.5))
        p.closeSubpath()
        return p
    }

    private static func heartBow(_ c: GraphicsContext) {
        var k = c
        k.translateBy(x: 16, y: -146)
        k.rotate(by: .degrees(12))
        for side in [-1.0, 1.0] {
            var tail = Path()
            tail.move(to: CGPoint(x: side * 2, y: 2))
            tail.addQuadCurve(to: CGPoint(x: side * 15, y: 17), control: CGPoint(x: side * 10, y: 6))
            tail.addLine(to: CGPoint(x: side * 7, y: 16))
            tail.closeSubpath()
            k.fill(tail, with: .color(Color(hex: 0xD42456)))
            let lobe = heart(13).applying(CGAffineTransform(translationX: side * 15, y: -1).rotated(by: side * .pi / 2))
            k.fill(lobe, with: .linearGradient(Gradient(colors: [Color(hex: 0xFF7FA3), Color(hex: 0xE8315F)]),
                                               startPoint: CGPoint(x: 0, y: -14), endPoint: CGPoint(x: 0, y: 13)))
            k.stroke(lobe, with: .color(Color(hex: 0x9E1238)), style: edge)
            k.fill(Path(ellipseIn: CGRect(x: side * 17 - 4, y: -10, width: 8, height: 4)), with: .color(.white.opacity(0.55)))
        }
        k.fill(heart(7), with: .color(Color(hex: 0xFFE1EA)))
        k.stroke(heart(7), with: .color(Color(hex: 0x9E1238)), lineWidth: 1.4)
    }

    private static func bunnyEars(_ c: GraphicsContext, _ p: MascotPose, _ t: Double) {
        for side in [-1.0, 1.0] {
            var e = c
            e.translateBy(x: side * 13, y: -142)
            e.rotate(by: .degrees(side * 9 + 3 * sin(t * 2.2 + side) - p.tilt * 0.3))
            var ear = Path()
            ear.move(to: CGPoint(x: -8, y: 2))
            ear.addCurve(to: CGPoint(x: 0, y: -46), control1: CGPoint(x: -14, y: -22), control2: CGPoint(x: -9, y: -46))
            ear.addCurve(to: CGPoint(x: 8, y: 2), control1: CGPoint(x: 9, y: -46), control2: CGPoint(x: 14, y: -22))
            ear.closeSubpath()
            e.fill(ear, with: .linearGradient(Gradient(colors: [.white, Color(hex: 0xF4DDEB)]),
                                              startPoint: CGPoint(x: 0, y: -46), endPoint: CGPoint(x: 0, y: 2)))
            var inner = Path()
            inner.move(to: CGPoint(x: -4, y: -2))
            inner.addCurve(to: CGPoint(x: 0, y: -38), control1: CGPoint(x: -8, y: -20), control2: CGPoint(x: -5, y: -38))
            inner.addCurve(to: CGPoint(x: 4, y: -2), control1: CGPoint(x: 5, y: -38), control2: CGPoint(x: 8, y: -20))
            inner.closeSubpath()
            e.fill(inner, with: .linearGradient(Gradient(colors: [Color(hex: 0xFFC3DC), Color(hex: 0xFF9CC4)]),
                                                startPoint: CGPoint(x: 0, y: -38), endPoint: CGPoint(x: 0, y: 0)))
            e.stroke(ear, with: .color(MascotArt.line), style: edge)
        }
        // The headband, with a daisy.
        var band = Path()
        band.move(to: CGPoint(x: -33, y: -131)); band.addQuadCurve(to: CGPoint(x: 33, y: -131), control: CGPoint(x: 0, y: -157))
        c.stroke(band, with: .color(Color(hex: 0x4FB894)), style: StrokeStyle(lineWidth: 7.5, lineCap: .round))
        c.stroke(band, with: .color(Color(hex: 0x9CEBCB)), style: StrokeStyle(lineWidth: 5, lineCap: .round))
        flower(c, at: CGPoint(x: 22, y: -140), r: 7, petal: .white, heart: Color(hex: 0xFFC93C))
    }

    private static func witchHat(_ c: GraphicsContext, _ p: MascotPose, _ t: Double) {
        let bend = 2.5 * sin(t * 1.8) - p.tilt * 0.3
        var cone = Path()
        cone.move(to: CGPoint(x: -29, y: -138))
        cone.addCurve(to: CGPoint(x: -2, y: -176), control1: CGPoint(x: -22, y: -152), control2: CGPoint(x: -14, y: -168))
        cone.addQuadCurve(to: CGPoint(x: 27 + bend, y: -181), control: CGPoint(x: 10, y: -190))
        cone.addCurve(to: CGPoint(x: 29, y: -138), control1: CGPoint(x: 14, y: -172), control2: CGPoint(x: 22, y: -156))
        cone.closeSubpath()
        let felt = Gradient(colors: [Color(hex: 0x6E40AE), Color(hex: 0x2B1348)])
        c.fill(cone, with: .linearGradient(felt, startPoint: CGPoint(x: -14, y: -180), endPoint: CGPoint(x: 24, y: -136)))
        c.stroke(cone, with: .color(Color(hex: 0x1A0A2E)), style: edge)
        var band = Path()
        band.move(to: CGPoint(x: -28.5, y: -140)); band.addQuadCurve(to: CGPoint(x: 28.5, y: -140), control: CGPoint(x: 0, y: -132))
        band.addLine(to: CGPoint(x: 25, y: -149)); band.addQuadCurve(to: CGPoint(x: -24, y: -149), control: CGPoint(x: 0, y: -142))
        band.closeSubpath()
        c.fill(band, with: .color(Color(hex: 0xFF7A1A)))
        let brim = Path(ellipseIn: CGRect(x: -52, y: -146, width: 104, height: 19))
        var front = c
        front.clip(to: Path(CGRect(x: -60, y: -137, width: 120, height: 20)))
        c.fill(Path(ellipseIn: CGRect(x: -52, y: -143, width: 104, height: 17)), with: .color(Color(hex: 0x1A0A2E)))
        front.fill(brim, with: .linearGradient(felt, startPoint: CGPoint(x: -40, y: -146), endPoint: CGPoint(x: 40, y: -128)))
        let buckle = Path(roundedRect: CGRect(x: -6, y: -147, width: 13, height: 11), cornerRadius: 2.5)
        c.stroke(buckle, with: .color(Color(hex: 0xFFE08A)), lineWidth: 2.8)
        // One small moon charm at the tip.
        c.fill(MascotArt.star(6).applying(CGAffineTransform(translationX: 28 + bend, y: -176)), with: .color(Color(hex: 0xFFE08A)))
    }

    private static func silkCap(_ c: GraphicsContext, _ p: MascotPose, _ t: Double) {
        var dome = Path()
        dome.move(to: CGPoint(x: -34, y: -136))
        dome.addCurve(to: CGPoint(x: 0, y: -166), control1: CGPoint(x: -33, y: -156), control2: CGPoint(x: -18, y: -166))
        dome.addCurve(to: CGPoint(x: 34, y: -136), control1: CGPoint(x: 18, y: -166), control2: CGPoint(x: 33, y: -156))
        dome.closeSubpath()
        c.fill(dome, with: .linearGradient(Gradient(colors: [Color(hex: 0xF2475B), Color(hex: 0xAB1228)]),
                                           startPoint: CGPoint(x: -14, y: -166), endPoint: CGPoint(x: 18, y: -134)))
        var seams = Path()
        for x in [-18.0, 0.0, 18.0] {
            seams.move(to: CGPoint(x: 0, y: -166)); seams.addQuadCurve(to: CGPoint(x: x, y: -138), control: CGPoint(x: x * 1.05, y: -157))
        }
        c.stroke(seams, with: .color(Color(hex: 0xFFD45C).opacity(0.7)), lineWidth: 1.3)
        c.stroke(dome, with: .color(Color(hex: 0x7A0A1A)), style: edge)
        var band = Path()
        band.move(to: CGPoint(x: -36, y: -133)); band.addQuadCurve(to: CGPoint(x: 36, y: -133), control: CGPoint(x: 0, y: -145))
        c.stroke(band, with: .color(Color(hex: 0xB47A10)), style: StrokeStyle(lineWidth: 10, lineCap: .round))
        c.stroke(band, with: .color(Color(hex: 0xFFD45C)), style: StrokeStyle(lineWidth: 7.5, lineCap: .round))
        c.fill(Path(ellipseIn: CGRect(x: -6, y: -145, width: 12, height: 12)), with: .color(Color(hex: 0x25A56A)))
        c.fill(Path(ellipseIn: CGRect(x: -3.5, y: -143, width: 4, height: 3)), with: .color(.white.opacity(0.8)))
        c.fill(Path(ellipseIn: CGRect(x: -5.5, y: -174, width: 11, height: 11)), with: .color(Color(hex: 0xFFD45C)))
        // Tassel.
        let sway = 3 * sin(t * 2.6) - p.tilt * 0.4
        var cord = Path()
        cord.move(to: CGPoint(x: 0, y: -168)); cord.addCurve(to: CGPoint(x: 41 + sway, y: -146), control1: CGPoint(x: 22, y: -176), control2: CGPoint(x: 40, y: -164))
        c.stroke(cord, with: .color(Color(hex: 0xE8A91F)), style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
        var tassel = Path()
        tassel.move(to: CGPoint(x: 41 + sway, y: -148)); tassel.addLine(to: CGPoint(x: 36 + sway * 1.3, y: -128)); tassel.addLine(to: CGPoint(x: 46 + sway * 1.3, y: -128))
        tassel.closeSubpath()
        c.fill(tassel, with: .color(Color(hex: 0xE8384F)))
    }

    private static func partyHat(_ c: GraphicsContext, _ p: MascotPose, _ t: Double) {
        var h = c
        h.translateBy(x: 0, y: -139)
        h.rotate(by: .degrees(7))
        var cone = Path()
        cone.move(to: CGPoint(x: -25, y: 0))
        cone.addLine(to: CGPoint(x: 0, y: -43))
        cone.addLine(to: CGPoint(x: 25, y: 0))
        cone.addQuadCurve(to: CGPoint(x: -25, y: 0), control: CGPoint(x: 0, y: 8))
        h.fill(cone, with: .linearGradient(Gradient(colors: [Color(hex: 0x4B3FA6), Color(hex: 0x201A52)]),
                                           startPoint: CGPoint(x: -14, y: -30), endPoint: CGPoint(x: 18, y: 4)))
        var inside = h
        inside.clip(to: cone)
        var bands = Path()
        for i in 0..<5 {
            let y = 2 - Double(i) * 12
            bands.move(to: CGPoint(x: -30, y: y + 6)); bands.addLine(to: CGPoint(x: 30, y: y - 6))
        }
        inside.stroke(bands, with: .color(Color(hex: 0xFFC93C)), lineWidth: 3.6)
        for (x, y, k) in [(-9.0, -3.0, 0xEF476F), (7.0, -11.0, 0x5CE1E6), (-1.0, -24.0, 0xFFFFFF)] as [(Double, Double, UInt32)] {
            inside.fill(Path(ellipseIn: CGRect(x: x - 2.6, y: y - 2.6, width: 5.2, height: 5.2)), with: .color(Color(hex: k)))
        }
        h.stroke(cone, with: .color(Color(hex: 0x15103A)), style: edge)
        // Tinsel pompom.
        var pom = Path()
        for i in 0..<14 {
            let a = Double(i) * .pi / 7 + 0.15 * sin(t * 5)
            pom.move(to: CGPoint(x: 0, y: -44)); pom.addLine(to: CGPoint(x: cos(a) * 9.5, y: -44 + sin(a) * 9.5))
        }
        h.stroke(pom, with: .color(Color(hex: 0xFFC93C)), style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
        h.fill(Path(ellipseIn: CGRect(x: -3.5, y: -47.5, width: 7, height: 7)), with: .color(Color(hex: 0xFFF3C2)))
        var frill = Path()
        for i in 0...8 {
            let k = Double(i) / 8, x = -25 + 50 * k
            frill.addEllipse(in: CGRect(x: x - 4, y: 4 * (1 - pow(2 * k - 1, 2)) - 4, width: 8, height: 8))
        }
        h.fill(frill, with: .color(Color(hex: 0xFFE28A)))
    }

    private static func beanie(_ c: GraphicsContext, _ p: MascotPose, _ t: Double) {
        var dome = Path()
        dome.move(to: CGPoint(x: -36, y: -136))
        dome.addCurve(to: CGPoint(x: 0, y: -172), control1: CGPoint(x: -36, y: -160), control2: CGPoint(x: -18, y: -172))
        dome.addCurve(to: CGPoint(x: 36, y: -136), control1: CGPoint(x: 18, y: -172), control2: CGPoint(x: 36, y: -160))
        dome.closeSubpath()
        c.fill(dome, with: .linearGradient(Gradient(colors: [Color(hex: 0x98A6FF), Color(hex: 0x5668D8)]),
                                           startPoint: CGPoint(x: -14, y: -170), endPoint: CGPoint(x: 18, y: -134)))
        var inside = c
        inside.clip(to: dome)
        var zig = Path()
        for (row, y) in [-150.0, -160.0].enumerated() {
            zig.move(to: CGPoint(x: -40, y: y))
            for i in 1...16 { zig.addLine(to: CGPoint(x: -40 + Double(i) * 5, y: y + (i % 2 == 0 ? 0 : (row == 0 ? -5 : 5)))) }
        }
        inside.stroke(zig, with: .color(.white.opacity(0.85)), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
        c.stroke(dome, with: .color(Color(hex: 0x3B4AA8)), style: edge)
        // Ribbed cuff.
        var cuff = Path()
        cuff.move(to: CGPoint(x: -37, y: -132)); cuff.addQuadCurve(to: CGPoint(x: 37, y: -132), control: CGPoint(x: 0, y: -145))
        c.stroke(cuff, with: .color(Color(hex: 0x9DA9E8)), style: StrokeStyle(lineWidth: 14.5, lineCap: .round))
        c.stroke(cuff, with: .color(Color(hex: 0xE6EBFF)), style: StrokeStyle(lineWidth: 12, lineCap: .round))
        c.stroke(cuff, with: .color(Color(hex: 0x9DA9E8).opacity(0.7)), style: StrokeStyle(lineWidth: 11, dash: [1.4, 5]))
        // Pompom.
        let y = -177 + 1.2 * sin(t * 4)
        c.fill(Path(ellipseIn: CGRect(x: -11, y: y - 9, width: 22, height: 22)), with: .color(Color(hex: 0xC5CBE4)))
        c.fill(Path(ellipseIn: CGRect(x: -11, y: y - 11, width: 22, height: 22)), with: .color(.white))
        var wool = Path()
        for i in 0..<10 {
            let a = Double(i) * .pi / 5
            wool.move(to: CGPoint(x: cos(a) * 4, y: y + sin(a) * 4)); wool.addLine(to: CGPoint(x: cos(a) * 9, y: y + sin(a) * 9))
        }
        c.stroke(wool, with: .color(Color(hex: 0xB9C2EA)), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
    }

    static func flower(_ c: GraphicsContext, at point: CGPoint, r: Double, petal: Color, heart: Color, spin: Double = 0) {
        var petals = Path()
        for i in 0..<5 {
            let a = Double(i) * 2 * .pi / 5 + spin
            petals.addEllipse(in: CGRect(x: point.x + cos(a) * r * 0.58 - r * 0.50, y: point.y + sin(a) * r * 0.58 - r * 0.50,
                                         width: r, height: r))
        }
        c.stroke(petals, with: .color(.black.opacity(0.18)), lineWidth: 1.5)
        c.fill(petals, with: .color(petal))
        c.fill(Path(ellipseIn: CGRect(x: point.x - r * 0.3, y: point.y - r * 0.3, width: r * 0.6, height: r * 0.6)), with: .color(heart))
    }

    private static func flowerCrown(_ c: GraphicsContext) {
        var vine = Path()
        vine.move(to: CGPoint(x: -36, y: -130)); vine.addQuadCurve(to: CGPoint(x: 36, y: -130), control: CGPoint(x: 0, y: -160))
        c.stroke(vine, with: .color(Color(hex: 0x4FA55C)), style: StrokeStyle(lineWidth: 5, lineCap: .round))
        for k in stride(from: 0.06, through: 0.95, by: 0.11) {
            let x = -36 + 72 * k, y = -130 - 60 * k * (1 - k)
            var leaf = Path()
            leaf.addEllipse(in: CGRect(x: -7, y: -3, width: 14, height: 6))
            let a = (k - 0.5) * 1.4 + (Int(k * 100) % 2 == 0 ? 0.7 : -0.7)
            c.fill(leaf.applying(CGAffineTransform(translationX: x, y: y - 3).rotated(by: a)), with: .color(Color(hex: 0x7CCB7F)))
        }
        let blooms: [(Double, Double, UInt32)] = [(0.08, 7.5, 0xFFB7D5), (0.29, 9, 0xFFFFFF), (0.5, 11, 0xFF94C6), (0.71, 9, 0xFFE58A), (0.92, 7.5, 0xD9B8FF)]
        for (k, r, hex) in blooms {
            let centre = CGPoint(x: -36 + 72 * k, y: -131 - 60 * k * (1 - k))
            flower(c, at: centre, r: r, petal: Color(hex: hex), heart: Color(hex: hex == 0xFFE58A ? 0xE88A2E : 0xFFC93C), spin: k * 3)
        }
    }

    private static func strawHat(_ c: GraphicsContext) {
        let straw = Gradient(colors: [Color(hex: 0xFFE9A8), Color(hex: 0xE9B84F)])
        let brim = Path(ellipseIn: CGRect(x: -56, y: -149, width: 112, height: 20))
        c.fill(brim, with: .linearGradient(straw, startPoint: CGPoint(x: -30, y: -150), endPoint: CGPoint(x: 30, y: -128)))
        c.stroke(brim, with: .color(Color(hex: 0xB9842B)), style: edge)
        var weave = Path()
        weave.addEllipse(in: CGRect(x: -47, y: -147, width: 94, height: 15))
        c.stroke(weave, with: .color(Color(hex: 0xC99A3E).opacity(0.6)), style: StrokeStyle(lineWidth: 1.1, dash: [4, 3]))
        var crown = Path()
        crown.move(to: CGPoint(x: -29, y: -141))
        crown.addCurve(to: CGPoint(x: 0, y: -173), control1: CGPoint(x: -29, y: -164), control2: CGPoint(x: -17, y: -173))
        crown.addCurve(to: CGPoint(x: 29, y: -141), control1: CGPoint(x: 17, y: -173), control2: CGPoint(x: 29, y: -164))
        crown.addQuadCurve(to: CGPoint(x: -29, y: -141), control: CGPoint(x: 0, y: -134))
        c.fill(crown, with: .linearGradient(straw, startPoint: CGPoint(x: -14, y: -172), endPoint: CGPoint(x: 16, y: -138)))
        var inside = c
        inside.clip(to: crown)
        var rows = Path()
        for y in stride(from: -168.0, through: -146.0, by: 5.5) {
            rows.move(to: CGPoint(x: -30, y: y)); rows.addQuadCurve(to: CGPoint(x: 30, y: y), control: CGPoint(x: 0, y: y + 6))
        }
        inside.stroke(rows, with: .color(Color(hex: 0xC99A3E).opacity(0.55)), style: StrokeStyle(lineWidth: 1.1, dash: [4, 3]))
        var ribbon = Path()
        ribbon.move(to: CGPoint(x: -29, y: -145)); ribbon.addQuadCurve(to: CGPoint(x: 29, y: -145), control: CGPoint(x: 0, y: -138))
        inside.stroke(ribbon, with: .color(Color(hex: 0x12A9CB)), lineWidth: 8)
        c.stroke(crown, with: .color(Color(hex: 0xB9842B)), style: edge)
        flower(c, at: CGPoint(x: 21, y: -147), r: 9, petal: Color(hex: 0xFF6F61), heart: Color(hex: 0xFFE58A))
    }

    /// A maple leaf, point up, roughly `s` tall either side of centre.
    static func mapleLeaf(_ s: Double) -> Path {
        let half: [(Double, Double)] = [(0, -1), (0.17, -0.58), (0.38, -0.68), (0.33, -0.28), (0.66, -0.50), (0.74, -0.30),
                                        (0.98, -0.26), (0.70, 0.06), (0.78, 0.20), (0.36, 0.36), (0.40, 0.52), (0.04, 0.44)]
        var p = Path()
        p.move(to: CGPoint(x: half[0].0 * s, y: half[0].1 * s))
        for (x, y) in half.dropFirst() { p.addLine(to: CGPoint(x: x * s, y: y * s)) }
        for (x, y) in half.reversed().dropLast() { p.addLine(to: CGPoint(x: -x * s, y: y * s)) }
        p.closeSubpath()
        return p
    }

    private static func beret(_ c: GraphicsContext, _ p: MascotPose, _ t: Double) {
        var puff = Path()
        puff.move(to: CGPoint(x: -34, y: -138))
        puff.addCurve(to: CGPoint(x: -14, y: -166), control1: CGPoint(x: -52, y: -154), control2: CGPoint(x: -36, y: -166))
        puff.addCurve(to: CGPoint(x: 38, y: -144), control1: CGPoint(x: 14, y: -168), control2: CGPoint(x: 38, y: -160))
        puff.addQuadCurve(to: CGPoint(x: -34, y: -138), control: CGPoint(x: 6, y: -134))
        c.fill(puff, with: .linearGradient(Gradient(colors: [Color(hex: 0xD9603A), Color(hex: 0x9A2F1C)]),
                                           startPoint: CGPoint(x: -24, y: -166), endPoint: CGPoint(x: 24, y: -136)))
        c.fill(Path(ellipseIn: CGRect(x: -30, y: -163, width: 30, height: 11)), with: .color(.white.opacity(0.20)))
        c.stroke(puff, with: .color(Color(hex: 0x6E1E10)), style: edge)
        var stalk = Path()
        stalk.move(to: CGPoint(x: -4, y: -166)); stalk.addLine(to: CGPoint(x: -1, y: -174))
        c.stroke(stalk, with: .color(Color(hex: 0x6E1E10)), style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
        var band = Path()
        band.move(to: CGPoint(x: -34, y: -134)); band.addQuadCurve(to: CGPoint(x: 34, y: -137), control: CGPoint(x: 0, y: -146))
        c.stroke(band, with: .color(Color(hex: 0x6E1E10)), style: StrokeStyle(lineWidth: 7, lineCap: .round))
        // Pinned with a maple leaf.
        let turn = CGAffineTransform(translationX: 23, y: -149).rotated(by: 0.5 + 0.06 * sin(t * 2))
        c.fill(mapleLeaf(13).applying(turn), with: .linearGradient(Gradient(colors: [Color(hex: 0xFFD166), Color(hex: 0xF08A24)]),
                                                                   startPoint: CGPoint(x: 14, y: -160), endPoint: CGPoint(x: 30, y: -138)))
        c.stroke(mapleLeaf(13).applying(turn), with: .color(Color(hex: 0xA44E0C)), style: StrokeStyle(lineWidth: 1.2, lineJoin: .round))
    }
}
