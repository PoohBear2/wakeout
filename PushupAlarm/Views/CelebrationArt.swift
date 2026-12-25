import SwiftUI

/// How the success screen dresses for the look of the app: a bright sky with
/// turning rays, the name painted to match, and things raining down.
struct CelebrationLook {
    let season: Season
    /// Top to bottom.
    let sky: [Color]
    /// The big button.
    let pop: Color

    init(_ season: Season, bedtime: Bool = false) {
        self.season = season
        func hex(_ values: UInt32...) -> [Color] { values.map { Color(hex: $0) } }
        if bedtime {
            sky = hex(0x2B2370, 0x5B46B8, 0x9A7BE8); pop = Color(hex: 0xFFE27A)
            return
        }
        switch season {
        case .classic:      sky = hex(0x7C5CFF, 0xFF6FA8, 0xFFB26B); pop = Color(hex: 0xFFD84D)
        case .christmas:    sky = hex(0x0F6B4F, 0x1FA06E, 0x8ADDB0); pop = Color(hex: 0xFFD84D)
        case .valentines:   sky = hex(0xF0477F, 0xFF7FA9, 0xFFC3D6); pop = Color(hex: 0xFFE27A)
        case .halloween:    sky = hex(0x3B1F78, 0x8A45C9, 0xFF9340); pop = Color(hex: 0xB6F24D)
        case .easter:       sky = hex(0x7CCBFF, 0xB9B4FF, 0xFFC4DD); pop = Color(hex: 0xFFE37D)
        case .lunarNewYear: sky = hex(0xB3122B, 0xE8283F, 0xFF8A4C); pop = Color(hex: 0xFFD24A)
        case .newYear:      sky = hex(0x1D1558, 0x5140C2, 0xE0569A); pop = Color(hex: 0xFFD24A)
        case .winter:       sky = hex(0x2A5BC8, 0x4DA6F2, 0xBDEBFF); pop = Color(hex: 0xFFE27A)
        case .spring:       sky = hex(0x4DBD74, 0x9BE08A, 0xFFD3E6); pop = Color(hex: 0xFFE05C)
        case .summer:       sky = hex(0x17A6DC, 0x4FD0E0, 0xFFE08A); pop = Color(hex: 0xFFE05C)
        case .autumn:       sky = hex(0xB8431F, 0xF0803A, 0xFFCF7A); pop = Color(hex: 0xFFE27A)
        }
    }
}

// MARK: - The sky

