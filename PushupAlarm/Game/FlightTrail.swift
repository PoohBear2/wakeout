import SwiftUI

/// What Wakey leaves in the air behind her: three ribbons of wind in the
/// look's colours that follow the way she flew, and little things tumbling
/// off them. In the classic look those are the Zs she has shaken off.
enum FlightTrail {
    private static let ink = MascotArt.ink

    /// `points` are her recent heights (up, in screen heights) against how
    /// far the world had scrolled; `distance` is where it is now.
    static func draw(in c: GraphicsContext, points: [(distance: Double, y: Double)], distance: Double,
                     centre: CGPoint, tall: CGFloat, screen h: CGFloat, time t: Double, season: Season, calm: Bool) {
        guard points.count > 1, let oldest = points.first else { return }
        let reach = (distance - oldest.distance) * h
        /// Where she was `back` points of screen ago.
        func y(_ back: Double) -> Double {
            let d = distance - back / h
            guard let i = points.firstIndex(where: { $0.distance >= d }) else {
                // Between the last remembered point and now.
                let last = points[points.count - 1], span = max(1e-6, distance - last.distance)
                let k = min(1, max(0, (d - last.distance) / span))
                return (1 - last.y) * h * (1 - k) + centre.y * k
            }
            guard i > 0 else { return (1 - points[0].y) * h }
            let a = points[i - 1], b = points[i], k = (d - a.distance) / max(1e-6, b.distance - a.distance)
            return (1 - (a.y + (b.y - a.y) * k)) * h
        }

        let look = Look(season)
        let sway = calm ? 0 : 1.0
        let path = Flown(from: centre, points: points.reversed().map {
            CGPoint(x: centre.x - (distance - $0.distance) * h, y: (1 - $0.y) * h)
        }, step: tall * 0.04)
        for (lane, long) in [(-1.0, 0.86), (1.0, 0.72), (0.0, 1.16)] {
            let from = tall * 0.26, length = min(tall * long, path.length - from)
            guard length > tall * 0.12 else { continue }
            var top: [CGPoint] = [], bottom: [CGPoint] = []
            for i in 0...20 {
                let u = Double(i) / 20, (at, across) = path.at(from + length * u)
                let wave = sin(u * 5.2 - t * 9 * sway + lane * 1.3) * tall * 0.04 * u
                let off = tall * (0.04 + 0.145 * lane * (1 - 0.35 * u)) + wave
                let thick = tall * 0.052 * pow(1 - u, 0.7) + 0.2
                top.append(CGPoint(x: at.x + across.x * (off - thick), y: at.y + across.y * (off - thick)))
                bottom.append(CGPoint(x: at.x + across.x * (off + thick), y: at.y + across.y * (off + thick)))
            }
            var ribbon = Path()
            ribbon.addLines(top + bottom.reversed()); ribbon.closeSubpath()
            c.stroke(ribbon, with: .color(ink), style: StrokeStyle(lineWidth: tall * 0.042, lineJoin: .round))
            c.fill(ribbon, with: .color(look.ribbons[Int(lane) + 1]))
        }

        // Each little thing stays where it came off, drops, spins and is gone.
        let every = tall * 0.40
        let nearest = Int((distance * h) / every)
        for n in stride(from: nearest, to: max(0, nearest - 6), by: -1) {
            let back = distance * h - Double(n) * every, life = (back - tall * 0.52) / (tall * 1.25)
            guard life > 0, life < 1, back < reach else { continue }
            let r1 = rnd(n), r2 = rnd(n + 501)
            var at = c
            at.translateBy(x: centre.x - back, y: y(back) + tall * ((r1 - 0.5) * 0.62 + 0.05 + 0.34 * life * life))
            let size = tall * (0.115 + 0.035 * r2) * min(1, life * 7) * (1 - pow(life, 4))
            let turn = look.upright ? 0.28 * sin(t * 4 + r1 * 6) : r1 * 6 + t * (r2 > 0.5 ? 2.2 : -2.2) * sway
            at.rotate(by: .radians(turn)); at.scaleBy(x: size / 10, y: size / 10)
            ThemeBit.draw(at, season, n, flap: calm ? 0 : t)
        }
    }

