import SwiftUI

/// Wakey — Wakeout's mascot: a little bell spirit. One plump cream shape,
/// two alarm bells for ears, button eyes, a small smile and a clock on her
/// belly. Kept simple on purpose: flat colours, one even outline, nothing
/// on her face that doesn't have to be there.
///
/// Wakey dresses for the app's current look (`Season`): a Santa hat at
/// Christmas, bat wings at Halloween and so on — see `MascotOutfits.swift`.
///
/// Drawn entirely in vectors and animated per display frame from one clock,
/// so it is crisp at any size and its motion is continuous: every pose is a
/// smooth function of time (sines and eased blends, no keyframes to step
/// between), and a change of mood is blended over a third of a second
/// rather than cut.
struct Mascot: View {
    enum Mood: Equatable {
        /// Breathing, blinking, glancing about.
        case idle
        /// A big hello with the right hand.
        case wave
        /// Bells going off, bouncing on the spot.
        case ring
        /// Jumping jacks — it does its own wake-up workout.
        case jacks
        /// Looking left and right (waiting for something).
        case look
        /// Arms up, eyes squeezed happy, sparkles.
        case cheer
        /// In the air, facing right, wings beating (the flying game).
        case fly
        /// Just flew into something.
        case bonk
        /// Side to side on the beat, arms in the air (dance mode).
        case dance
    }