/// The sky, with rays of light turning slowly behind the logo.
struct CelebrationSky: View {
    let look: CelebrationLook
    /// How far down the rays start, as a share of the height.
    var from: CGFloat = 0.27
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { timeline in
            let t = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, size in
                Self.draw(in: context, size: size, look: look, from: from, time: t)
            }
        }
        .accessibilityHidden(true)
    }

    static func draw(in c: GraphicsContext, size: CGSize, look: CelebrationLook, from: CGFloat, time t: Double) {
        let all = Path(CGRect(origin: .zero, size: size))
        c.fill(all, with: .linearGradient(Gradient(colors: look.sky), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
        // Far enough to clear the corners of an iPad on its side.
        let o = CGPoint(x: size.width / 2, y: size.height * from), far = size.height + size.width
        var rays = Path()
        let n = 14, turn = (t * 0.09).truncatingRemainder(dividingBy: 2 * .pi)
        for k in 0..<n {
            let a = Double(k) * 2 * .pi / Double(n) + turn, w = .pi / Double(n) * 0.52
            rays.move(to: o)
            rays.addLine(to: CGPoint(x: o.x + cos(a - w) * far, y: o.y + sin(a - w) * far))
            rays.addLine(to: CGPoint(x: o.x + cos(a + w) * far, y: o.y + sin(a + w) * far))
            rays.closeSubpath()
        }
        c.fill(rays, with: .radialGradient(Gradient(colors: [.white.opacity(0.34), .white.opacity(0.05)]), center: o, startRadius: 0, endRadius: size.height * 0.62))
        c.fill(all, with: .radialGradient(Gradient(colors: [.white.opacity(0.35), .white.opacity(0)]), center: o, startRadius: 0, endRadius: min(size.width, size.height * 0.5) * 0.6))
    }
}

// MARK: - The name

/// "Wakeout" in the same big letters, painted for the look: candy cane,
/// pink hearts, gold, slime… with a dark edge and a white rim like a sticker.
struct Wordmark: View {
    let size: CGFloat
    let season: Season
    /// The white rim, the shadow and the look's little things (stars,
    /// snowflakes…) on it, for lying on a picture. Off: just the letters.
    var sticker = true
    /// Only some of the layers it is painted in, and only one of the
    /// letters: `PartyWordmark` moves them one by one.
    var parts = Part.all
    var letter: Int?

    struct Part: OptionSet, Hashable {
        let rawValue: Int
        static let rim = Part(rawValue: 1), edge = Part(rawValue: 2), face = Part(rawValue: 4), bits = Part(rawValue: 8)
        static let all: Part = [.rim, .edge, .face, .bits]
    }

    static let name = "Wakeout"

    /// The name, or one letter of it where it stands in the name.
    static func lettering(_ size: CGFloat, only letter: Int? = nil) -> some View {
        text(size, only: letter).lineLimit(1).fixedSize()
    }
    private static func text(_ size: CGFloat, only letter: Int? = nil) -> Text {
        var s = AttributedString(name)
        s.foregroundColor = letter == nil ? .black : .clear
        if let letter {
            let at = s.index(s.startIndex, offsetByCharacters: letter)
            s[at..<s.index(at, offsetByCharacters: 1)].foregroundColor = .black
        }
        return Text(s).font(.system(size: size, weight: .heavy)).tracking(-2 + size * 0.03)
    }

    /// The foot of a letter, which it turns and grows about.
    static func pivot(of letter: Int) -> UnitPoint { UnitPoint(x: middles[letter], y: 0.8) }
    /// The middle of each letter, as a share of the name's width.
    private static let middles: [CGFloat] = {
        #if canImport(UIKit)
        let font = UIFont.systemFont(ofSize: 72, weight: .heavy)
        #else
        let font = NSFont.systemFont(ofSize: 72, weight: .heavy)
        #endif
        let ends = (0...name.count).map { (String(name.prefix($0)) as NSString).size(withAttributes: [.font: font]).width }
        return (0..<name.count).map { (ends[$0] + ends[$0 + 1]) / 2 / ends[name.count] }
    }()

    var body: some View {
        let room = size * 0.62
        Self.lettering(size)
            .hidden()
            .padding(room)
            .overlay {
                Canvas { context, area in
                    Self.draw(in: context, area: area, size: size, season: season, sticker: sticker, parts: parts,
                              text: context.resolve(Self.text(size, only: letter)))
                }
            }
            .padding(-room)
            .accessibilityHidden(true)
    }

    static func draw(in c: GraphicsContext, area: CGSize, size: CGFloat, season: Season, sticker: Bool = true, parts: Part = .all,
                     text: GraphicsContext.ResolvedText) {
        let mid = CGPoint(x: area.width / 2, y: area.height / 2)
        // Capital height only: where the paint has to be.
        let wide = text.measure(in: CGSize(width: 10_000, height: 10_000)).width
        let box = CGRect(x: mid.x - wide / 2, y: mid.y - size * 0.36, width: wide, height: size * 0.72)

        /// The letters in one colour, grown by `r` all round.
        func letters(_ color: Color, grow r: CGFloat, dy: CGFloat = 0, in g: GraphicsContext) {
            g.drawLayer { layer in
                let steps = r > 0 ? 20 : 1
                for k in 0..<steps {
                    let a = Double(k) * 2 * .pi / Double(steps)
                    layer.draw(text, at: CGPoint(x: mid.x + cos(a) * r, y: mid.y + sin(a) * r + dy))
                }
                layer.draw(text, at: CGPoint(x: mid.x, y: mid.y + dy))
                layer.blendMode = .sourceIn
                layer.fill(Path(CGRect(origin: .zero, size: area)), with: .color(color))
            }
        }

        if sticker, parts.contains(.rim) {
            var soft = c
            soft.addFilter(.shadow(color: .black.opacity(0.28), radius: size * 0.09, y: size * 0.07))
            letters(.white, grow: size * 0.085, in: soft)
        }
        if parts.contains(.edge) { letters(MascotArt.ink, grow: size * 0.042, dy: size * 0.018, in: c) }
        if parts.contains(.face) { face(c, area, mid, box, size, season, sticker, text) }
        guard sticker, parts.contains(.bits) else { return }
        // Two of the look's little things, perched on the first and last letters.
        for (x, y, k, turn, n) in [(0.52, -0.44, 1.25, 0.32, 1), (-0.53, 0.36, 1.0, -0.4, 2)] as [(CGFloat, CGFloat, CGFloat, Double, Int)] {
            var at = c
            at.translateBy(x: mid.x + wide * x, y: mid.y + size * y); at.rotate(by: .radians(turn))
            at.scaleBy(x: size * k / 58, y: size * k / 58)
            // Valentine's odd hearts are the pink of its own sky.
            ThemeBit.draw(at, season, season == .valentines ? 2 : n, sleepy: false)
        }
    }

    /// The paint, and what lies on it.
    private static func face(_ c: GraphicsContext, _ area: CGSize, _ mid: CGPoint, _ box: CGRect, _ size: CGFloat, _ season: Season,
                             _ sticker: Bool, _ text: GraphicsContext.ResolvedText) {
        c.drawLayer { layer in
            layer.draw(text, at: mid)
            layer.blendMode = .sourceAtop
            paint(layer, season, box, size, onWhite: !sticker)
        }
        // What lies along the top edge of every stroke: snow, slime or shine.
        let crust: (Color, CGFloat)
        switch season {
        case .christmas, .winter: crust = (.white, sticker ? 0.085 : 0.05)
        case .halloween:          crust = (Color(hex: 0xB6F24D), 0.085)
        default:                  crust = (.white.opacity(0.55), 0.04)
        }
        c.drawLayer { layer in
            layer.draw(text, at: mid)
            layer.blendMode = .destinationOut
            layer.draw(text, at: CGPoint(x: mid.x, y: mid.y + size * crust.1))
            layer.blendMode = .sourceIn
            layer.fill(Path(CGRect(origin: .zero, size: area)), with: .color(crust.0))
        }
    }

    /// `onWhite`: small, on the banner's white plate, where white paint would
    /// eat the letters.
    private static func paint(_ c: GraphicsContext, _ season: Season, _ b: CGRect, _ size: CGFloat, onWhite: Bool) {
        func fade(_ colors: UInt32...) {
            c.fill(Path(b.insetBy(dx: -40, dy: 0)), with: .linearGradient(Gradient(colors: colors.map { Color(hex: $0) }), startPoint: CGPoint(x: 0, y: b.minY), endPoint: CGPoint(x: 0, y: b.maxY)))
            // The rest of the letter box, should a glyph reach past the cap height.
            c.fill(Path(CGRect(x: b.minX - 40, y: b.minY - 60, width: b.width + 80, height: 60.5)), with: .color(Color(hex: colors[0])))
            c.fill(Path(CGRect(x: b.minX - 40, y: b.maxY - 0.5, width: b.width + 80, height: 60)), with: .color(Color(hex: colors[colors.count - 1])))
        }
        func scatter(every step: CGFloat, _ draw: (GraphicsContext, Int) -> Void) {
            var i = 0
            for row in 0..<3 {
                for x in stride(from: b.minX + (row % 2 == 0 ? 0 : step / 2), through: b.maxX, by: step) {
                    var at = c
                    at.translateBy(x: x, y: b.minY + b.height * (0.2 + 0.32 * CGFloat(row))); at.scaleBy(x: size / 100, y: size / 100)
                    draw(at, i); i += 1
                }
            }
        }
        switch season {
        case .classic:
            fade(0xFFF08A, 0xFFB86B, 0xFF5C97)
        case .christmas:
            fade(0xF23A50, 0xE4263D)
            var stripes = Path()
            for x in stride(from: b.minX - b.height, through: b.maxX + b.height, by: size * 0.34) {
                stripes.move(to: CGPoint(x: x, y: b.maxY + 20)); stripes.addLine(to: CGPoint(x: x + b.height * 0.8 + 16, y: b.minY - 20))
            }
            c.stroke(stripes, with: .color(Color(hex: onWhite ? 0xFF7F8C : 0xFFF6F2)), lineWidth: size * (onWhite ? 0.08 : 0.12))
        case .valentines:
            fade(0xFF9CC4, 0xF0477F, 0xD6215A)
            scatter(every: size * 0.34) { g, _ in g.fill(MascotOutfit.heart(8), with: .color(.white.opacity(0.75))) }
        case .halloween:
            fade(0xFFB03C, 0xFF7A1A, 0x8A45C9)
        case .easter:
            let bands: [UInt32] = [0xFF9CC4, 0xFFD95C, 0x7FDDB0, 0xA98BFF]
            fade(0xFF9CC4, 0xA98BFF)
            for (k, color) in bands.enumerated() {
                let y = b.minY + b.height * CGFloat(k) / 4
                var band = Path()
                band.move(to: CGPoint(x: b.minX - 20, y: y))
                for j in 0...60 { band.addLine(to: CGPoint(x: b.minX - 20 + CGFloat(j) * size * 0.1, y: y + (j % 2 == 0 ? 0 : size * 0.07))) }
                band.addLine(to: CGPoint(x: b.maxX + 200, y: b.maxY + 60)); band.addLine(to: CGPoint(x: b.minX - 20, y: b.maxY + 60)); band.closeSubpath()
                c.fill(band, with: .color(Color(hex: color)))
            }
        case .lunarNewYear:
            fade(0xFFF6BE, 0xFFC636, 0xE8891A)
        case .newYear:
            fade(0xFFF3C2, 0xFFCB45, 0xFF7DB4)
            scatter(every: size * 0.22) { g, i in g.fill(MascotArt.star(i % 3 == 0 ? 8 : 5), with: .color(.white.opacity(0.95))) }
        case .winter:
            fade(0xC4F0FF, 0x5BB8F7, 0x2F6FE0)
        case .spring:
            fade(0xFFC1DD, 0xFF7DB8, 0x5CC46A)
        case .summer:
            fade(0xFFE05C, 0xFF9A3D, 0xFF5C8A)
        case .autumn:
            fade(0xFFD84D, 0xF58A2E, 0xC93A24)
        }
    }
}

// MARK: - Stickers

/// A white card with a dark edge and a solid lip, like everything in the games.
struct StickerCard: ViewModifier {
    var fill: Color = .white
    var corner: CGFloat = 22
    var lip: CGFloat = 5

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        content
            .background(fill, in: shape)
            .overlay(shape.strokeBorder(MascotArt.ink, lineWidth: 2.6))
            .background(shape.fill(MascotArt.ink).offset(y: lip))
            .padding(.bottom, lip)
    }
}

