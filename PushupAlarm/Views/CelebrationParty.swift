import SwiftUI

/// The success screen's show. Wakey, the name, the words, the cards and the
/// confetti all move to the victory tune, and every one of those moves is a
/// pure function of one number: how many beats of the tune have gone by. So
/// nothing can drift from the music, and any moment can be drawn as a still.
struct Party: Equatable {
    /// `you_did_it` runs at 144 BPM (`Scripts/make_game_music.py`).
    static let beatLength = 60.0 / 144
    // Its landmarks, in beats: a four-beat run up, a crash where the cheering
    // starts, a clap on every odd beat, a drum roll from 14, the big last
    // chord on 16, and silence from 24.
    static let crash = 4.0, roll = 14.0, finale = 16.0, end = 24.0
    /// By now the last piece of confetti has landed.
    static let over = 31.0
    /// The coordinate space of everything between the notch and the home
    /// bar: how high Wakey may jump is measured in it.
    static let stage = "stage"

    /// When beat 0 is (nil: the curtain is still down).
    var start: Date?
    /// The bedtime wind-down: the same moves, small and soft.
    var calm = false
    /// Everything has landed: only Wakey still moves.
    var isOver = false
    /// One moment, held still (Reduce Motion, pictures).
    var still: Double?

    var isPaused: Bool { isOver || still != nil }

    func beat(_ now: Date) -> Double {
        if let still { return still }
        guard let start else { return -1 }
        return now.timeIntervalSince(start) / Self.beatLength
    }

    /// The tune's first note was heard at `music`. Normally that IS beat 0;
    /// if the phone was slow and the show has begun, the nearest beats are
    /// laid on top of each other rather than starting it all again.
    mutating func align(to music: Date) {
        guard let begun = start else { start = music; return }
        let gone = (music.timeIntervalSince(begun) / Self.beatLength).rounded()
        start = music.addingTimeInterval(-gone * Self.beatLength)
    }
}

extension EnvironmentValues {
    @Entry var party = Party(still: 1000)
}

/// The curves everything here is made of. `x` is in beats.
enum Beat {
    /// 0 before, then 1 with a bounce past it.
    static func pop(_ x: Double) -> Double {
        guard x > 0 else { return 0 }
        let t = x * Party.beatLength
        return 1 - exp(-8.5 * t) * cos(15 * t)
    }
    /// 1 on every beat, dying away before the next.
    static func thump(_ x: Double) -> Double { exp(-4.5 * (x - x.rounded(.down))) }
    /// One jump of `length` beats: 0, up to 1, 0.
    static func jump(_ x: Double, _ length: Double) -> Double {
        x > 0 && x < length ? 4 * (x / length) * (1 - x / length) : 0
    }
    /// 0 … 1 from `a` to `b`, eased at both ends.
    static func ease(_ x: Double, _ a: Double, _ b: Double) -> Double {
        let p = min(1, max(0, (x - a) / (b - a)))
        return p * p * (3 - 2 * p)
    }
    /// How much of the dancing is going on: in after the crash, out over the
    /// last chord.
    static func groove(_ x: Double) -> Double { ease(x, 4.5, 5.5) * (1 - ease(x, 18, Party.end)) }
}

// MARK: - Coming on

/// Pops in on its beat, then keeps time with a small bob until the tune ends.
struct Entrance: ViewModifier {
    let at: Double
    /// Where it comes from, in points.
    var from = CGSize.zero
    /// How crooked it stays.
    var tilt = 0.0
    /// Which way it rocks: −1 or 1, 0 for not at all.
    var rock = 0.0
    @Environment(\.party) private var party

