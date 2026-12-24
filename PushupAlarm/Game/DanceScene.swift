import SwiftUI

/// Draws the dance floor. `beats` counts the song's beats.
enum DanceScene {
    static func draw(in context: inout GraphicsContext, size: CGSize, beats: Double, intensity: Double,
                     dancing: Bool, season: Season, calm: Bool) {
        let h = size.height
        let level = min(1, max(0, intensity))
        // Brightest on the beat. (Not a strobe: it swells and fades by a
        // third, twice a second — and not at all with Reduce Motion.)
        let pulse = calm ? 0.8 : 0.68 + 0.32 * exp(-3.2 * (beats - beats.rounded(.down)))
        let power = (0.18 + 0.82 * level) * pulse
        lights(in: context, size: size, beats: calm ? 0 : beats, power: power, colours: season.accentColors)

        // Wakey, bottom left, clear of the pill and the buttons.
        let tall = min(150, h * 0.17)
        // Its own dance runs at two beats a second.
        let pose = MascotPose.of(dancing ? .dance : .look, at: beats / 2, still: calm)
        var stage = context
        stage.translateBy(x: 14, y: h - tall * 1.1 - 128)
        MascotArt.draw(in: &stage, size: CGSize(width: tall, height: tall * 1.1), pose: pose, time: beats / 2, look: .of(season))
    }

    /// Beams, mirror-ball dots and a glowing floor. `beats` 0 = held still.
    static func lights(in context: GraphicsContext, size: CGSize, beats: Double, power: Double, colours accents: [Color]) {
        let w = size.width, h = size.height
        let colours = accents + [.white]
        var light = context
        light.blendMode = .plusLighter

        // Beams from above, swinging slowly.
        for i in 0..<5 {
            let from = CGPoint(x: w * (0.1 + 0.2 * Double(i)), y: -20)
            let swing = 0.38 * sin(beats * .pi / 4 + Double(i) * 1.7)
            let reach = h * 0.88
            func end(_ a: Double) -> CGPoint { CGPoint(x: from.x + sin(a) * reach, y: from.y + cos(a) * reach) }
            // Narrow beams inside wide ones: soft edges without a blur.
            for spread in [0.03, 0.055, 0.08, 0.105, 0.13] {
                var beam = Path()
                beam.move(to: from)
                beam.addLine(to: end(swing - spread))
                beam.addLine(to: end(swing + spread))
                beam.closeSubpath()
                light.fill(beam, with: .linearGradient(
                    Gradient(colors: [colours[i % 2].opacity(0.11 * power), colours[i % 2].opacity(0.05 * power), .clear]),
                    startPoint: from, endPoint: end(swing)))
            }
        }

        // Mirror-ball dots sliding round the room.
        for i in 0..<34 {
            let a = Double((i * 7919) % 1000) / 1000, b = Double((i * 104729) % 1000) / 1000
            let drift = beats * (0.012 + 0.012 * b)
            let x = (a + drift).truncatingRemainder(dividingBy: 1) * (w + 60) - 30
            let y = h * (0.06 + 0.86 * b) + 14 * sin(beats * 0.6 + a * 9)
            let r = (4 + 7 * Double((i * 31) % 10) / 10) * min(1, h / 500 + 0.15)
            light.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r * 0.7, width: r * 2, height: r * 1.4)),
                       with: .radialGradient(Gradient(colors: [colours[i % 3].opacity(0.75 * power), .clear]),
                                             center: CGPoint(x: x, y: y), startRadius: 0, endRadius: r))
        }

        // The floor glows underfoot.
        var floor = light
        floor.translateBy(x: w / 2, y: h)
        floor.scaleBy(x: 1, y: h * 0.24 / (w * 0.75))
        floor.fill(Path(ellipseIn: CGRect(x: -w * 0.75, y: -w * 0.75, width: w * 1.5, height: w * 1.5)),
                   with: .radialGradient(Gradient(colors: [colours[0].opacity(0.55 * power), colours[1].opacity(0.28 * power), .clear]),
                                         center: .zero, startRadius: 0, endRadius: w * 0.75))
    }
}