    var mood: Mood = .idle
    var size: CGFloat = 180
    /// Which outfit to wear. Follows the app's look unless told otherwise.
    var season: Season = .current

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date()
    /// The mood being blended away from, and when the change happened.
    @State private var previous: Mood = .idle
    @State private var changedAt: TimeInterval = -10
    @State private var shown: Mood?

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { timeline in
            let t = reduceMotion ? 0.6 : timeline.date.timeIntervalSince(start)
            Canvas(rendersAsynchronously: false) { context, canvas in
                let current = shown ?? mood
                var pose = MascotPose.of(current, at: t, still: reduceMotion)
                let blend = reduceMotion ? 1 : min(1, (t - changedAt) / 0.35)
                if blend < 1 {
                    let eased = blend * blend * (3 - 2 * blend)
                    pose = MascotPose.of(previous, at: t, still: false).mixed(with: pose, eased)
                }
                MascotArt.draw(in: &context, size: canvas, pose: pose, time: t, look: .of(season))
            }
        }
        .frame(width: size, height: size * 1.1)
        .onAppear { shown = mood }
        .onChange(of: mood) { old, new in
            previous = shown ?? old
            changedAt = Date().timeIntervalSince(start)
            shown = new
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Pose

/// Everything that moves, as plain numbers — so two poses can be blended.
struct MascotPose {
    /// How far the body is off the ground (art units, up).
    var lift = 0.0
    /// Squash (< 0) and stretch (> 0), anchored at the feet.
    var stretch = 0.0
    /// Body lean, degrees.
    var tilt = 0.0
    var shake = 0.0
    /// Arm angles, degrees out from hanging straight down (180 = straight up).
    var armLeft = 18.0
    var armRight = 18.0
    /// 0 = feet together, 1 = wide.
    var legs = 0.0
    /// Bell wiggle, degrees.
    var bells = 0.0
    /// 1 = eyes open, 0 = shut.
    var eyes = 1.0
    /// 1 = eyes squeezed into happy arcs.
    var joy = 0.0
    /// −1 … 1, where the eyes are looking.
    var gaze = 0.0
    /// 0 = closed smile, 1 = wide open.
    var mouth = 0.0
    var sparkle = 0.0
    /// Wing beat: degrees up (> 0) or down (< 0) from folded-out level.
    var wings = 0.0
    /// Turned toward the viewer's right: 0 = facing us, 1 = three-quarter.
    var turn = 0.0
    /// 1 = eyes scrunched shut and seeing stars.
    var dizzy = 0.0
    /// 1 = feet off the ground, trailing behind.
    var airborne = 0.0

    func mixed(with other: MascotPose, _ p: Double) -> MascotPose {
        func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * p }
        return MascotPose(
            lift: mix(lift, other.lift), stretch: mix(stretch, other.stretch),
            tilt: mix(tilt, other.tilt), shake: mix(shake, other.shake),
            armLeft: mix(armLeft, other.armLeft), armRight: mix(armRight, other.armRight),
            legs: mix(legs, other.legs), bells: mix(bells, other.bells),
            eyes: mix(eyes, other.eyes), joy: mix(joy, other.joy), gaze: mix(gaze, other.gaze),
            mouth: mix(mouth, other.mouth), sparkle: mix(sparkle, other.sparkle),
            wings: mix(wings, other.wings), turn: mix(turn, other.turn),
            dizzy: mix(dizzy, other.dizzy), airborne: mix(airborne, other.airborne))
    }

    /// A blink: open almost all the time, shut for a few frames every
    /// `every` seconds — and a quick double blink now and then.
    private static func blink(_ t: Double, every: Double = 3.4) -> Double {
        func dip(_ phase: Double) -> Double {
            let width = 0.16
            guard phase >= 0, phase < width else { return 1 }
            return 1 - sin(.pi * phase / width)
        }
        let phase = t.truncatingRemainder(dividingBy: every)
        let cycle = Int(t / every)
        let double = cycle % 3 == 2 ? dip(phase - 0.3) : 1
        return max(0.06, min(dip(phase), double))
    }

    /// A bounce: 0 on the ground, 1 at the top, `rate` hops a second. The
    /// landing is softened so the squash below has a moment to read.
    private static func hop(_ t: Double, rate: Double) -> Double {
        let s = abs(sin(.pi * rate * t))
        return pow(s, 0.85)
    }

    static func of(_ mood: Mascot.Mood, at t: Double, still: Bool) -> MascotPose {
        var p = MascotPose()
        // Breathing: shared by every mood, so nothing is ever frozen.
        let breath = sin(t * 2 * .pi / 2.6)
        p.stretch = 0.018 * breath
        p.lift = 1.2 + 1.2 * breath
        p.eyes = blink(t)
        p.wings = 6 + 5 * breath
        guard !still else {
            p.eyes = 1
            if mood == .wave || mood == .cheer { p.armRight = 150; p.mouth = 0.8 }
            if mood == .cheer || mood == .dance { p.armLeft = 150; p.joy = 1; p.sparkle = 1 }
            if mood == .fly { p.turn = 0.8; p.airborne = 1; p.wings = 24; p.mouth = 0.4 }
            if mood == .bonk { p.dizzy = 1 }
            return p
        }

        switch mood {
        case .idle:
            p.armLeft = 18 + 3 * breath
            p.armRight = 18 + 3 * sin(t * 2 * .pi / 2.6 + 0.6)
            p.gaze = 0.55 * sin(t * 0.7) * sin(t * 0.23)
            p.tilt = 1.2 * sin(t * 0.9)

        case .wave:
            // The hand swings from the wrist end of a raised arm; the body
            // leans into it a little, a beat behind.
            p.armRight = 148 + 20 * sin(t * 7.2)
            p.armLeft = 24 + 4 * breath
            p.tilt = -2.5 + 2.0 * sin(t * 3.6 - 0.5)
            p.mouth = 0.75 + 0.1 * sin(t * 3.6)
            p.lift = 2.5 + 2.5 * sin(t * 3.6)
            p.stretch = 0.02 * sin(t * 3.6 + 1.2)
            p.gaze = 0.15
            p.wings = 14 + 12 * sin(t * 7.2)

        case .ring:
            let h = hop(t, rate: 2.6)
            p.lift = 9 * h
            p.stretch = 0.07 * h - 0.045 * (1 - h)
            p.shake = 1.6 * sin(t * 46)
            p.bells = 11 * sin(t * 46)
            p.armLeft = 128 + 14 * sin(t * 13)
            p.armRight = 128 + 14 * sin(t * 13 + 1.4)
            p.legs = 0.25
            p.mouth = 1
            p.eyes = max(p.eyes, 0.9)
            p.wings = 18 + 26 * sin(t * 26)

        case .jacks:
            // One jack every 0.9 s: arms and feet open and close on a raised
            // cosine (so they ease in and out of both ends), with a hop on
            // each half.
            let open = (1 - cos(2 * .pi * t / 0.9)) / 2
            let h = hop(t, rate: 2 / 0.9)
            p.armLeft = 22 + 138 * open
            p.armRight = 22 + 138 * open
            p.legs = open
            p.lift = 9 * h
            p.stretch = 0.06 * h - 0.04 * (1 - h)
            p.mouth = 0.55 + 0.35 * open
            p.bells = 4 * sin(2 * .pi * t / 0.45)
            p.wings = -8 + 34 * open

        case .look:
            // Eased side to side, with a pause at each end.
            let sweep = sin(t * 1.5)
            p.gaze = max(-1, min(1, 1.5 * sweep))
            p.turn = 0.35 * p.gaze
            p.tilt = 2.2 * sweep
            p.armLeft = 18 + 3 * breath
            p.armRight = 18 - 3 * breath
            p.lift = 2 + 2 * sin(t * 3.0)

        case .cheer:
            let h = hop(t, rate: 2.2)
            p.lift = 15 * h
            p.stretch = 0.08 * h - 0.05 * (1 - h)
            p.armLeft = 160 + 9 * sin(t * 11)
            p.armRight = 160 + 9 * sin(t * 11 + 1.0)
            p.legs = 0.35 * h
            p.joy = 1
            p.mouth = 1
            p.bells = 7 * sin(t * 30)
            p.sparkle = 1
            p.wings = 16 + 24 * sin(t * 18)

        case .fly:
            // Three beats a second, the body bobbing against them.
            let beat = sin(t * 2 * .pi * 3)
            p.wings = 16 + 40 * beat
            p.lift = 8 - 2.5 * beat
            p.stretch = 0.02 * beat
            p.turn = 0.8
            p.gaze = 0.5
            p.airborne = 1
            p.armLeft = 46 + 5 * beat
            p.armRight = 74 + 5 * beat
            p.mouth = 0.35
            p.bells = 3 * sin(t * 11)

        case .bonk:
            p.dizzy = 1
            p.turn = 0.4
            p.airborne = 1
            p.shake = 2.2 * sin(t * 40)
            p.tilt = 9 * sin(t * 9)
            p.bells = 14 * sin(t * 40)
            p.armLeft = 95 + 10 * sin(t * 15)
            p.armRight = 95 + 10 * sin(t * 15 + 2)
            p.wings = -14 + 8 * sin(t * 20)
            p.lift = 6
            p.mouth = 0.5
            p.sparkle = 0

        case .dance:
            // Two beats a second (120 BPM): sway left, sway right, a dip on
            // each beat, one arm up at a time.
            let sway = sin(t * 2 * .pi)
            let dip = abs(sin(t * 2 * .pi))
            p.tilt = 11 * sway
            p.lift = 8 * dip
            p.stretch = 0.05 * dip - 0.04 * (1 - dip)
            p.armLeft = 100 + 55 * sway
            p.armRight = 100 - 55 * sway
            p.legs = 0.3 + 0.2 * dip
            p.gaze = 0.7 * sway
            p.turn = 0.3 * sway
            p.mouth = 0.7
            p.joy = t.truncatingRemainder(dividingBy: 4) > 2.6 ? 1 : 0
            p.bells = 8 * sin(t * 4 * .pi)
            p.wings = 12 + 20 * sway
        }
        return p
    }
}

// MARK: - Drawing

/// The art, in a 200 × 220 box with the ground at y = 200. Everything is
/// drawn back to front: shadow, wings, legs, bells, body, arms, face,
/// outfit.
enum MascotArt {
    /// Eyes, mouth.
    static let ink = Color(hex: 0x3A2540)
    static let coat = Color(hex: 0xFFF8EE)
    static let coatShade = Color(hex: 0xFBE6DC)
    /// The one outline everything of hers is drawn with.
    static let line = Color(hex: 0x6E4A66)
    static let blush = Color(hex: 0xFFB3C4)
    static let gold = Color(hex: 0xFFD45C)