    func body(content: Content) -> some View {
        TimelineView(.animation(paused: party.isPaused)) { timeline in
            let beat = party.isOver ? 1000 : party.beat(timeline.date), full = Beat.pop(beat - at)
            // Half the bounce: these are wide, and must not hit the edges.
            let p = full > 1 ? 1 + (full - 1) * 0.5 : full
            let size = party.calm ? 0.4 : 1, groove = Beat.groove(beat) * size
            let big = Beat.thump(beat) * groove * 0.022 + Beat.jump(beat - Party.finale, 1) * 0.04 * size
            content
                .rotationEffect(.degrees(tilt + (tilt == 0 ? 0 : tilt * 5 * (1 - p)) + rock * 1.5 * groove * cos(.pi * beat)))
                .scaleEffect(max(0.01, 0.35 + 0.65 * p) * (1 + big))
                .offset(x: from.width * (1 - p), y: from.height * (1 - p) - abs(rock) * 4 * groove * abs(sin(.pi * beat)))
                .opacity(min(1, max(0, (beat - at) * 5)))
        }
    }
}

extension View {
    func entrance(at beat: Double, from: CGSize = .zero, tilt: Double = 0, rock: Double = 0) -> some View {
        modifier(Entrance(at: beat, from: from, tilt: tilt, rock: rock))
    }
}

/// A number that runs up to its value, and jumps when it gets there.
struct CountUp: View {
    let value: Int
    let from: Double
    var beats = 3.0
    @Environment(\.party) private var party

