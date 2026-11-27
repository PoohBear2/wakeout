import SwiftUI

/// Wakey — Wakeout's mascot: the alarm clock from the app icon, come to
/// life. Two bells for ears, two stubby legs, white cartoon gloves, a clock
/// face with a big-eyed smile.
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
    }

    var mood: Mood = .idle
    var size: CGFloat = 180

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
                MascotArt.draw(in: &context, size: canvas, pose: pose, time: t)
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

    func mixed(with other: MascotPose, _ p: Double) -> MascotPose {
        func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * p }
        return MascotPose(
            lift: mix(lift, other.lift), stretch: mix(stretch, other.stretch),
            tilt: mix(tilt, other.tilt), shake: mix(shake, other.shake),
            armLeft: mix(armLeft, other.armLeft), armRight: mix(armRight, other.armRight),
            legs: mix(legs, other.legs), bells: mix(bells, other.bells),
            eyes: mix(eyes, other.eyes), joy: mix(joy, other.joy), gaze: mix(gaze, other.gaze),
            mouth: mix(mouth, other.mouth), sparkle: mix(sparkle, other.sparkle))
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
        guard !still else {
            p.eyes = 1
            if mood == .wave || mood == .cheer { p.armRight = 150; p.mouth = 0.8 }
            if mood == .cheer { p.armLeft = 150; p.joy = 1; p.sparkle = 1 }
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

        case .look:
            // Eased side to side, with a pause at each end.
            let sweep = sin(t * 1.5)
            p.gaze = max(-1, min(1, 1.5 * sweep))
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
        }
        return p
    }
}

// MARK: - Drawing

/// The art, in a 200 × 220 box with the ground at y = 200. Everything is
/// drawn back to front: shadow, legs, bells, arms, body, face.
enum MascotArt {
    private static let pink = Color(red: 1.0, green: 0.302, blue: 0.553)
    private static let rose = Color(red: 1.0, green: 0.56, blue: 0.72)
    private static let violet = Color(red: 0.561, green: 0.420, blue: 1.0)
    private static let grape = Color(red: 0.40, green: 0.27, blue: 0.86)
    private static let ink = Color(red: 0.19, green: 0.13, blue: 0.36)
    private static let cream = Color(red: 1.0, green: 0.975, blue: 0.985)
    private static let gold = Color(red: 1.0, green: 0.83, blue: 0.36)