    /// The character's centre, in the 200 × 220 box — where the flying game
    /// pins it, and what it rotates about in the air.
    static let boxCentre = CGPoint(x: 100, y: 118)

    static func draw(in context: inout GraphicsContext, size: CGSize, pose p: MascotPose, time t: Double,
                     look: MascotLook = .of(.classic)) {
        let unit = min(size.width / 200, size.height / 220)
        var g = context
        g.translateBy(x: (size.width - 200 * unit) / 2, y: (size.height - 220 * unit) / 2)
        g.scaleBy(x: unit, y: unit)
        draw(inBox: &g, pose: p, time: t, look: look, shadow: true)
    }

    /// Draw centred on `centre` (the middle of the body), `height` tall —
    /// for a scene that draws many things on one canvas.
    static func draw(in context: inout GraphicsContext, centre: CGPoint, height: CGFloat,
                     pose p: MascotPose, time t: Double, look: MascotLook) {
        let unit = height / 176
        var g = context
        g.translateBy(x: centre.x, y: centre.y)
        g.scaleBy(x: unit, y: unit)
        g.rotate(by: .degrees(p.tilt))
        g.translateBy(x: -boxCentre.x, y: -boxCentre.y)
        var level = p
        level.tilt = 0
        level.lift = 0
        draw(inBox: &g, pose: level, time: t, look: look, shadow: false)
    }

