import SwiftUI

/// The games' answer to the stick figure: a tiny scene that plays itself.
/// Wakey threading the pipes, Wakey on the dance floor, reels spinning. In
/// the colours and the outfit of the current look. Fills whatever frame it
/// is given, from a 30 pt badge to the hero on the exercise page.
struct GameFigure: View {
    let exercise: Exercise
    var animated = true
    var season: Season = .current

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if animated, !reduceMotion {
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
                    scene(timeline.date.timeIntervalSinceReferenceDate, still: false)
                }
            } else {
                scene(2.9, still: true)
            }
        }
        .accessibilityHidden(true)
    }

    private func scene(_ t: Double, still: Bool) -> some View {
        Canvas { context, size in
            switch exercise {
            case .flight: Self.flight(&context, size, t, season, still)
            case .hunt:   Self.reels(&context, size, t, season)
            default:      Self.dance(&context, size, t, season, still)
            }
        }
    }

    static func flight(_ context: inout GraphicsContext, _ size: CGSize, _ t: Double, _ season: Season, _ still: Bool) {
        let h = size.height, spacing = h * 0.98, width = h * 0.24, gap = h * 0.56
        let wakeyX = min(size.width * 0.32, h * 0.6)
        // Openings wander up and down; Wakey glides from one to the next.
        func opening(_ i: Int) -> Double { 0.5 + 0.17 * sin(Double(i) * 2.2 + 0.4) }
        let scroll = t * h * 0.36
        let first = Int((scroll / spacing).rounded(.down)) - 1
        for i in first...(first + Int(size.width / spacing) + 3) {
            let x = Double(i) * spacing - scroll + spacing * 0.5
            let centre = opening(i) * h
            ThemedPipes.draw(in: context, rect: CGRect(x: x, y: 0, width: width, height: centre - gap / 2),
                             hangs: true, season: season, time: t, seed: i * 2)
            ThemedPipes.draw(in: context, rect: CGRect(x: x, y: centre + gap / 2, width: width, height: h - centre - gap / 2),
                             hangs: false, season: season, time: t, seed: i * 2 + 1)
        }
        let along = (scroll + wakeyX - spacing * 0.5 - width / 2) / spacing
        let i = Int(along.rounded(.down)), k = along - Double(i), ease = k * k * (3 - 2 * k)
        let from = opening(i), to = opening(i + 1)
        var pose = MascotPose.of(.fly, at: t, still: still)
        pose.tilt += (to - from) * 6 * k * (1 - k) * 60
        MascotArt.draw(in: &context, centre: CGPoint(x: wakeyX, y: (from + (to - from) * ease) * h),
                       height: h * 0.36, pose: pose, time: t, look: .of(season))
    }

    static func dance(_ context: inout GraphicsContext, _ size: CGSize, _ t: Double, _ season: Season, _ still: Bool) {
        DanceScene.lights(in: context, size: size, beats: t * 2, power: 1, colours: season.accentColors)
        MascotArt.draw(in: &context, centre: CGPoint(x: size.width / 2, y: size.height * 0.54), height: size.height * 0.68,
                       pose: MascotPose.of(.dance, at: t, still: still), time: t, look: .of(season))
    }

    /// The hunt's slot machine: the 3D one, photographed straight on
    /// (Scripts/make_slot_badges), with flat reels turning in its window.
    static func reels(_ context: inout GraphicsContext, _ size: CGSize, _ t: Double, _ season: Season) {
        let side = min(size.height, size.width) * 0.87
        let box = CGRect(x: (size.width - side) / 2 + side * 0.03, y: size.height - side * 0.94, width: side, height: side)
        // The picture is 4.4 machine units square, its middle at (0.2, 2.15).
        func at(_ x: Double, _ y: Double) -> CGPoint {
            CGPoint(x: box.minX + (x + 2.0) / 4.4 * side, y: box.minY + (4.35 - y) / 4.4 * side)
        }
        let unit = side / 4.4
        // Wakey looks over the top of the machine.
        MascotArt.draw(in: &context, centre: at(0, 4.52), height: side * 0.35,
                       pose: MascotPose.of(.look, at: t, still: false), time: t, look: .of(season))

        let symbols: [HuntItem] = [.toilet, .television, .mug, .chair, .clock, .shoes]
        let topLeft = at(-1.27, 2.70), bottomRight = at(1.27, 1.32)
        let window = CGRect(x: topLeft.x, y: topLeft.y, width: bottomRight.x - topLeft.x, height: bottomRight.y - topLeft.y)
        var inside = context
        inside.clip(to: Path(window))
        inside.fill(Path(window), with: .color(Color(hex: 0x1A1210)))
        // Spin for two seconds, rest on a match for two.
        let cycle = t.truncatingRemainder(dividingBy: 4), round = Int(t / 4), pitch = 0.72 * unit, icon = 0.60 * unit
        for reel in 0..<3 {
            let middle = at(Double(reel - 1) * 0.84, 2.01)
            inside.fill(Path(CGRect(x: middle.x - 0.40 * unit, y: window.minY, width: 0.80 * unit, height: window.height)),
                        with: .color(Color(hex: 0xF6EFDD)))
            let stop = 1.0 + Double(reel) * 0.5
            let left = max(0, 1 - cycle / stop), roll = 12 * left * left
            let base = Int(roll.rounded(.down))
            for i in (base - 1)...(base + 2) {
                let symbol = symbols[((round + i * (reel + 1)) % 6 + 6) % 6]
                let y = middle.y - (Double(i) - roll) * pitch
                inside.withCGContext { HuntArt.draw(symbol, in: $0, rect: CGRect(x: middle.x - icon / 2, y: y - icon / 2, width: icon, height: icon)) }
            }
        }
        inside.fill(Path(window), with: .linearGradient(
            Gradient(stops: [.init(color: Color(hex: 0x120805).opacity(0.62), location: 0), .init(color: .clear, location: 0.32),
                             .init(color: .clear, location: 0.70), .init(color: Color(hex: 0x120805).opacity(0.50), location: 1)]),
            startPoint: CGPoint(x: 0, y: window.minY), endPoint: CGPoint(x: 0, y: window.maxY)))
        context.draw(Image("Slot/\(season.rawValue)"), in: box)
    }
}

#Preview {
    HStack {
        ForEach([Exercise.flight, .dance, .hunt]) { ExerciseBadge(exercise: $0, size: 110) }
    }
}