    var body: some View {
        Text("\(value)")
            .hidden()       // the room it needs, from the start
            .overlay(alignment: .leading) {
                TimelineView(.animation(paused: party.isPaused)) { timeline in
                    let beat = party.isOver ? 1000 : party.beat(timeline.date)
                    let done = Beat.ease(beat, from, from + beats)
                    Text("\(Int((Double(value) * done).rounded()))")
                        .lineLimit(1)
                        .scaleEffect(1 + 0.3 * Beat.jump(beat - from - beats, 0.9), anchor: .leading)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(value)")
    }
}

/// The cheer: as big as fits, over two lines if it must be.
struct Cheer: View {
    let text: String
    @Environment(\.party) private var party

    var body: some View {
        let halves = Self.halves(of: text)
        ViewThatFits(in: .horizontal) {
            lines([text], 39)
            lines([text], 34)
            lines(halves, 34)
            lines(halves, 30)
            lines(halves, 26)
            lines(halves, 22)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
        .accessibilityAddTraits(.isStaticText)
    }

    /// Each line is a text of its own: a `TextRenderer` that may draw outside
    /// its box gets centred and wrapped text laid out for the wrong width.
    private func lines(_ lines: [String], _ size: CGFloat) -> some View {
        TimelineView(.animation(paused: party.isPaused)) { timeline in
            let beat = party.isOver ? 1000 : party.beat(timeline.date)
            VStack(spacing: 0) {
                ForEach(Array(lines.enumerated()), id: \.offset) { n, line in
                    Text(line)
                        .font(.system(size: size, weight: .black, design: .rounded))
                        .tracking(1.2)
                        .lineLimit(1)
                        .fixedSize()
                        .textRenderer(PopText(beat: beat, at: Party.crash + (n == 0 ? 0 : Double(lines[0].count) * PopText.step), size: size, calm: party.calm))
                }
            }
        }
    }

    /// Broken after a comma or a full stop if there is one, or else into the
    /// two most even halves.
    static func halves(of text: String) -> [String] {
        let all = Array(text)
        var best: (cut: Int, score: Int)?
        for i in 1..<max(1, all.count) {
            let before = all[i - 1], stop = ",.;。，、।".contains(before)
            // Never leave a mark or a picture on its own.
            guard before == " " || (stop && all[i] != " "), all[i].isLetter || "¡¿".contains(all[i]) else { continue }
            let pause = stop || (i > 1 && ",.;。，、।".contains(all[i - 2]))
            let score = abs(2 * i - all.count) - (pause ? 1000 : 0)
            if score < best?.score ?? .max { best = (i, score) }
        }
        guard let cut = best?.cut else { return [text] }
        return [String(all[..<cut]).trimmingCharacters(in: .whitespaces), String(all[cut...])]
    }
}

/// Each letter pops up out of the line, one after another, and they hop to
/// the beat from then on. Thick dark edges, so it stands off any
/// sky. (A `TextRenderer`, so every language keeps its own line breaks and
/// joined-up letters.)
struct PopText: TextRenderer {
    /// Beats from one letter to the next.
    static let step = 0.09
    let beat: Double
    let at: Double
    let size: CGFloat
    var calm = false

    var displayPadding: EdgeInsets { EdgeInsets(top: size, leading: size, bottom: size, trailing: size) }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        let letters = layout.flatMap { $0 }.flatMap { $0 }
        let strength = calm ? 0.35 : 1, groove = Beat.groove(beat) * strength
        func each(_ paint: (GraphicsContext, Text.Layout.RunSlice) -> Void) {
            for (i, letter) in letters.enumerated() {
                let n = Double(i), x = beat - at - n * Self.step, p = Beat.pop(x)
                guard x > 0 else { continue }
                let box = letter.typographicBounds.rect
                let hop = groove * 0.13 * pow(max(0, sin(.pi * (beat - n * 0.13))), 2) + strength * 0.3 * Beat.jump(beat - Party.finale - n * 0.05, 1)
                var c = context
                c.opacity = min(1, x * 6)
                c.translateBy(x: box.midX, y: box.midY - size * hop + size * 0.5 * (1 - p))
                c.rotate(by: .degrees((i % 2 == 0 ? -26 : 26) * (1 - p) * strength))
                c.scaleBy(x: max(0.01, p), y: max(0.01, p))
                c.translateBy(x: -box.midX, y: -box.midY)
                paint(c, letter)
            }
        }
        each { c, letter in
            var edge = c
            edge.addFilter(.colorMultiply(MascotArt.ink))
            for k in 0..<10 {
                let a = Double(k) * .pi / 5
                var e = edge
                e.translateBy(x: cos(a) * size * 0.062, y: sin(a) * size * 0.062 + size * 0.035)
                e.draw(letter)
            }
        }
        each { c, letter in c.draw(letter) }
    }
}

// MARK: - The name

/// The name, a letter for each note of the tune's run up. Every letter is a
/// picture of its own that is only moved about, so it costs next to nothing.
struct PartyWordmark: View {
    let size: CGFloat
    let season: Season
    @Environment(\.party) private var party

    var body: some View {
        let count = Wordmark.name.count
        Wordmark.lettering(size)
            .hidden()
            .overlay {
                TimelineView(.animation(paused: party.isPaused)) { timeline in
                    let beat = party.isOver ? 1000 : party.beat(timeline.date)
                    ZStack {
                        // All the rims, then all the edges, then all the
                        // faces: neighbours overlap as they do in one piece.
                        ForEach([Wordmark.Part.rim, .edge, .face], id: \.self) { part in
                            ForEach(0..<count, id: \.self) { i in
                                move(Wordmark(size: size, season: season, parts: [part], letter: i), i, beat)
                            }
                        }
                        Wordmark(size: size, season: season, parts: [.bits])
                            .scaleEffect(max(0.01, Beat.pop(beat - 3.5)) * (1 + 0.05 * Beat.groove(beat) * Beat.thump(beat)))
                            .opacity(beat > 3.5 ? 1 : 0)
                    }
                    .fixedSize()
                }
            }
            .accessibilityHidden(true)
    }

    private func move(_ letter: Wordmark, _ i: Int, _ beat: Double) -> some View {
        let n = Double(i), x = beat - n * 0.5, p = Beat.pop(x), strength = party.calm ? 0.35 : 1
        // A wave runs through the name with every beat; all jump on the
        // crash, shiver through the drum roll, and leap on the last chord.
        let hop = 0.17 * Beat.groove(beat) * pow(max(0, sin(.pi * (beat - n * 0.2))), 2)
            + 0.26 * Beat.jump(beat - Party.crash, 0.9)
            + 0.42 * Beat.jump(beat - Party.finale - n * 0.09, 1.3)
        let shiver = 3.5 * Beat.ease(beat, Party.roll, Party.finale) * (beat < Party.finale ? 1 : 0) * sin(beat * 34 + n * 2)
        let swell = 1 + 0.16 * Beat.jump(beat - Party.finale - n * 0.09, 1.3) * strength
        return letter
            .rotationEffect(.degrees(((i % 2 == 0 ? -30 : 30) * (1 - p) + shiver) * strength), anchor: Wordmark.pivot(of: i))
            .scaleEffect(max(0.01, p) * swell, anchor: Wordmark.pivot(of: i))
            .offset(y: size * (0.7 * (1 - p) * strength - hop * strength))
            .opacity(min(1, max(0, x * 6)))
    }
}

// MARK: - The logo comes alive

/// The app's logo, and Wakey climbing out of it: up a step on each beat of
/// the run up, out with a leap on the crash, dancing, and a somersault on
/// the last chord. (The tile is `Scripts/make_app_icon`'s, so that when she
/// is back in place it IS the logo.)
struct LiveLogo: View {
    let size: CGFloat
    let season: Season
    @Environment(\.party) private var party
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Color.clear
            .frame(width: size, height: size)
            .overlay {
                GeometryReader { place in
                    // The room above the logo, in logos (it may be shown
                    // enlarged, on an iPad), less Wakey's own ears and hat.
                    let at = place.frame(in: .named(Party.stage)), room = at.minY / max(1, at.height) + 8 / size - 0.26
                    TimelineView(.animation(paused: party.still != nil)) { timeline in
                        let beat = party.beat(timeline.date)
                        Canvas { context, area in
                            var c = context
                            c.translateBy(x: (area.width - size) / 2, y: (area.height - size) / 2)
                            Self.draw(in: c, w: size, beat: beat, season: season, calm: party.calm, dark: scheme == .dark, room: room)
                        }
                    }
                    .padding(-size * 0.85)
                }
            }
            .overlay(alignment: .bottomTrailing) { tick }
            .accessibilityHidden(true)
    }

    /// Stamped on with the first clap.
    private var tick: some View {
        Image(systemName: "checkmark")
            .font(.system(size: size * 0.17, weight: .black))
            .foregroundStyle(.white)
            .frame(width: size * 0.34, height: size * 0.34)
            .background(Circle().fill(Color(red: 0.16, green: 0.76, blue: 0.42)))
            .overlay(Circle().strokeBorder(.white, lineWidth: max(3, size * 0.03)))
            .shadow(color: .black.opacity(0.2), radius: 5, y: 2)
            .entrance(at: 5, tilt: -8, rock: 1)
            .offset(x: size * 0.13, y: size * 0.1)
    }

    static func draw(in context: GraphicsContext, w: CGFloat, beat: Double, season: Season, calm: Bool, dark: Bool, room: Double) {
        let strength = calm ? 0.4 : 1
        // The tile drops in on the first beat and gives a kick on the others.
        var c = context
        let p = Beat.pop(beat + 0.35), kick = 0.03 * Beat.thump(beat) * (beat > 0.9 ? 1 : 0) * (1 - Beat.ease(beat, 18, Party.end)) * strength
        let grown = max(0.01, 0.4 + 0.6 * p) * (1 + kick + 0.08 * Beat.jump(beat - Party.finale, 1) * strength)
        c.translateBy(x: w / 2, y: w / 2 - w * 0.5 * (1 - p) * strength)
        c.scaleBy(x: grown, y: grown)
        c.rotate(by: .degrees((-14 * (1 - p) + 3 * Beat.groove(beat) * cos(.pi * beat)) * strength))
        c.translateBy(x: -w / 2, y: -w / 2)
        c.opacity = min(1, max(0, (beat + 0.35) * 5))

        let box = CGRect(x: 0, y: 0, width: w, height: w), rim = max(3, w * 0.03)
        let tile = Path(roundedRect: box, cornerRadius: w * 0.24, style: .continuous)
        var soft = c
        soft.addFilter(.shadow(color: .black.opacity(0.28), radius: w * 0.14, y: w * 0.07))
        soft.fill(tile, with: .color(.white))
        var inside = c
        inside.clip(to: tile)
        drawTile(inside, w, dark: dark, turn: beat * 0.05)

        // Wakey stands in the tile until the crash, in front of it after.
        let look = MascotLook.of(season), pose = MascotPose.victory(beat, calm: calm)
        let out = Beat.pop(beat - Party.crash)
        let rise = beat < 0 ? 0 : [0.0, 0.34, 0.60, 0.82][min(3, Int(beat))] + [0.34, 0.26, 0.22, 0.18][min(3, Int(beat))] * min(1.12, Beat.pop((beat - beat.rounded(.down)) * 1.25))
        let leap = min(0.36, max(0.1, room)) * Beat.jump(beat - Party.crash, 1) + min(0.44, max(0.1, room)) * Beat.jump(beat - Party.finale, 2)
        let bounce = 0.11 * Beat.groove(beat) * abs(sin(.pi * beat))
        let sway = 0.1 * Beat.groove(beat) * cos(.pi * beat)
        let y = 0.505 - 0.02 * out + (beat < Party.crash ? 1.02 * (1 - rise) : 0) - (leap + bounce) * strength
        let height = w * 0.93 * (1 + 0.14 * min(1.1, out) * strength)
        func wakey(_ g: GraphicsContext) {
            var g = g
            g.translateBy(x: w * (0.5 + sway * strength), y: w * y)
            if !calm { g.rotate(by: .degrees(360 * Beat.ease(beat, Party.finale + 0.15, Party.finale + 1.75))) }
            MascotArt.draw(in: &g, centre: .zero, height: height, pose: pose, time: max(0, beat) * Party.beatLength, look: look)
        }
        if beat < Party.crash {
            wakey(inside)
            c.stroke(Path(roundedRect: box.insetBy(dx: rim / 2, dy: rim / 2), cornerRadius: w * 0.24 - rim / 2, style: .continuous), with: .color(.white.opacity(0.95)), lineWidth: rim)
        } else {
            c.stroke(Path(roundedRect: box.insetBy(dx: rim / 2, dy: rim / 2), cornerRadius: w * 0.24 - rim / 2, style: .continuous), with: .color(.white.opacity(0.95)), lineWidth: rim)
            // What she stands on.
            let high = min(1, (leap + bounce) * 3), wide = w * (0.46 - 0.2 * high)
            c.fill(Path(ellipseIn: CGRect(x: w * (0.5 + sway) - wide / 2, y: w * 0.915, width: wide, height: w * 0.07)), with: .color(.black.opacity(0.2 - 0.1 * high)))
            wakey(c)
        }
    }

    /// The icon's background, light or dark.
    private static func drawTile(_ c: GraphicsContext, _ w: CGFloat, dark: Bool, turn: Double) {
        let all = Path(CGRect(x: 0, y: 0, width: w, height: w)), middle = CGPoint(x: w / 2, y: w / 2)
        let colors = dark ? [Color(hex: 0x3A2466), Color(hex: 0x140C28)] : [Color(hex: 0xFF5E9C), Color(hex: 0x8F6BFF)]
        c.fill(all, with: .linearGradient(Gradient(colors: colors), startPoint: .zero, endPoint: CGPoint(x: w, y: w)))
        var rays = Path()
        for i in 0..<12 {
            let a = Double(i) * .pi / 6 + 0.13 + turn
            rays.move(to: middle)
            rays.addLine(to: CGPoint(x: middle.x + cos(a - 0.11) * w, y: middle.y + sin(a - 0.11) * w))
            rays.addLine(to: CGPoint(x: middle.x + cos(a + 0.11) * w, y: middle.y + sin(a + 0.11) * w))
            rays.closeSubpath()
        }
        c.fill(rays, with: .color(dark ? Color(hex: 0xB79BFF).opacity(0.10) : .white.opacity(0.13)))
        let glow = dark ? [Color(hex: 0xB46BFF).opacity(0.50), Color(hex: 0xFF4D8D).opacity(0.16), .clear] : [.white.opacity(0.42), .clear]
        c.fill(all, with: .radialGradient(Gradient(colors: glow), center: middle, startRadius: 0, endRadius: w * 0.55))
    }
}

extension MascotPose {
    /// Wakey's dance to the victory tune, `beat` beats in. Leaps and steps
    /// to the side are `LiveLogo`'s; this is what her body does meanwhile.
    static func victory(_ beat: Double, calm: Bool) -> MascotPose {
        let t = max(0, beat) * Party.beatLength
        let parts: [(from: Double, pose: (Double) -> MascotPose)] = [
            // Climbing up: a look left, a look right, and down for the jump.
            (-10, { b in
                var p = MascotPose()
                p.mouth = 0.5; p.wings = 10
                p.gaze = -0.9 * Beat.ease(b, 0.9, 1.2) + 1.8 * Beat.ease(b, 1.9, 2.2) - 0.9 * Beat.ease(b, 2.9, 3.2)
                p.stretch = -0.15 * Beat.ease(b, 3.3, 3.95)
                p.bells = 6 * sin(b * 9)
                return p
            }),
            // Out!
            (4, { b in
                var p = MascotPose()
                p.armLeft = 165; p.armRight = 165; p.joy = 1; p.mouth = 1; p.sparkle = 1
                p.airborne = 1 - Beat.ease(b, 4.6, 5); p.stretch = 0.12
                p.wings = 16 + 34 * sin(b * 15); p.bells = 10 * sin(b * 20)
                return p
            }),
            // Side to side, the arm on the outside up.
            (5, { b in
                var p = MascotPose()
                let side = cos(.pi * b), up = abs(sin(.pi * b))
                p.tilt = 13 * side; p.armLeft = 100 + 58 * side; p.armRight = 100 - 58 * side
                p.stretch = 0.07 * up - 0.06 * (1 - up); p.legs = 0.3 * up
                p.gaze = 0.6 * side; p.mouth = 0.8; p.bells = 8 * sin(2 * .pi * b); p.wings = 14 + 22 * side
                return p
            }),
            // Hands together over her head on every clap (the odd beats).
            (8, { b in
                var p = MascotPose()
                let clap = pow((1 - cos(.pi * b)) / 2, 1.6), up = abs(sin(.pi * b))
                p.armLeft = 70 + 104 * clap; p.armRight = 70 + 104 * clap
                p.tilt = 7 * sin(.pi * b / 2); p.stretch = 0.08 * up - 0.05 * (1 - up); p.legs = 0.45 * (1 - clap)
                p.joy = 1; p.mouth = 0.7 + 0.3 * clap; p.bells = 9 * sin(2 * .pi * b); p.wings = 30 * clap
                return p
            }),
            // Jumping jacks: how she got you up.
            (12, { b in
                var p = MascotPose()
                let open = (1 - cos(2 * .pi * b)) / 2
                p.armLeft = 24 + 138 * open; p.armRight = 24 + 138 * open; p.legs = open
                p.stretch = 0.08 * open - 0.05; p.mouth = 0.6 + 0.4 * open; p.wings = -8 + 36 * open; p.bells = 6 * sin(4 * .pi * b)
                return p
            }),
            // The drum roll: crouching lower, shaking harder.
            (14, { b in
                var p = MascotPose()
                let wound = Beat.ease(b, 14, 15.9)
                p.stretch = -0.17 * wound; p.shake = 3.2 * wound * sin(b * 40); p.bells = 12 * wound * sin(b * 44)
                p.armLeft = 34; p.armRight = 34; p.joy = 1; p.mouth = 0.3 + 0.5 * wound; p.wings = -16 * wound
                return p
            }),
            // The somersault.
            (16, { b in
                var p = MascotPose()
                let landed = Beat.jump(b - 17.95, 0.7)
                p.armLeft = 165; p.armRight = 165; p.joy = 1; p.mouth = 1; p.sparkle = 1; p.legs = 0.5
                p.airborne = 1 - Beat.ease(b, 17.6, 18); p.stretch = 0.1 - 0.24 * landed
                p.wings = 16 + 34 * sin(b * 15); p.bells = 9 * sin(b * 20)
                return p
            }),
            // Taking the applause, slower and slower…
            (18.6, { b in
                var p = MascotPose()
                let up = abs(sin(.pi * b)) * (1 - Beat.ease(b, 20, 24))
                p.armLeft = 158 + 9 * sin(b * 5); p.armRight = 158 + 9 * sin(b * 5 + 1); p.joy = 1; p.mouth = 1; p.sparkle = 1
                p.stretch = 0.07 * up - 0.02; p.bells = 5 * sin(2 * .pi * b); p.wings = 16 + 20 * sin(b * 7)
                return p
            }),
            // …and from then on, happy to be here: a wave now and again.
            (24, { b in
                let rest = (b - 24) * Party.beatLength, turn = rest.truncatingRemainder(dividingBy: 7)
                let waving = Beat.ease(turn, 1, 1.5) * (1 - Beat.ease(turn, 3.6, 4.2))
                var p = MascotPose.of(.idle, at: rest, still: false).mixed(with: .of(.wave, at: rest, still: false), waving)
                p.mouth = max(p.mouth, 0.55); p.tilt += 2.5 * sin(rest * 2.2)
                return p
            }),
        ]
        let k = parts.lastIndex { beat >= $0.from } ?? 0
        var p = parts[k].pose(beat)
        // Every step flows into the next over a third of a beat (the leaps
        // start at once: they ARE the crash and the chord).
        let blend = k == 0 || k == 1 || k == 6 ? 1 : Beat.ease(beat, parts[k].from, parts[k].from + (k == 8 ? 2 : 0.35))
        if blend < 1 { p = parts[k - 1].pose(beat).mixed(with: p, blend) }
        // Eyes are open or squeezed, never half of each.
        p.joy = p.joy.rounded()
        if k < 8 { p.eyes = p.joy > 0.5 ? 1 : (t.truncatingRemainder(dividingBy: 1.9) < 0.12 ? 0.1 : 1) }
        guard calm, k < 8 else { return p }
        // Bedtime: a sleepy sway instead.
        var sleepy = MascotPose()
        sleepy.joy = 1; sleepy.mouth = 0.35; sleepy.tilt = 5 * sin(.pi * beat / 2); sleepy.armLeft = 30; sleepy.armRight = 30; sleepy.wings = 8
        sleepy = sleepy.mixed(with: p, 0.25)
        sleepy.joy = 1
        return sleepy
    }
}

// MARK: - Confetti

/// Bursts out from behind the logo on the crash; on the last chord two
/// cannons fire from the bottom corners and it rains from the top. With the
/// look's own little things in it: hearts, snowflakes, bats. No per-piece
/// state: where a piece is follows from the time alone.
struct ConfettiView: View {
    var season: Season = .classic
    /// Where the logo is, as a share of the height.
    var from: CGFloat = 0.27
    @Environment(\.party) private var party
    private static let colors: [Color] = [.yellow, .pink, .mint, .orange, .cyan, .white]