    private static func draw(inBox g: inout GraphicsContext, pose p: MascotPose, time t: Double,
                             look: MascotLook, shadow: Bool) {
        if shadow {
            // Ground shadow: shrinks and fades as the body leaves the floor.
            let air = min(1, p.lift / 18)
            let w = 96 - 30 * air + 14 * p.legs
            g.fill(Path(ellipseIn: CGRect(x: 100 - w / 2, y: 196, width: w, height: 12 - 4 * air)),
                   with: .radialGradient(Gradient(colors: [.black.opacity(0.22 - 0.08 * air), .black.opacity(0)]),
                                         center: CGPoint(x: 100, y: 202 - 2 * air), startRadius: 0, endRadius: w / 2))
        }

        // Body frame: origin at the feet, squash and stretch from there.
        var b = g
        b.translateBy(x: 100 + p.shake, y: 200 - p.lift)
        b.rotate(by: .degrees(p.tilt))
        b.scaleBy(x: 0.95 * (1 - p.stretch * 0.8), y: 0.95 * (1 + p.stretch))

        drawWings(b, p, look)
        MascotOutfit.drawBehind(b, p, t, look)
        drawFeet(b, p, look)
        drawBells(b, p, look)
        drawBody(b, p, look)
        drawBelly(b, p, look)
        MascotOutfit.drawOnBody(b, p, t, look)
        drawArms(b, p, look)
        drawFace(b, p, look)
        MascotOutfit.drawOnHead(b, p, t, look)

        if p.sparkle > 0.01 { drawSparkles(g, p, t) }
        if p.dizzy > 0.5 { drawDizzyStars(b, t) }
    }

    // MARK: Wings

    private static let pen = StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round)