    /// The way she flew, as a smooth line from where she is backwards,
    /// measured along the line itself: a ribbon keeps its width and its
    /// length in a dive as well as on the level.
    private struct Flown {
        private var line: [CGPoint] = []
        private let step: CGFloat
        var length: CGFloat { CGFloat(max(0, line.count - 1)) * step }

        init(from centre: CGPoint, points: [CGPoint], step: CGFloat) {
            self.step = step
            var p = [centre] + points.filter { $0.x < centre.x - 2 }
            guard p.count > 1 else { return }
            for _ in 0..<3 where p.count > 2 {   // round the corners off
                var q = p
                for i in 1..<(p.count - 1) {
                    q[i] = CGPoint(x: (p[i - 1].x + 2 * p[i].x + p[i + 1].x) / 4, y: (p[i - 1].y + 2 * p[i].y + p[i + 1].y) / 4)
                }
                p = q
            }
            // Even steps along a curve through the points.
            line = [p[0]]
            var last = p[0], owed = step
            for i in 0..<(p.count - 1) {
                let a = p[max(0, i - 1)], b = p[i], c = p[i + 1], d = p[min(p.count - 1, i + 2)]
                let pieces = max(4, Int(hypot(c.x - b.x, c.y - b.y) / 2))
                for k in 1...pieces {
                    let u = CGFloat(k) / CGFloat(pieces), u2 = u * u, u3 = u2 * u
                    func mix(_ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat) -> CGFloat {
                        0.5 * (2 * b + (c - a) * u + (2 * a - 5 * b + 4 * c - d) * u2 + (3 * b - a - 3 * c + d) * u3)
                    }
                    let now = CGPoint(x: mix(a.x, b.x, c.x, d.x), y: mix(a.y, b.y, c.y, d.y))
                    owed -= hypot(now.x - last.x, now.y - last.y)
                    if owed <= 0 { line.append(now); owed = step }
                    last = now
                }
            }
        }

        /// The point `s` along the line, and the direction across it.
        func at(_ s: CGFloat) -> (CGPoint, CGPoint) {
            guard line.count > 1 else { return (line.first ?? .zero, CGPoint(x: 0, y: 1)) }
            func point(_ s: CGFloat) -> CGPoint {
                let x = min(max(0, s / step), CGFloat(line.count - 1)), i = min(Int(x), line.count - 2), k = x - CGFloat(i)
                return CGPoint(x: line[i].x + (line[i + 1].x - line[i].x) * k, y: line[i].y + (line[i + 1].y - line[i].y) * k)
            }
            let a = point(s - 2 * step), b = point(s + 2 * step), long = max(0.001, hypot(b.x - a.x, b.y - a.y))
            // Backwards along the line is to the left, so across is down.
            return (point(s), CGPoint(x: (b.y - a.y) / long, y: -(b.x - a.x) / long))
        }
    }

    private static func rnd(_ n: Int) -> Double {
        var x = UInt64(bitPattern: Int64(n &* 2_654_435 &+ 97))
        x ^= x >> 33; x = x &* 0xff51afd7ed558ccd; x ^= x >> 33
        return Double(x % 1000) / 1000
    }

    private struct Look {
        let ribbons: [Color]
        /// Some things tumble; letters and bats only rock.
        let upright: Bool
        init(_ season: Season) {
            let c: [UInt32]
            switch season {
            case .classic:      c = [0xFF6FA8, 0xFFFFFF, 0xA86BFF]
            case .christmas:    c = [0xEE2C44, 0xFFFFFF, 0x35B36B]
            case .valentines:   c = [0xE8274F, 0xFFFFFF, 0xFF8FB3]
            case .halloween:    c = [0xFF8A1F, 0x8358C9, 0xA6EE48]
            case .easter:       c = [0xFFA9CC, 0xFFE37D, 0x9DEAC2]
            case .lunarNewYear: c = [0xEE2C44, 0xFFC636, 0xEE2C44]
            case .newYear:      c = [0xFFCB45, 0xFF6FA8, 0x5CE1E6]
            case .winter:       c = [0x7DD3FF, 0xFFFFFF, 0x5B8DEF]
            case .spring:       c = [0xFF94C6, 0xFFFFFF, 0x7ED36B]
            case .summer:       c = [0xFF8E53, 0xFFE05C, 0x35C9DD]
            case .autumn:       c = [0xF2553D, 0xFFC93C, 0xFF8A3C]
            }
            ribbons = c.map { Color(hex: $0) }
            upright = season == .classic || season == .halloween
        }
    }

}