    static func draw(in context: inout GraphicsContext, size: CGSize, pose p: MascotPose, time t: Double) {
        let unit = min(size.width / 200, size.height / 220)
        var g = context
        g.translateBy(x: (size.width - 200 * unit) / 2, y: (size.height - 220 * unit) / 2)
        g.scaleBy(x: unit, y: unit)

        // Ground shadow: shrinks and fades as the body leaves the floor.
        let air = min(1, p.lift / 18)
        let shadowWidth = 104 - 34 * air + 16 * p.legs
        g.fill(Path(ellipseIn: CGRect(x: 100 - shadowWidth / 2, y: 197, width: shadowWidth, height: 13 - 4 * air)),
               with: .color(.black.opacity(0.16 - 0.07 * air)))

        // Body frame: origin at the feet, squash and stretch from there.
        var b = g
        b.translateBy(x: 100 + p.shake, y: 200 - p.lift)
        b.rotate(by: .degrees(p.tilt))
        b.scaleBy(x: 1 - p.stretch * 0.8, y: 1 + p.stretch)

        let centre = CGPoint(x: 0, y: -86)
        let radius = 60.0

        // Legs and shoes.
        for side in [-1.0, 1.0] {
            let hip = CGPoint(x: side * 24, y: -40)
            let foot = CGPoint(x: side * (30 + 17 * p.legs), y: -9)
            var leg = Path()
            leg.move(to: hip)
            leg.addLine(to: foot)
            b.stroke(leg, with: .color(grape), style: StrokeStyle(lineWidth: 15, lineCap: .round))
            let shoe = CGRect(x: foot.x - 13 + side * 4, y: foot.y - 3, width: 26, height: 14)
            b.fill(Path(roundedRect: shoe, cornerRadius: 7), with: .color(ink))
            b.fill(Path(roundedRect: shoe.insetBy(dx: 5, dy: 4).offsetBy(dx: side * 3, dy: -2.5), cornerRadius: 2),
                   with: .color(.white.opacity(0.22)))
        }

        // The striker between the bells.
        var stem = Path()
        stem.move(to: CGPoint(x: 0, y: centre.y - radius + 4))
        stem.addLine(to: CGPoint(x: 0, y: centre.y - radius - 9))
        b.stroke(stem, with: .color(grape), style: StrokeStyle(lineWidth: 6, lineCap: .round))
        b.fill(Path(ellipseIn: CGRect(x: -6.5, y: centre.y - radius - 20, width: 13, height: 13)), with: .color(grape))

        // Bells: two domes sitting on the shoulders of the body, each
        // swinging about its own base.
        for side in [-1.0, 1.0] {
            var bell = b
            bell.translateBy(x: side * 41, y: centre.y - 45)
            bell.rotate(by: .degrees(side * 40 + p.bells * side))
            var dome = Path()
            dome.move(to: CGPoint(x: -27, y: 0))
            dome.addArc(center: .zero, radius: 27, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
            dome.closeSubpath()
            bell.fill(dome, with: .linearGradient(
                Gradient(colors: [rose, pink]),
                startPoint: CGPoint(x: -20, y: -27), endPoint: CGPoint(x: 20, y: 0)))
            // A soft shine across the top of each dome.
            var shine = Path()
            shine.addArc(center: .zero, radius: 20, startAngle: .degrees(215), endAngle: .degrees(265), clockwise: false)
            bell.stroke(shine, with: .color(.white.opacity(0.55)), style: StrokeStyle(lineWidth: 4, lineCap: .round))
        }

        // Arms and gloves.
        for (side, angle) in [(-1.0, p.armLeft), (1.0, p.armRight)] {
            let shoulder = CGPoint(x: side * 50, y: centre.y + 6)
            let radians = angle * .pi / 180
            let hand = CGPoint(x: shoulder.x + side * sin(radians) * 36, y: shoulder.y + cos(radians) * 36)
            var arm = Path()
            arm.move(to: shoulder)
            arm.addLine(to: hand)
            b.stroke(arm, with: .color(grape), style: StrokeStyle(lineWidth: 12, lineCap: .round))
            let glove = CGRect(x: hand.x - 10.5, y: hand.y - 10.5, width: 21, height: 21)
            b.fill(Path(ellipseIn: glove.offsetBy(dx: 0, dy: 1.5)), with: .color(ink.opacity(0.18)))
            b.fill(Path(ellipseIn: glove), with: .color(.white))
            // Thumb: a small bump on the inside of the glove.
            let thumb = CGPoint(x: hand.x - side * cos(radians) * 9, y: hand.y + sin(radians) * 9 * 0.9)
            b.fill(Path(ellipseIn: CGRect(x: thumb.x - 5, y: thumb.y - 5, width: 10, height: 10)), with: .color(.white))
        }

        // Body.
        let body = Path(ellipseIn: CGRect(x: centre.x - radius, y: centre.y - radius,
                                          width: radius * 2, height: radius * 2))
        b.fill(body, with: .linearGradient(
            Gradient(colors: [pink, Color(red: 0.80, green: 0.36, blue: 0.86), violet]),
            startPoint: CGPoint(x: -50, y: centre.y - 54), endPoint: CGPoint(x: 48, y: centre.y + 56)))
        // Shading: a darker underside and a soft highlight up top, both
        // clipped to the body.
        b.drawLayer { layer in
            layer.clip(to: body)
            layer.addFilter(.blur(radius: 9))
            layer.fill(Path(ellipseIn: CGRect(x: -58, y: centre.y + 30, width: 116, height: 50)),
                       with: .color(grape.opacity(0.55)))
            layer.fill(Path(ellipseIn: CGRect(x: -46, y: centre.y - 62, width: 56, height: 30)),
                       with: .color(.white.opacity(0.45)))
        }

        // Clock face.
        let faceRadius = 45.0
        let faceCentre = CGPoint(x: 0, y: centre.y + 3)
        let face = Path(ellipseIn: CGRect(x: -faceRadius, y: faceCentre.y - faceRadius,
                                          width: faceRadius * 2, height: faceRadius * 2))
        b.fill(face.offsetBy(dx: 0, dy: 2), with: .color(ink.opacity(0.16)))
        b.fill(face, with: .linearGradient(
            Gradient(colors: [.white, cream]),
            startPoint: CGPoint(x: 0, y: faceCentre.y - faceRadius),
            endPoint: CGPoint(x: 0, y: faceCentre.y + faceRadius)))
        // Hour ticks at 12, 3, 6 and 9.
        for (dx, dy) in [(0.0, -1.0), (1.0, 0.0), (0.0, 1.0), (-1.0, 0.0)] {
            let c = CGPoint(x: dx * 38.5, y: faceCentre.y + dy * 38.5)
            b.fill(Path(ellipseIn: CGRect(x: c.x - 2, y: c.y - 2, width: 4, height: 4)),
                   with: .color(violet.opacity(0.38)))
        }

        // Cheeks.
        for side in [-1.0, 1.0] {
            b.fill(Path(ellipseIn: CGRect(x: side * 29 - 8.5, y: faceCentre.y + 6, width: 17, height: 10)),
                   with: .color(rose.opacity(0.62)))
        }

        // Eyes: open ovals that cross-fade into happy arcs.
        let eyeY = faceCentre.y - 7.0
        for side in [-1.0, 1.0] {
            let c = CGPoint(x: side * 16.5 + p.gaze * 4.2, y: eyeY)
            if p.joy < 0.99 {
                var open = b
                open.opacity = 1 - p.joy
                let h = 19 * max(0.08, p.eyes)
                open.fill(Path(ellipseIn: CGRect(x: c.x - 6.8, y: c.y - h / 2, width: 13.6, height: h)),
                          with: .color(ink))
                if p.eyes > 0.5 {
                    let glint = (p.eyes - 0.5) * 2
                    open.fill(Path(ellipseIn: CGRect(x: c.x - 4.6 + p.gaze * 1.2, y: c.y - 6.6, width: 5.6, height: 5.6)),
                              with: .color(.white.opacity(glint)))
                    open.fill(Path(ellipseIn: CGRect(x: c.x + 1.2 + p.gaze * 1.2, y: c.y + 1.8, width: 2.8, height: 2.8)),
                              with: .color(.white.opacity(0.8 * glint)))
                }
            }
            if p.joy > 0.01 {
                var happy = b
                happy.opacity = p.joy
                var arc = Path()
                arc.move(to: CGPoint(x: c.x - 7.5, y: c.y + 3.5))
                arc.addQuadCurve(to: CGPoint(x: c.x + 7.5, y: c.y + 3.5), control: CGPoint(x: c.x, y: c.y - 9))
                happy.stroke(arc, with: .color(ink), style: StrokeStyle(lineWidth: 4.4, lineCap: .round))
            }
        }

        // Mouth: a smile that opens into a laugh.
        let mouthY = faceCentre.y + 11.0
        let wide = 8.5 + 2.5 * p.mouth
        if p.mouth < 0.2 {
            var smile = Path()
            smile.move(to: CGPoint(x: -wide, y: mouthY))
            smile.addQuadCurve(to: CGPoint(x: wide, y: mouthY), control: CGPoint(x: 0, y: mouthY + 9))
            b.stroke(smile, with: .color(ink), style: StrokeStyle(lineWidth: 3.6, lineCap: .round))
        } else {
            let drop = 5 + 13 * p.mouth
            var laugh = Path()
            laugh.move(to: CGPoint(x: -wide, y: mouthY))
            laugh.addQuadCurve(to: CGPoint(x: wide, y: mouthY), control: CGPoint(x: 0, y: mouthY - 1.5))
            laugh.addCurve(to: CGPoint(x: -wide, y: mouthY),
                           control1: CGPoint(x: wide - 1, y: mouthY + drop * 1.25),
                           control2: CGPoint(x: -wide + 1, y: mouthY + drop * 1.25))
            laugh.closeSubpath()
            b.fill(laugh, with: .color(ink))
            b.drawLayer { layer in
                layer.clip(to: laugh)
                layer.fill(Path(ellipseIn: CGRect(x: -6.5, y: mouthY + drop * 0.52, width: 13, height: 11)),
                           with: .color(Color(red: 1.0, green: 0.45, blue: 0.62)))
            }
            b.stroke(laugh, with: .color(ink), style: StrokeStyle(lineWidth: 2.4, lineJoin: .round))
        }

        // Sparkles (in the ground frame, so they don't bounce with the body).
        if p.sparkle > 0.01 {
            let spots: [(Double, Double, Double, Double)] = [
                (22, 44, 9, 0.0), (178, 52, 11, 1.3), (36, 108, 6, 2.4), (168, 118, 7, 3.4), (100, 6, 8, 4.6),
            ]
            for (x, y, r, phase) in spots {
                let pulse = 0.5 + 0.5 * sin(t * 4.2 + phase)
                var s = g
                s.opacity = p.sparkle * (0.35 + 0.65 * pulse)
                s.translateBy(x: x, y: y)
                s.rotate(by: .degrees(18 * sin(t * 1.7 + phase)))
                let k = r * (0.65 + 0.45 * pulse)
                var star = Path()
                star.move(to: CGPoint(x: 0, y: -k))
                star.addQuadCurve(to: CGPoint(x: k, y: 0), control: CGPoint(x: k * 0.14, y: -k * 0.14))
                star.addQuadCurve(to: CGPoint(x: 0, y: k), control: CGPoint(x: k * 0.14, y: k * 0.14))
                star.addQuadCurve(to: CGPoint(x: -k, y: 0), control: CGPoint(x: -k * 0.14, y: k * 0.14))
                star.addQuadCurve(to: CGPoint(x: 0, y: -k), control: CGPoint(x: -k * 0.14, y: -k * 0.14))
                s.fill(star, with: .color(gold))
            }
        }
    }
}

#Preview {
    VStack {
        HStack { Mascot(mood: .wave, size: 150); Mascot(mood: .jacks, size: 150) }
        HStack { Mascot(mood: .ring, size: 150); Mascot(mood: .cheer, size: 150) }
        HStack { Mascot(mood: .look, size: 150); Mascot(mood: .idle, size: 150) }
    }
}
