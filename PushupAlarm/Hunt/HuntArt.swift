import CoreGraphics
import Foundation

/// The slot machine's symbols, drawn the way old reel strips were printed:
/// a few flat inks inside a heavy dark outline, one highlight, nothing else.
/// Used on the reels and wherever an item is named, so the thing you are
/// sent to find looks the same everywhere.
enum HuntArt {
    // The print shop's inks.
    private static let ink = rgb(0x2A1A16), red = rgb(0xC5202E), gold = rgb(0xE0A02C), green = rgb(0x2F7D4B)
    private static let blue = rgb(0x2B5C9E), sky = rgb(0x9CC4DE), teal = rgb(0x4E9C98), brown = rgb(0x96592F)
    private static let tan = rgb(0xD39A5E), white = rgb(0xFFFDF6), grey = rgb(0xB7BEC2), dark = rgb(0x4A4F57)

    static func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }

    /// Draw `item` to fill `rect` (square). The context's y axis points down.
    static func draw(_ item: HuntItem, in c: CGContext, rect: CGRect) {
        c.saveGState()
        c.translateBy(x: rect.minX, y: rect.minY)
        c.scaleBy(x: rect.width / 100, y: rect.height / 100)
        c.setLineJoin(.round); c.setLineCap(.round)
        let p = Press(c: c)
        switch item {
        case .toilet:     toilet(p)
        case .sink:       sink(p)
        case .fridge:     fridge(p)
        case .microwave:  microwave(p)
        case .stove:      stove(p)
        case .desk:       desk(p)
        case .chair:      chair(p)
        case .clock:      clock(p)
        case .laptop:     laptop(p)
        case .television: television(p)
        case .book:       book(p)
        case .mug:        mug(p)
        case .spoon:      spoon(p)
        case .bottle:     bottle(p)
        case .plant:      plant(p)
        case .shoes:      shoe(p)
        case .backpack:   backpack(p)
        }
        c.restoreGState()
    }

    /// Lays down one shape at a time: ink fill, then outline.
    private struct Press {
        let c: CGContext

        func shape(_ fill: CGColor?, line: CGFloat = 4, _ build: (CGMutablePath) -> Void) {
            let path = CGMutablePath(); build(path)
            if let fill { c.addPath(path); c.setFillColor(fill); c.fillPath() }
            if line > 0 { c.addPath(path); c.setStrokeColor(HuntArt.ink); c.setLineWidth(line); c.strokePath() }
        }
        func box(_ fill: CGColor?, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, r: CGFloat = 0, line: CGFloat = 4) {
            shape(fill, line: line) {
                let r = min(r, w / 2, h / 2)
                $0.addRoundedRect(in: CGRect(x: x, y: y, width: w, height: h), cornerWidth: r, cornerHeight: r)
            }
        }
        func oval(_ fill: CGColor?, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, line: CGFloat = 4) {
            shape(fill, line: line) { $0.addEllipse(in: CGRect(x: x, y: y, width: w, height: h)) }
        }
        func stroke(_ colour: CGColor, _ width: CGFloat, _ build: (CGMutablePath) -> Void) {
            let path = CGMutablePath(); build(path)
            c.addPath(path); c.setStrokeColor(colour); c.setLineWidth(width); c.strokePath()
        }
        /// A line with an outline of its own (pipes, handles, legs).
        func rod(_ colour: CGColor, _ width: CGFloat, _ build: (CGMutablePath) -> Void) {
            stroke(HuntArt.ink, width + 7, build)
            stroke(colour, width, build)
        }
    }

    private static func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

    // MARK: Bathroom and kitchen

    private static func toilet(_ p: Press) {
        // Foot, bowl, seat, tank: from the side.
        p.shape(white) {
            $0.move(to: pt(40, 62)); $0.addLine(to: pt(70, 62)); $0.addQuadCurve(to: pt(66, 92), control: pt(62, 78))
            $0.addLine(to: pt(34, 92)); $0.addQuadCurve(to: pt(40, 62), control: pt(42, 76)); $0.closeSubpath()
        }
        p.shape(white) {
            $0.move(to: pt(30, 50)); $0.addLine(to: pt(90, 50))
            $0.addCurve(to: pt(58, 77), control1: pt(90, 68), control2: pt(76, 77))
            $0.addCurve(to: pt(30, 58), control1: pt(40, 77), control2: pt(32, 70)); $0.closeSubpath()
        }
        p.shape(sky, line: 0) {
            $0.move(to: pt(37, 57)); $0.addLine(to: pt(48, 57)); $0.addQuadCurve(to: pt(60, 72), control: pt(48, 69))
            $0.addQuadCurve(to: pt(37, 57), control: pt(40, 70)); $0.closeSubpath()
        }
        p.box(red, 28, 43, 65, 9, r: 4.5)
        p.box(white, 11, 12, 25, 40, r: 4)
        p.box(sky, 14.5, 23, 6, 25, r: 2, line: 0)
        p.box(white, 8, 8, 31, 9, r: 3)
        p.box(gold, 27, 22, 11, 5, r: 2.5, line: 2.5)
    }

    private static func sink(_ p: Press) {
        p.rod(grey, 7) { $0.move(to: pt(50, 50)); $0.addLine(to: pt(50, 27)); $0.addCurve(to: pt(27, 33), control1: pt(50, 8), control2: pt(27, 10)) }
        p.box(red, 57, 36, 18, 8, r: 4, line: 3.5)
        p.shape(sky, line: 3) { $0.move(to: pt(27, 38)); $0.addCurve(to: pt(27, 50), control1: pt(20, 47), control2: pt(23, 50)); $0.addCurve(to: pt(27, 38), control1: pt(31, 50), control2: pt(34, 47)); $0.closeSubpath() }
        p.shape(white) {
            $0.move(to: pt(40, 76)); $0.addLine(to: pt(60, 76)); $0.addLine(to: pt(64, 94)); $0.addLine(to: pt(36, 94)); $0.closeSubpath()
        }
        p.shape(white) {
            $0.move(to: pt(11, 58)); $0.addLine(to: pt(89, 58)); $0.addCurve(to: pt(62, 82), control1: pt(87, 74), control2: pt(76, 82))
            $0.addLine(to: pt(38, 82)); $0.addCurve(to: pt(11, 58), control1: pt(24, 82), control2: pt(13, 74)); $0.closeSubpath()
        }
        p.shape(sky, line: 0) {
            $0.move(to: pt(19, 63)); $0.addLine(to: pt(33, 63)); $0.addQuadCurve(to: pt(42, 77), control: pt(35, 73)); $0.addQuadCurve(to: pt(19, 63), control: pt(24, 76)); $0.closeSubpath()
        }
        p.box(white, 6, 51, 88, 9, r: 4)
    }

    private static func fridge(_ p: Press) {
        p.box(ink, 27, 90, 9, 6, r: 1, line: 2); p.box(ink, 64, 90, 9, 6, r: 1, line: 2)
        p.box(teal, 21, 6, 58, 86, r: 12)
        p.box(rgb(0x8CC9C2), 27, 13, 7, 20, r: 3.5, line: 0); p.box(rgb(0x8CC9C2), 27, 46, 7, 36, r: 3.5, line: 0)
        p.stroke(ink, 4) { $0.move(to: pt(21, 39)); $0.addLine(to: pt(79, 39)) }
        p.box(white, 64, 19, 7, 14, r: 3, line: 3); p.box(white, 64, 46, 7, 20, r: 3, line: 3)
        p.box(gold, 40, 20, 16, 7, r: 3.5, line: 2.5)
    }

    private static func microwave(_ p: Press) {
        p.box(ink, 15, 76, 10, 7, r: 1, line: 2); p.box(ink, 75, 76, 10, 7, r: 1, line: 2)
        p.box(red, 5, 22, 90, 56, r: 8)
        p.box(rgb(0xE8606A), 11, 27, 52, 4, r: 2, line: 0)
        p.box(gold, 13, 34, 50, 34, r: 5)
        p.shape(rgb(0xFFE3A1), line: 0) { $0.move(to: pt(19, 62)); $0.addLine(to: pt(39, 38)); $0.addLine(to: pt(49, 38)); $0.addLine(to: pt(29, 62)); $0.closeSubpath() }
        p.box(white, 71, 31, 17, 10, r: 2, line: 3)
        for y in [48, 57, 66] as [CGFloat] { for x in [71, 81.5] as [CGFloat] { p.box(white, x, y, 6.5, 5, r: 1.5, line: 2) } }
    }

    private static func stove(_ p: Press) {
        p.box(ink, 16, 90, 9, 6, r: 1, line: 2); p.box(ink, 75, 90, 9, 6, r: 1, line: 2)
        // A pan on the back ring.
        p.rod(ink, 1) { $0.move(to: pt(62, 17)); $0.addLine(to: pt(88, 11)) }
        p.shape(dark) { $0.move(to: pt(28, 13)); $0.addLine(to: pt(64, 13)); $0.addLine(to: pt(60, 26)); $0.addLine(to: pt(32, 26)); $0.closeSubpath() }
        p.box(white, 11, 28, 78, 64, r: 5)
        p.box(grey, 8, 25, 84, 9, r: 3)
        for x in [24, 41, 59, 76] as [CGFloat] { p.oval(red, x - 5, 38, 10, 10, line: 3) }
        p.box(dark, 21, 60, 58, 24, r: 4)
        p.shape(gold, line: 0) { $0.move(to: pt(28, 80)); $0.addCurve(to: pt(50, 66), control1: pt(28, 72), control2: pt(38, 74)); $0.addCurve(to: pt(72, 80), control1: pt(62, 74), control2: pt(72, 72)); $0.closeSubpath() }
        p.box(grey, 27, 53, 46, 4.5, r: 2, line: 2.5)
    }

    private static func mug(_ p: Press) {
        for (x, y) in [(33, 30), (50, 27), (67, 30)] as [(CGFloat, CGFloat)] {
            p.stroke(ink, 4) { $0.move(to: pt(x, y)); $0.addCurve(to: pt(x, y - 21), control1: pt(x - 9, y - 8), control2: pt(x + 9, y - 13)) }
        }
        p.rod(red, 7) { $0.addArc(center: pt(74, 60), radius: 13, startAngle: -1.35, endAngle: 1.35, clockwise: false) }
        p.shape(red) {
            $0.move(to: pt(18, 38)); $0.addLine(to: pt(76, 38)); $0.addLine(to: pt(74, 80)); $0.addQuadCurve(to: pt(64, 91), control: pt(73, 91))
            $0.addLine(to: pt(30, 91)); $0.addQuadCurve(to: pt(20, 80), control: pt(21, 91)); $0.closeSubpath()
        }
        p.box(rgb(0xE8606A), 25, 47, 7, 34, r: 3.5, line: 0)
        p.oval(brown, 18, 32, 58, 13)
        p.box(white, 40, 55, 24, 7, r: 0, line: 0); p.box(white, 40, 66, 24, 7, r: 0, line: 0)
    }

    private static func spoon(_ p: Press) {
        p.c.saveGState()
        p.c.translateBy(x: 50, y: 50); p.c.rotate(by: .pi / 4.6); p.c.translateBy(x: -50, y: -50)
        p.shape(grey) {
            $0.move(to: pt(46.5, 40)); $0.addLine(to: pt(53.5, 40)); $0.addLine(to: pt(57, 92)); $0.addQuadCurve(to: pt(43, 92), control: pt(50, 102)); $0.closeSubpath()
        }
        p.shape(grey) {
            $0.move(to: pt(50, 50)); $0.addCurve(to: pt(50, -4), control1: pt(24, 44), control2: pt(26, -4)); $0.addCurve(to: pt(50, 50), control1: pt(74, -4), control2: pt(76, 44)); $0.closeSubpath()
        }
        p.shape(white, line: 0) {
            $0.move(to: pt(44, 34)); $0.addCurve(to: pt(46, 6), control1: pt(35, 26), control2: pt(37, 9)); $0.addCurve(to: pt(44, 34), control1: pt(43, 14), control2: pt(41, 24)); $0.closeSubpath()
        }
        p.stroke(white, 3) { $0.move(to: pt(49, 60)); $0.addLine(to: pt(49.5, 88)) }
        p.c.restoreGState()
    }

    private static func bottle(_ p: Press) {
        p.shape(green) {
            $0.move(to: pt(42, 16)); $0.addLine(to: pt(58, 16)); $0.addLine(to: pt(58, 32)); $0.addCurve(to: pt(70, 52), control1: pt(59, 42), control2: pt(70, 42))
            $0.addLine(to: pt(70, 88)); $0.addQuadCurve(to: pt(64, 95), control: pt(70, 95)); $0.addLine(to: pt(36, 95)); $0.addQuadCurve(to: pt(30, 88), control: pt(30, 95))
            $0.addLine(to: pt(30, 52)); $0.addCurve(to: pt(42, 32), control1: pt(30, 42), control2: pt(41, 42)); $0.closeSubpath()
        }
        p.stroke(rgb(0x7DB98F), 5) { $0.move(to: pt(38, 50)); $0.addQuadCurve(to: pt(46, 36), control: pt(39, 43)) }
        p.box(gold, 39, 5, 22, 13, r: 3)
        p.box(white, 30, 58, 40, 24)
        p.oval(red, 42, 62, 16, 16, line: 2.5)
    }

    // MARK: Around the house

    private static func desk(_ p: Press) {
        p.box(brown, 11, 42, 9, 50, r: 1)
        p.box(tan, 52, 42, 37, 46, r: 2)
        p.stroke(ink, 3.5) { $0.move(to: pt(52, 57)); $0.addLine(to: pt(89, 57)); $0.move(to: pt(52, 72)); $0.addLine(to: pt(89, 72)) }
        for y in [49.5, 64.5, 80] as [CGFloat] { p.oval(gold, 67.5, y - 3, 6, 6, line: 2.5) }
        p.box(brown, 5, 33, 90, 10, r: 3)
        // A lamp on it.
        p.stroke(ink, 4) { $0.move(to: pt(28, 32)); $0.addLine(to: pt(28, 20)) }
        p.shape(red, line: 3.5) { $0.move(to: pt(22, 6)); $0.addLine(to: pt(34, 6)); $0.addLine(to: pt(41, 21)); $0.addLine(to: pt(15, 21)); $0.closeSubpath() }
    }

    private static func chair(_ p: Press) {
        p.rod(tan, 5) { $0.move(to: pt(30, 56)); $0.addLine(to: pt(25, 92)) }
        p.rod(tan, 5) { $0.move(to: pt(70, 56)); $0.addLine(to: pt(75, 92)) }
        p.stroke(ink, 4) { $0.move(to: pt(29, 77)); $0.addLine(to: pt(71, 77)) }
        p.rod(tan, 5) { $0.move(to: pt(31, 54)); $0.addLine(to: pt(28, 12)) }
        p.rod(tan, 5) { $0.move(to: pt(69, 54)); $0.addLine(to: pt(72, 12)) }
        p.box(red, 23, 8, 54, 17, r: 7)
        p.box(red, 27, 31, 46, 9, r: 4)
        p.shape(red) {
            $0.move(to: pt(26, 52)); $0.addLine(to: pt(74, 52)); $0.addQuadCurve(to: pt(82, 65), control: pt(82, 54)); $0.addLine(to: pt(18, 65)); $0.addQuadCurve(to: pt(26, 52), control: pt(18, 54)); $0.closeSubpath()
        }
        p.box(rgb(0xE8606A), 30, 12, 26, 4, r: 2, line: 0)
    }

    private static func clock(_ p: Press) {
        p.oval(gold, 8, 8, 84, 84, line: 4.5)
        p.oval(white, 18, 18, 64, 64)
        for i in 0..<12 {
            let a = CGFloat(i) * .pi / 6, long: CGFloat = i % 3 == 0 ? 8 : 4
            p.stroke(ink, i % 3 == 0 ? 4 : 2.5) {
                $0.move(to: pt(50 + 27 * sin(a), 50 - 27 * cos(a))); $0.addLine(to: pt(50 + (27 - long) * sin(a), 50 - (27 - long) * cos(a)))
            }
        }
        p.stroke(ink, 5.5) { $0.move(to: pt(50, 50)); $0.addLine(to: pt(37, 42)) }
        p.stroke(ink, 4.5) { $0.move(to: pt(50, 50)); $0.addLine(to: pt(62, 32)) }
        p.oval(red, 46, 46, 8, 8, line: 2.5)
    }

    private static func laptop(_ p: Press) {
        p.box(dark, 17, 18, 66, 48, r: 5)
        p.box(sky, 23, 24, 54, 36, r: 1.5, line: 3)
        p.shape(white, line: 0) { $0.move(to: pt(30, 58)); $0.addLine(to: pt(50, 26)); $0.addLine(to: pt(60, 26)); $0.addLine(to: pt(40, 58)); $0.closeSubpath() }
        p.shape(grey) { $0.move(to: pt(17, 67)); $0.addLine(to: pt(83, 67)); $0.addLine(to: pt(96, 82)); $0.addLine(to: pt(4, 82)); $0.closeSubpath() }
        p.stroke(ink, 2.5) { $0.move(to: pt(22, 72)); $0.addLine(to: pt(78, 72)) }
        p.box(white, 42, 75, 16, 4.5, r: 1.5, line: 2)
    }

    private static func television(_ p: Press) {
        p.stroke(ink, 4) { $0.move(to: pt(33, 7)); $0.addLine(to: pt(50, 27)); $0.addLine(to: pt(69, 4)) }
        p.oval(red, 29.5, 3, 7, 7, line: 2.5); p.oval(red, 65.5, 1, 7, 7, line: 2.5)
        p.rod(brown, 3) { $0.move(to: pt(26, 84)); $0.addLine(to: pt(20, 93)) }
        p.rod(brown, 3) { $0.move(to: pt(74, 84)); $0.addLine(to: pt(80, 93)) }
        p.box(tan, 6, 26, 88, 59, r: 9)
        p.shape(sky) {
            $0.move(to: pt(16, 36)); $0.addQuadCurve(to: pt(67, 36), control: pt(41, 31)); $0.addQuadCurve(to: pt(67, 75), control: pt(71, 55)); $0.addQuadCurve(to: pt(16, 75), control: pt(41, 80)); $0.addQuadCurve(to: pt(16, 36), control: pt(12, 55)); $0.closeSubpath()
        }
        p.shape(white, line: 0) { $0.move(to: pt(22, 70)); $0.addLine(to: pt(41, 38)); $0.addLine(to: pt(51, 38)); $0.addLine(to: pt(32, 70)); $0.closeSubpath() }
        p.oval(gold, 75, 36, 12, 12, line: 3); p.oval(gold, 75, 52, 12, 12, line: 3)
        p.stroke(ink, 2.5) { for y in [70, 75] as [CGFloat] { $0.move(to: pt(75, y)); $0.addLine(to: pt(87, y)) } }
    }

    private static func book(_ p: Press) {
        p.shape(blue) { $0.move(to: pt(4, 26)); $0.addLine(to: pt(96, 26)); $0.addLine(to: pt(96, 86)); $0.addLine(to: pt(4, 86)); $0.closeSubpath() }
        for side in [-1, 1] as [CGFloat] {
            func x(_ d: CGFloat) -> CGFloat { 50 + side * d }
            p.shape(white) {
                $0.move(to: pt(50, 27)); $0.addCurve(to: pt(x(40), 19), control1: pt(x(10), 15), control2: pt(x(28), 14)); $0.addLine(to: pt(x(40), 75))
                $0.addCurve(to: pt(50, 83), control1: pt(x(28), 70), control2: pt(x(10), 71)); $0.closeSubpath()
            }
            for y in [34, 44, 54] as [CGFloat] { p.stroke(rgb(0x8D7F72), 2.8) { $0.move(to: pt(x(9), y - 3)); $0.addQuadCurve(to: pt(x(33), y - 3), control: pt(x(21), y - 7)) } }
        }
        p.shape(red, line: 3) { $0.move(to: pt(56, 78)); $0.addLine(to: pt(66, 76)); $0.addLine(to: pt(66, 97)); $0.addLine(to: pt(61, 91)); $0.addLine(to: pt(56, 98)); $0.closeSubpath() }
    }

    private static func plant(_ p: Press) {
        let leaf = rgb(0x3E9A5C)
        func blade(_ tip: CGPoint, _ a: CGPoint, _ b: CGPoint, _ fill: CGColor) {
            p.shape(fill, line: 3.5) { $0.move(to: pt(50, 63)); $0.addQuadCurve(to: tip, control: a); $0.addQuadCurve(to: pt(50, 63), control: b); $0.closeSubpath() }
        }
        blade(pt(12, 40), pt(20, 62), pt(30, 34), green); blade(pt(88, 40), pt(80, 62), pt(70, 34), green)
        blade(pt(24, 12), pt(20, 42), pt(46, 22), leaf); blade(pt(76, 12), pt(80, 42), pt(54, 22), leaf)
        blade(pt(50, 2), pt(34, 32), pt(66, 32), green)
        p.stroke(rgb(0x9FD3A8), 2.5) { $0.move(to: pt(50, 56)); $0.addLine(to: pt(50, 16)) }
        p.shape(rgb(0xC9623A)) { $0.move(to: pt(27, 68)); $0.addLine(to: pt(73, 68)); $0.addLine(to: pt(67, 95)); $0.addLine(to: pt(33, 95)); $0.closeSubpath() }
        p.box(rgb(0xC9623A), 22, 60, 56, 12, r: 3)
        p.box(rgb(0xE59A77), 28, 64, 22, 3.5, r: 1.5, line: 0)
    }

    private static func shoe(_ p: Press) {
        p.shape(red) {
            $0.move(to: pt(8, 34)); $0.addQuadCurve(to: pt(24, 38), control: pt(16, 42)); $0.addQuadCurve(to: pt(40, 24), control: pt(34, 34))
            $0.addCurve(to: pt(70, 52), control1: pt(50, 40), control2: pt(58, 48)); $0.addCurve(to: pt(95, 70), control1: pt(86, 55), control2: pt(95, 58))
            $0.addLine(to: pt(95, 74)); $0.addLine(to: pt(7, 74)); $0.addQuadCurve(to: pt(8, 34), control: pt(4, 52)); $0.closeSubpath()
        }
        p.shape(white, line: 3.5) { $0.move(to: pt(74, 54)); $0.addCurve(to: pt(95, 74), control1: pt(88, 56), control2: pt(95, 60)); $0.addLine(to: pt(74, 74)); $0.addQuadCurve(to: pt(74, 54), control: pt(68, 64)); $0.closeSubpath() }
        for (x, y) in [(43, 37), (50, 44), (58, 50)] as [(CGFloat, CGFloat)] { p.stroke(white, 4.5) { $0.move(to: pt(x, y)); $0.addLine(to: pt(x - 9, y + 8)) } }
        p.stroke(white, 5) { $0.move(to: pt(14, 60)); $0.addQuadCurve(to: pt(38, 56), control: pt(26, 66)) }
        p.box(white, 4, 72, 93, 13, r: 5)
        p.stroke(blue, 3) { $0.move(to: pt(9, 78.5)); $0.addLine(to: pt(92, 78.5)) }
    }

    private static func backpack(_ p: Press) {
        p.rod(gold, 4) { $0.move(to: pt(39, 16)); $0.addCurve(to: pt(61, 16), control1: pt(39, 2), control2: pt(61, 2)) }
        p.box(green, 8, 52, 18, 32, r: 7); p.box(green, 74, 52, 18, 32, r: 7)
        p.shape(green) {
            $0.move(to: pt(18, 86)); $0.addLine(to: pt(18, 40)); $0.addCurve(to: pt(50, 12), control1: pt(18, 22), control2: pt(32, 12)); $0.addCurve(to: pt(82, 40), control1: pt(68, 12), control2: pt(82, 22))
            $0.addLine(to: pt(82, 86)); $0.addQuadCurve(to: pt(74, 94), control: pt(82, 94)); $0.addLine(to: pt(26, 94)); $0.addQuadCurve(to: pt(18, 86), control: pt(18, 94)); $0.closeSubpath()
        }
        p.stroke(rgb(0x7DB98F), 5) { $0.move(to: pt(28, 40)); $0.addQuadCurve(to: pt(42, 22), control: pt(29, 27)) }
        p.stroke(ink, 3.5) { $0.move(to: pt(28, 46)); $0.addLine(to: pt(72, 46)) }
        p.box(gold, 28, 56, 44, 30, r: 6)
        p.stroke(ink, 3.5) { $0.move(to: pt(28, 67)); $0.addLine(to: pt(72, 67)) }
        p.box(white, 45.5, 63, 9, 11, r: 2, line: 3)
    }
}