/// The little things each look is full of, drawn about 20 across round the
/// origin: they tumble off Wakey as she flies and rain down on a win.
enum ThemeBit {
    private static let ink = MascotArt.ink

    /// `sleepy` false swaps the classic look's Zs for stars.
    static func draw(_ c: GraphicsContext, _ season: Season, _ n: Int, flap t: Double = 0, sleepy: Bool = true) {
        let odd = n % 2 != 0
        func piece(_ p: Path, _ color: UInt32) {
            c.stroke(p, with: .color(ink), style: StrokeStyle(lineWidth: 4.4, lineCap: .round, lineJoin: .round))
            c.fill(p, with: .color(Color(hex: color)))
        }
        func dot(_ x: Double, _ y: Double, _ r: Double) -> Path { Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)) }

        switch season {
        case .classic where !sleepy:
            piece(star(11), [0xFFD84D, 0xFF8FB3, 0xFFFFFF][abs(n) % 3])
        case .classic:
            var z = Path()
            z.addLines([CGPoint(x: -7, y: -8), CGPoint(x: 7, y: -8), CGPoint(x: -7, y: 8), CGPoint(x: 7, y: 8)])
            c.stroke(z, with: .color(ink), style: StrokeStyle(lineWidth: 9.5, lineCap: .round, lineJoin: .round))
            c.stroke(z, with: .color(Color(hex: odd ? 0xFFD45C : 0xFFFFFF)), style: StrokeStyle(lineWidth: 4.8, lineCap: .round, lineJoin: .round))
        case .christmas:
            if odd { snow(c) } else { piece(star(11), 0xFFD84D) }
        case .winter:
            snow(c)
        case .valentines:
            piece(MascotOutfit.heart(11), odd ? 0xFF8FB3 : 0xE8274F)
        case .halloween:
            let up = 5 * sin(t * 15 + Double(n))
            var bat = Path()
            bat.move(to: CGPoint(x: 0, y: 7))
            for s in [1.0, -1.0] {
                if s < 0 { bat.move(to: CGPoint(x: 0, y: 7)) }
                bat.addQuadCurve(to: CGPoint(x: s * 9, y: 3), control: CGPoint(x: s * 4, y: 1))
                bat.addQuadCurve(to: CGPoint(x: s * 17, y: 2 - up), control: CGPoint(x: s * 13, y: -1 - up * 0.5))
                bat.addQuadCurve(to: CGPoint(x: s * 4, y: -4), control: CGPoint(x: s * 11, y: -10 - up))
                bat.addLine(to: CGPoint(x: s * 4, y: -10)); bat.addLine(to: CGPoint(x: 0, y: -6)); bat.closeSubpath()
            }
            c.stroke(bat, with: .color(Color(hex: 0xE9D8FF)), style: StrokeStyle(lineWidth: 4, lineJoin: .round))
            c.fill(bat, with: .color(Color(hex: 0x3E2478)))
        case .easter:
            var egg = Path()
            egg.move(to: CGPoint(x: 0, y: -11)); egg.addCurve(to: CGPoint(x: 0, y: 10), control1: CGPoint(x: 11, y: -9), control2: CGPoint(x: 12, y: 10))
            egg.addCurve(to: CGPoint(x: 0, y: -11), control1: CGPoint(x: -12, y: 10), control2: CGPoint(x: -11, y: -9))
            piece(egg, [0xFFA9CC, 0xA5DDFF, 0xFFE37D][abs(n) % 3])
            var zig = Path(); zig.addLines([CGPoint(x: -7, y: 2), CGPoint(x: -3.5, y: -2), CGPoint(x: 0, y: 2), CGPoint(x: 3.5, y: -2), CGPoint(x: 7, y: 2)])
            c.stroke(zig, with: .color(.white), style: StrokeStyle(lineWidth: 2.8, lineCap: .round, lineJoin: .round))
        case .lunarNewYear:
            piece(dot(0, 0, 10), 0xFFC636)
            c.stroke(dot(0, 0, 7), with: .color(Color(hex: 0xD9860F)), lineWidth: 1.6)
            c.fill(Path(CGRect(x: -3, y: -3, width: 6, height: 6)), with: .color(ink))
        case .newYear:
            if odd { piece(star(10), 0xFFD84D) } else {
                var curl = Path()
                curl.move(to: CGPoint(x: -10, y: 3)); curl.addCurve(to: CGPoint(x: 10, y: -3), control1: CGPoint(x: -4, y: -13), control2: CGPoint(x: 4, y: 13))
                c.stroke(curl, with: .color(ink), style: StrokeStyle(lineWidth: 9, lineCap: .round))
                c.stroke(curl, with: .color(Color(hex: n % 4 == 0 ? 0xFF6FA8 : 0x5CE1E6)), style: StrokeStyle(lineWidth: 5, lineCap: .round))
            }
        case .spring:
            var petal = Path()
            petal.move(to: CGPoint(x: 0, y: 10)); petal.addCurve(to: CGPoint(x: -2, y: -9), control1: CGPoint(x: -11, y: 4), control2: CGPoint(x: -9, y: -10))
            petal.addLine(to: CGPoint(x: 0, y: -6)); petal.addLine(to: CGPoint(x: 2, y: -9)); petal.addCurve(to: CGPoint(x: 0, y: 10), control1: CGPoint(x: 9, y: -10), control2: CGPoint(x: 11, y: 4))
            piece(petal, odd ? 0xFFC1DD : 0xFF94C6)
        case .summer:
            piece(dot(0, 0, 10.5), 0xFF9A2E)
            c.fill(dot(0, 0, 8), with: .color(Color(hex: 0xFFF0C2)))
            for k in 0..<6 {
                let a = Double(k) * .pi / 3
                var wedge = Path()
                wedge.move(to: CGPoint(x: cos(a) * 1.4, y: sin(a) * 1.4)); wedge.addArc(center: .zero, radius: 6.8, startAngle: .radians(a - 0.38), endAngle: .radians(a + 0.38), clockwise: false); wedge.closeSubpath()
                c.fill(wedge, with: .color(Color(hex: 0xFFB13D)))
            }
        case .autumn:
            piece(MascotOutfit.mapleLeaf(12), [0xF2553D, 0xFFC93C, 0xFF8A3C][abs(n) % 3])
        }
    }

    static func star(_ r: Double) -> Path {
        var p = Path()
        p.addLines((0..<10).map { k in
            let a = Double(k) * .pi / 5 - .pi / 2, d = k % 2 == 0 ? r : r * 0.5
            return CGPoint(x: cos(a) * d, y: sin(a) * d)
        })
        p.closeSubpath()
        return p
    }

    private static func snow(_ c: GraphicsContext) {
        var f = Path()
        for k in 0..<6 {
            let a = Double(k) * .pi / 3, x = cos(a), y = sin(a)
            f.move(to: .zero); f.addLine(to: CGPoint(x: x * 11, y: y * 11))
            for s in [-1.0, 1.0] { f.move(to: CGPoint(x: x * 6.5, y: y * 6.5)); f.addLine(to: CGPoint(x: x * 6.5 + cos(a + s) * 4, y: y * 6.5 + sin(a + s) * 4)) }
        }
        c.stroke(f, with: .color(Color(hex: 0x2A5BC8)), style: StrokeStyle(lineWidth: 6.4, lineCap: .round))
        c.stroke(f, with: .color(.white), style: StrokeStyle(lineWidth: 2.8, lineCap: .round))
    }
}