extension View {
    func sticker(_ fill: Color = .white, corner: CGFloat = 22, lip: CGFloat = 5) -> some View {
        modifier(StickerCard(fill: fill, corner: corner, lip: lip))
    }
}

/// A chunky button that goes down when pressed.
struct StickerButtonStyle: ButtonStyle {
    var fill: Color

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous), down: CGFloat = configuration.isPressed ? 4 : 0
        configuration.label
            .font(.headline.weight(.heavy))
            .foregroundStyle(MascotArt.ink)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity)
            .frame(height: 54)
            .background(fill, in: shape)
            .overlay(shape.strokeBorder(MascotArt.ink, lineWidth: 2.6))
            .offset(y: down)
            .background(shape.fill(MascotArt.ink).offset(y: 5))
            .padding(.bottom, 5)
            .contentShape(shape)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }
}

/// The streak's flame: one of Wakey's family, and it never sits still.
struct FlameBuddy: View {
    var size: CGFloat = 58
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { timeline in
            let t = reduceMotion ? 0.4 : timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, area in Self.draw(in: context, area: area, time: t) }
        }
        .frame(width: size, height: size * 1.12)
        .accessibilityHidden(true)
    }

    static func draw(in context: GraphicsContext, area: CGSize, time t: Double) {
        var c = context
        c.scaleBy(x: area.width / 100, y: area.width / 100)
        let sway = 5 * sin(t * 5), lick = 4 * sin(t * 7.3)
        func flame(_ k: Double, _ lift: Double) -> Path {
            // Round at the bottom, a curling tip, a small lick on the left.
            func p(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: 50 + (x - 50) * k, y: 104 - (104 - y) * k - lift) }
            var f = Path()
            f.move(to: p(50, 104))
            f.addCurve(to: p(12, 66), control1: p(26, 104), control2: p(12, 88))
            f.addCurve(to: p(24 + lick * 0.4, 36), control1: p(12, 54), control2: p(20, 48))
            f.addCurve(to: p(35, 48), control1: p(27, 42), control2: p(30, 46))
            f.addCurve(to: p(56 + sway, 6), control1: p(34, 30), control2: p(42, 16))
            f.addCurve(to: p(88, 66), control1: p(58 + sway * 0.5, 28), control2: p(88, 40))
            f.addCurve(to: p(50, 104), control1: p(88, 88), control2: p(74, 104))
            f.closeSubpath()
            return f
        }
        let outer = flame(1, 0)
        c.stroke(outer, with: .color(MascotArt.ink), style: StrokeStyle(lineWidth: 9, lineJoin: .round))
        c.fill(outer, with: .linearGradient(Gradient(colors: [Color(hex: 0xFF4D3D), Color(hex: 0xFF8A2B)]), startPoint: CGPoint(x: 50, y: 10), endPoint: CGPoint(x: 50, y: 100)))
        c.fill(flame(0.66, 3), with: .linearGradient(Gradient(colors: [Color(hex: 0xFFC93C), Color(hex: 0xFFF08A)]), startPoint: CGPoint(x: 50, y: 40), endPoint: CGPoint(x: 50, y: 100)))
        let k = t.truncatingRemainder(dividingBy: 3.3), open = k < 0.14 ? max(0.12, abs(k - 0.07) / 0.07) : 1
        for s in [-1.0, 1.0] {
            c.fill(Path(ellipseIn: CGRect(x: 50 + s * 13 - 4.6, y: 75 - 5.4 * open, width: 9.2, height: 10.8 * open)), with: .color(MascotArt.ink))
            if open > 0.5 { c.fill(Path(ellipseIn: CGRect(x: 50 + s * 13 - 3, y: 71, width: 3.6, height: 3.6)), with: .color(.white)) }
            c.fill(Path(ellipseIn: CGRect(x: 50 + s * 22 - 5, y: 81, width: 10, height: 6)), with: .color(Color(hex: 0xFF8A7A)))
        }
        var smile = Path()
        smile.move(to: CGPoint(x: 43, y: 82)); smile.addQuadCurve(to: CGPoint(x: 57, y: 82), control: CGPoint(x: 50, y: 93)); smile.closeSubpath()
        c.fill(smile, with: .color(MascotArt.ink))
    }
}