    /// Two little wings, one simple shape each: they are for show.
    private static func drawWings(_ b: GraphicsContext, _ p: MascotPose, _ look: MascotLook) {
        for side in [-1.0, 1.0] {
            var w = b
            // Turned three-quarters, the far wing tucks in behind the body
            // and the near one comes round toward us.
            let near = 1 - side * p.turn * 0.35
            w.translateBy(x: side * 50 - p.turn * 9, y: -72)
            w.scaleBy(x: side * near, y: 1)
            w.rotate(by: .degrees(-14 - p.wings))
            let wing = wingShape(look.wings)
            w.fill(wing, with: .color(look.wingTint))
            w.stroke(wing, with: .color(line), style: pen)
            if look.wings == .leaf {
                var vein = Path()
                vein.move(to: CGPoint(x: 6, y: -2)); vein.addLine(to: CGPoint(x: 26, y: -9))
                w.stroke(vein, with: .color(line.opacity(0.45)), style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
            }
        }
    }

    private static func wingShape(_ kind: MascotLook.Wings) -> Path {
        var f = Path()
        f.move(to: CGPoint(x: -6, y: -12))
        switch kind {
        case .feather:
            // Three soft lobes, like a cloud.
            f.addCurve(to: CGPoint(x: 35, y: -16), control1: CGPoint(x: 6, y: -27), control2: CGPoint(x: 34, y: -33))
            f.addCurve(to: CGPoint(x: 29, y: 0), control1: CGPoint(x: 40, y: -8), control2: CGPoint(x: 36, y: -1))
            f.addCurve(to: CGPoint(x: 18, y: 11), control1: CGPoint(x: 31, y: 7), control2: CGPoint(x: 25, y: 12))
            f.addCurve(to: CGPoint(x: -6, y: 12), control1: CGPoint(x: 13, y: 18), control2: CGPoint(x: 2, y: 17))
        case .bat:
            f.addQuadCurve(to: CGPoint(x: 38, y: -24), control: CGPoint(x: 14, y: -28))
            f.addQuadCurve(to: CGPoint(x: 31, y: 0), control: CGPoint(x: 28, y: -11))
            f.addQuadCurve(to: CGPoint(x: 15, y: 9), control: CGPoint(x: 20, y: -3))
            f.addQuadCurve(to: CGPoint(x: -6, y: 12), control: CGPoint(x: 5, y: 2))
        case .leaf:
            f.addQuadCurve(to: CGPoint(x: 38, y: -15), control: CGPoint(x: 16, y: -32))
            f.addQuadCurve(to: CGPoint(x: -6, y: 12), control: CGPoint(x: 27, y: 14))
        case .crystal:
            f.addLine(to: CGPoint(x: 21, y: -25))
            f.addLine(to: CGPoint(x: 38, y: -14))
            f.addLine(to: CGPoint(x: 28, y: 5))
            f.addLine(to: CGPoint(x: -6, y: 12))
        }
        f.closeSubpath()
        return f
    }

    // MARK: Feet

    private static func drawFeet(_ b: GraphicsContext, _ p: MascotPose, _ look: MascotLook) {
        for side in [-1.0, 1.0] {
            var f = b
            // On the ground the feet stand apart; in the air they trail
            // back and down.
            f.translateBy(x: side * (22 + 15 * p.legs) - p.turn * 6 - 6 * p.airborne, y: -8 + 4 * p.airborne)
            f.rotate(by: .degrees(side * 5 * p.legs + 26 * p.airborne))
            let foot = Path(ellipseIn: CGRect(x: -13, y: -9, width: 26, height: 18))
            f.fill(foot, with: .color(look.boot))
            f.stroke(foot, with: .color(line), style: pen)
        }
    }

    // MARK: Bell ears

    private static func drawBells(_ b: GraphicsContext, _ p: MascotPose, _ look: MascotLook) {
        for side in [-1.0, 1.0] {
            var bell = b
            bell.translateBy(x: side * 43 - p.turn * 5, y: -132)
            bell.rotate(by: .degrees(side * 38 + p.bells * side))
            let r = 20.0
            let knob = Path(ellipseIn: CGRect(x: -4.5, y: -r - 6.5, width: 9, height: 9))
            bell.fill(knob, with: .color(look.bell))
            bell.stroke(knob, with: .color(line), style: pen)
            var dome = Path()
            dome.move(to: CGPoint(x: -r, y: 6))
            dome.addLine(to: CGPoint(x: -r, y: 0))
            dome.addArc(center: .zero, radius: r, startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false)
            dome.addLine(to: CGPoint(x: r, y: 6))
            dome.closeSubpath()
            bell.fill(dome, with: .color(look.bell))
            bell.stroke(dome, with: .color(line), style: pen)
            var shine = Path()
            shine.addArc(center: .zero, radius: r * 0.60, startAngle: .degrees(200), endAngle: .degrees(248), clockwise: false)
            bell.stroke(shine, with: .color(look.bellLight), style: StrokeStyle(lineWidth: 4, lineCap: .round))
        }
    }

    // MARK: Body

    /// One smooth, plump shape: a rice cake, a little wider at the bottom.
    static let bodyPath: Path = {
        var p = Path()
        p.move(to: CGPoint(x: 0, y: -144))
        p.addCurve(to: CGPoint(x: 63, y: -70), control1: CGPoint(x: 42, y: -144), control2: CGPoint(x: 62, y: -110))
        p.addCurve(to: CGPoint(x: 0, y: -10), control1: CGPoint(x: 64, y: -26), control2: CGPoint(x: 42, y: -10))
        p.addCurve(to: CGPoint(x: -63, y: -70), control1: CGPoint(x: -42, y: -10), control2: CGPoint(x: -64, y: -26))
        p.addCurve(to: CGPoint(x: 0, y: -144), control1: CGPoint(x: -62, y: -110), control2: CGPoint(x: -42, y: -144))
        p.closeSubpath()
        return p
    }()

    private static func drawBody(_ b: GraphicsContext, _ p: MascotPose, _ look: MascotLook) {
        // A curl on top, when there's no hat to hide it.
        if look.hat == .none || look.hat == .bow {
            var curl = Path()
            curl.move(to: CGPoint(x: -3, y: -143))
            curl.addCurve(to: CGPoint(x: 9, y: -160), control1: CGPoint(x: -7, y: -157), control2: CGPoint(x: 2, y: -165))
            b.stroke(curl, with: .color(line), style: StrokeStyle(lineWidth: 3.4, lineCap: .round))
        }
        b.fill(bodyPath, with: .color(coat))
        // One soft shade along the bottom, so she sits rather than floats.
        var inside = b
        inside.clip(to: bodyPath)
        inside.fill(Path(CGRect(x: -70, y: -150, width: 140, height: 145)), with: .radialGradient(
            Gradient(stops: [.init(color: coatShade.opacity(0), location: 0.80), .init(color: coatShade, location: 0.82)]),
            center: CGPoint(x: -5, y: -92), startRadius: 0, endRadius: 92))
        b.stroke(bodyPath, with: .color(line), style: pen)
    }

    // MARK: Belly clock

    private static func drawBelly(_ b: GraphicsContext, _ p: MascotPose, _ look: MascotLook) {
        var c = b
        c.translateBy(x: p.turn * 13, y: -37)
        c.scaleBy(x: 1 - 0.10 * abs(p.turn), y: 1)
        let face = Path(ellipseIn: CGRect(x: -13, y: -13, width: 26, height: 26))
        c.fill(face, with: .color(.white))
        c.stroke(face, with: .color(look.bell), style: StrokeStyle(lineWidth: 4))
        // Time to get up.
        var hands = Path()
        hands.move(to: CGPoint(x: 0, y: -7))
        hands.addLine(to: CGPoint(x: 0, y: 0.5))
        hands.addLine(to: CGPoint(x: 5, y: 3))
        c.stroke(hands, with: .color(line), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
    }

    // MARK: Arms

    private static func drawArms(_ b: GraphicsContext, _ p: MascotPose, _ look: MascotLook) {
        for (side, angle) in [(-1.0, p.armLeft), (1.0, p.armRight)] {
            var a = b
            // Raised, the paw moves out to the side, clear of her face.
            let up = max(0, min(1, (angle - 60) / 60))
            a.translateBy(x: side * (54 + 5 * up) - p.turn * 4, y: -58)
            a.rotate(by: .degrees(-side * min(angle, 100 + (angle - 100) * 0.55)))
            // A stub with a round end, open where it joins the body.
            var arm = Path()
            arm.move(to: CGPoint(x: -8, y: 0))
            arm.addLine(to: CGPoint(x: -8.5, y: 13))
            arm.addArc(center: CGPoint(x: 0, y: 13), radius: 8.5, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: true)
            arm.addLine(to: CGPoint(x: 8, y: 0))
            a.fill(arm, with: .color(coat))
            a.fill(Path(ellipseIn: CGRect(x: -8, y: -7, width: 16, height: 14)), with: .color(coat))
            if let cuff = look.cuff {
                var band = a
                band.clip(to: arm)
                band.fill(Path(CGRect(x: -10, y: 6, width: 20, height: 6)), with: .color(cuff))
            }
            a.stroke(arm, with: .color(line), style: pen)
        }
    }

    // MARK: Face

    private static func drawFace(_ b: GraphicsContext, _ p: MascotPose, _ look: MascotLook) {
        let shift = p.turn * 13
        let eyeY = -87.0
        for side in [-1.0, 1.0] {
            let c = CGPoint(x: side * 39 + shift * 0.85, y: eyeY + 13)
            b.fill(Path(ellipseIn: CGRect(x: c.x - 8.5, y: c.y - 5.5, width: 17, height: 11)), with: .color(blush))
        }
        for side in [-1.0, 1.0] {
            let c = CGPoint(x: side * 23 + shift, y: eyeY)
            let open = (1 - p.joy) * (1 - p.dizzy)
            if open > 0.01 { drawOpenEye(b, at: c, p: p, opacity: open) }
            if p.joy > 0.01 {
                var happy = b
                happy.opacity = p.joy * (1 - p.dizzy)
                var arc = Path()
                arc.move(to: CGPoint(x: c.x - 7.5, y: c.y + 3))
                arc.addQuadCurve(to: CGPoint(x: c.x + 7.5, y: c.y + 3), control: CGPoint(x: c.x, y: c.y - 10))
                happy.stroke(arc, with: .color(ink), style: StrokeStyle(lineWidth: 4, lineCap: .round))
            }
            if p.dizzy > 0.01 {
                var shut = b
                shut.opacity = p.dizzy
                // > <
                var cross = Path()
                cross.move(to: CGPoint(x: c.x + side * 6, y: c.y - 6))
                cross.addLine(to: CGPoint(x: c.x - side * 5, y: c.y))
                cross.addLine(to: CGPoint(x: c.x + side * 6, y: c.y + 6))
                shut.stroke(cross, with: .color(ink), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
            }
        }
        if look.glasses == .sun { drawSunglasses(b, shift: shift, eyeY: eyeY) }
        drawMouth(b, p, x: shift * 1.1, y: eyeY + 9)
    }

    /// A dark button with one glint in it. Nothing more.
    private static func drawOpenEye(_ b: GraphicsContext, at c: CGPoint, p: MascotPose, opacity: Double) {
        var e = b
        e.opacity = opacity
        let at = CGPoint(x: c.x + p.gaze * 3.5, y: c.y)
        guard p.eyes > 0.25 else {
            var lid = Path()
            lid.move(to: CGPoint(x: at.x - 6.5, y: at.y + 1))
            lid.addQuadCurve(to: CGPoint(x: at.x + 6.5, y: at.y + 1), control: CGPoint(x: at.x, y: at.y + 6))
            e.stroke(lid, with: .color(ink), style: StrokeStyle(lineWidth: 3.6, lineCap: .round))
            return
        }
        let w = 7.4, h = 9.2 * p.eyes
        e.fill(Path(ellipseIn: CGRect(x: at.x - w, y: at.y - h, width: 2 * w, height: 2 * h)), with: .color(ink))
        e.fill(Path(ellipseIn: CGRect(x: at.x - 4.8, y: at.y - h * 0.74, width: 6, height: 6 * p.eyes)), with: .color(.white))
    }

    private static func drawSunglasses(_ b: GraphicsContext, shift: Double, eyeY: Double) {
        // Pushed up onto the forehead, so the eyes stay the star.
        var g = b
        g.translateBy(x: shift * 0.7, y: eyeY - 27)
        var bridge = Path()
        bridge.move(to: CGPoint(x: -6, y: -1)); bridge.addQuadCurve(to: CGPoint(x: 6, y: -1), control: CGPoint(x: 0, y: -5))
        g.stroke(bridge, with: .color(line), style: pen)
        for side in [-1.0, 1.0] {
            let lens = Path(roundedRect: CGRect(x: side * 17 - 12, y: -8, width: 24, height: 16), cornerSize: CGSize(width: 8, height: 8))
            g.fill(lens, with: .color(Color(hex: 0xFF9F6B)))
            var glare = Path()
            glare.move(to: CGPoint(x: side * 17 - 5, y: 2)); glare.addLine(to: CGPoint(x: side * 17 - 1, y: -4))
            g.stroke(glare, with: .color(.white.opacity(0.85)), style: StrokeStyle(lineWidth: 2.6, lineCap: .round))
            g.stroke(lens, with: .color(line), style: pen)
        }
    }

    private static func drawMouth(_ b: GraphicsContext, _ p: MascotPose, x: Double, y: Double) {
        if p.mouth < 0.2 {
            var smile = Path()
            smile.move(to: CGPoint(x: x - 5, y: y))
            smile.addQuadCurve(to: CGPoint(x: x + 5, y: y), control: CGPoint(x: x, y: y + 6))
            b.stroke(smile, with: .color(ink), style: StrokeStyle(lineWidth: 3.2, lineCap: .round))
            return
        }
        let wide = 5 + 2.2 * p.mouth, drop = 3 + 7.5 * p.mouth
        var laugh = Path()
        laugh.move(to: CGPoint(x: x - wide, y: y - 0.5))
        laugh.addQuadCurve(to: CGPoint(x: x + wide, y: y - 0.5), control: CGPoint(x: x, y: y + 1.5))
        laugh.addCurve(to: CGPoint(x: x - wide, y: y - 0.5),
                       control1: CGPoint(x: x + wide, y: y + drop * 1.32), control2: CGPoint(x: x - wide, y: y + drop * 1.32))
        laugh.closeSubpath()
        b.fill(laugh, with: .color(ink))
        var tongue = b
        tongue.clip(to: laugh)
        tongue.fill(Path(ellipseIn: CGRect(x: x - 5, y: y + drop * 0.46, width: 10, height: 9)), with: .color(Color(hex: 0xFF8FA9)))
        b.stroke(laugh, with: .color(ink), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
    }

    // MARK: Effects

    static func star(_ k: Double) -> Path {
        var star = Path()
        star.move(to: CGPoint(x: 0, y: -k))
        star.addQuadCurve(to: CGPoint(x: k, y: 0), control: CGPoint(x: k * 0.14, y: -k * 0.14))
        star.addQuadCurve(to: CGPoint(x: 0, y: k), control: CGPoint(x: k * 0.14, y: k * 0.14))
        star.addQuadCurve(to: CGPoint(x: -k, y: 0), control: CGPoint(x: -k * 0.14, y: k * 0.14))
        star.addQuadCurve(to: CGPoint(x: 0, y: -k), control: CGPoint(x: -k * 0.14, y: -k * 0.14))
        return star
    }

    /// Sparkles (in the ground frame, so they don't bounce with the body).
    private static func drawSparkles(_ g: GraphicsContext, _ p: MascotPose, _ t: Double) {
        let spots: [(Double, Double, Double, Double)] = [
            (18, 44, 9, 0.0), (184, 52, 11, 1.3), (12, 118, 6, 2.4), (190, 122, 7, 3.4), (158, 14, 8, 4.6),
        ]
        for (x, y, r, phase) in spots {
            let pulse = 0.5 + 0.5 * sin(t * 4.2 + phase)
            var s = g
            s.opacity = p.sparkle * (0.35 + 0.65 * pulse)
            s.translateBy(x: x, y: y)
            s.rotate(by: .degrees(18 * sin(t * 1.7 + phase)))
            s.fill(star(r * (0.65 + 0.45 * pulse)), with: .color(gold))
        }
    }

    /// Stars circling the head after a crash.
    private static func drawDizzyStars(_ b: GraphicsContext, _ t: Double) {
        for i in 0..<4 {
            let a = t * 5 + Double(i) * .pi / 2
            var s = b
            s.translateBy(x: cos(a) * 52, y: -152 + sin(a) * 11)
            s.opacity = sin(a) > 0 ? 1 : 0.55
            s.fill(star(9), with: .color(gold))
            s.stroke(star(9), with: .color(Color(hex: 0xD99A1E)), lineWidth: 1)
        }
    }
}

#Preview {
    VStack {
        HStack { Mascot(mood: .wave, size: 150); Mascot(mood: .jacks, size: 150) }
        HStack { Mascot(mood: .ring, size: 150); Mascot(mood: .cheer, size: 150) }
        HStack { Mascot(mood: .look, size: 150); Mascot(mood: .idle, size: 150) }
        HStack { Mascot(mood: .fly, size: 150); Mascot(mood: .dance, size: 150) }
    }
}