    var body: some View {
        TimelineView(.animation(paused: party.isPaused)) { timeline in
            let beat = party.isOver ? 1000 : party.beat(timeline.date)
            Canvas { context, size in Self.draw(in: context, size: size, beat: beat, season: season, from: from) }
        }
    }

    static func draw(in c: GraphicsContext, size: CGSize, beat: Double, season: Season, from: CGFloat) {
        guard beat > Party.crash, beat < Party.over else { return }
        let o = CGPoint(x: size.width / 2, y: size.height * from), reach = max(size.width, size.height * 0.62)
        func chance(_ i: Int, _ k: Int) -> Double { Double((i * [7919, 104729, 1299709, 15485863][k]) % 1000) / 1000 }

        // A flash and a ring of light with each of the two big hits.
        for hit in [Party.crash, Party.finale] where beat >= hit && beat < hit + 3 {
            let t = (beat - hit) * Party.beatLength, r = reach * 0.95 * (1 - exp(-3.2 * t))
            c.fill(Path(CGRect(origin: .zero, size: size)), with: .radialGradient(Gradient(colors: [.white.opacity(0.75 * exp(-6 * t)), .white.opacity(0.12 * exp(-6 * t))]), center: o, startRadius: 0, endRadius: reach))
            c.stroke(Path(ellipseIn: CGRect(x: o.x - r, y: o.y - r, width: 2 * r, height: 2 * r)), with: .color(.white.opacity(0.6 * exp(-3.4 * t))), lineWidth: 5 + 26 * exp(-3 * t))
        }

        func piece(_ i: Int, at p: CGPoint, spin: Double, fade: Double) {
            guard p.y < size.height + 30, p.y > -60, fade > 0 else { return }
            var g = c
            g.opacity = min(1, fade)
            g.translateBy(x: p.x, y: p.y)
            g.rotate(by: .radians(spin))
            if i % 3 == 0 {
                let k = 0.8 + 0.5 * chance(i, 2)
                g.scaleBy(x: k, y: k)
                ThemeBit.draw(g, season, i / 3, flap: beat * Party.beatLength, sleepy: false)
            } else {
                // Paper turning over as it falls.
                g.scaleBy(x: 1, y: 0.35 + 0.65 * abs(cos(spin * 1.7)))
                g.fill(Path(roundedRect: CGRect(x: -4.5, y: -7, width: 9, height: 14), cornerRadius: 2), with: .color(colors[i % colors.count]))
            }
        }
        /// Thrown: fast at first, held back by the air, then falling.
        func thrown(_ o: CGPoint, _ angle: Double, _ speed: Double, _ t: Double) -> CGPoint {
            let drag = (1 - exp(-2.6 * t)) / 2.6
            return CGPoint(x: o.x + cos(angle) * speed * drag, y: o.y + sin(angle) * speed * drag + 95 * t * t)
        }
        let first = (beat - Party.crash) * Party.beatLength
        if first < 4.6 {
            for i in 0..<64 {
                let a = Double(i) / 64 * 2 * .pi + chance(i, 0) * 0.3, speed = reach * (0.7 + 1.5 * chance(i, 1))
                piece(i, at: thrown(o, a, speed, first), spin: first * (3 + 5 * chance(i, 2)) + Double(i), fade: 4.6 - first)
            }
        }
        let last = (beat - Party.finale) * Party.beatLength
        if last > 0 {
            for i in 0..<56 {
                let left = i % 2 == 0, a = (left ? -1.12 : .pi + 1.12) + (chance(i, 0) - 0.5) * 0.62
                piece(i, at: thrown(CGPoint(x: left ? -10 : size.width + 10, y: size.height * 0.97), a, size.height * (1.3 + 1.6 * chance(i, 1)), last),
                      spin: last * (3 + 5 * chance(i, 2)) + Double(i), fade: 5 - last)
            }
            for i in 0..<46 {
                let t = last - 0.2 - 1.1 * chance(i, 0)
                guard t > 0 else { continue }
                piece(i + 1, at: CGPoint(x: size.width * (0.03 + 0.94 * chance(i, 1)) + sin(t * (2 + 3 * chance(i, 2)) + Double(i)) * 18,
                                         y: -20 + t * (170 + 200 * chance(i, 2)) + t * t * 30), spin: t * (3 + 5 * chance(i, 0)), fade: (6 - last) * 1.5)
            }
        }
    }
}