/// The last seven days, a star for each one won: they jump up in turn with
/// the cheering, and today's drops in when the tune starts its second half.
struct WeekStars: View {
    /// Oldest first; the last one is today.
    let days: [(letter: String, done: Bool)]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(days.enumerated()), id: \.offset) { index, day in
                let today = index == days.count - 1
                VStack(spacing: 3) {
                    Text(day.letter)
                        .font(.caption2.weight(.heavy))
                        .foregroundStyle(MascotArt.ink.opacity(today ? 1 : 0.5))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Canvas { context, area in
                        var c = context
                        c.translateBy(x: area.width / 2, y: area.height / 2 + 1)
                        let star = ThemeBit.star(min(area.width, area.height) / 2 - 2)
                        if day.done {
                            c.stroke(star, with: .color(MascotArt.ink), style: StrokeStyle(lineWidth: 5, lineJoin: .round))
                            c.fill(star, with: .color(Color(hex: today ? 0xFFC21F : 0xFFDD66)))
                        } else {
                            c.stroke(star, with: .color(MascotArt.ink.opacity(0.12)), style: StrokeStyle(lineWidth: 4, lineJoin: .round))
                            c.fill(star, with: .color(Color(hex: 0xEFEAF2)))
                        }
                    }
                    .frame(height: today ? 34 : 28)
                    .frame(height: 34)
                    .modifier(StarStep(index: index, today: today, done: day.done))
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}

private struct StarStep: ViewModifier {
    let index: Int
    let today: Bool
    let done: Bool
    @Environment(\.party) private var party

    func body(content: Content) -> some View {
        TimelineView(.animation(paused: party.isPaused)) { timeline in
            let beat = party.isOver ? 1000 : party.beat(timeline.date)
            // Today's comes down from above, turning, and lands on beat 8.
            let fall = today ? 1 - Beat.ease(beat, 7.1, 8) : 0, land = today ? Beat.jump(beat - 8, 1) : 0
            let hop = done && !today ? Beat.jump(beat - 4.5 - Double(index) * 0.4, 1) : 0
            let cheer = done ? Beat.jump(beat - Party.finale - Double(index) * 0.12, 1.2) : 0
            content
                .rotationEffect(.degrees(-200 * fall + 360 * (done ? Beat.ease(beat, Party.finale + Double(index) * 0.12, Party.finale + 1.2 + Double(index) * 0.12) : 0)))
                .scaleEffect(1 + 1.9 * fall + 0.35 * land + 0.25 * hop + 0.25 * cheer)
                .offset(y: -46 * fall - 7 * hop - 8 * cheer)
                .opacity(today ? min(1, max(0, (beat - 7.1) * 5)) : 1)
        }
    }
}
