import SwiftUI

/// Draws one instant of the game. The game counts in screen heights from
/// the bottom; the screen in points from the top.
enum FlightScene {
    static func draw(in context: inout GraphicsContext, size: CGSize, shot: FlightFeed.Snapshot?, season: Season, calm: Bool) {
        guard let shot else { return }
        let game = shot.game, h = size.height, t = shot.time
        let sinceCrash = t - shot.crashedAt
        func y(_ up: Double) -> CGFloat { (1 - up) * h }

        // The whole world jolts when something is hit.
        var world = context
        if !calm, sinceCrash < 0.4 {
            let fade = 1 - sinceCrash / 0.4
            world.translateBy(x: 9 * sin(sinceCrash * 70) * fade, y: 6 * cos(sinceCrash * 55) * fade)
        }

        for pipe in game.pipes {
            let x = pipe.x * h, w = FlightGame.pipeWidth * h
            guard x < size.width + 30, x + w > -30 else { continue }
            // From the very top edge down, and from the very bottom edge up.
            ThemedPipes.draw(in: world, rect: CGRect(x: x, y: 0, width: w, height: y(pipe.gapTop)),
                             hangs: true, season: season, time: t, seed: pipe.id * 2)
            ThemedPipes.draw(in: world, rect: CGRect(x: x, y: y(pipe.gapBottom), width: w, height: h - y(pipe.gapBottom)),
                             hangs: false, season: season, time: t, seed: pipe.id * 2 + 1)
        }

        let centre = CGPoint(x: game.wakeyX * h, y: y(game.wakeyY))
        let tall = FlightGame.wakeyHeight * h

        // The wind she leaves behind, along the way she flew.
        if game.phase != .crashed {
            FlightTrail.draw(in: world, points: shot.trail, distance: game.distance, centre: centre, tall: tall,
                             screen: h, time: t, season: season, calm: calm)
        }

        if case .calibrating(let done) = shot.status { ring(in: world, centre: centre, radius: tall * 0.82, done: done, season: season) }

        // Wakey: nose up when climbing, down when diving.
        var pose: MascotPose
        var at = centre
        if game.phase == .crashed {
            pose = MascotPose.of(.bonk, at: t, still: calm)
            // Knocked back and down a little.
            let k = min(1, sinceCrash / 0.5)
            at.x -= tall * 0.35 * sin(k * .pi / 2)
            at.y += tall * 0.5 * k * k
        } else {
            pose = MascotPose.of(.fly, at: t, still: calm)
            pose.tilt += max(-26, min(26, -game.climb * 38))
            let cheer = t - shot.scoredAt
            if cheer < 0.45 { pose.joy = 1; pose.mouth = 1 }
        }
        // A soft light behind, so a cream bell shows on a cream wall.
        world.fill(Path(ellipseIn: CGRect(x: at.x - tall * 0.75, y: at.y - tall * 0.75, width: tall * 1.5, height: tall * 1.5)),
                   with: .radialGradient(Gradient(colors: [.black.opacity(0.18), .clear]),
                                         center: at, startRadius: tall * 0.2, endRadius: tall * 0.75))
        MascotArt.draw(in: &world, centre: at, height: tall, pose: pose, time: t, look: .of(season))

        // "+1"
        let sinceScore = t - shot.scoredAt
        if sinceScore < 0.7 {
            let k = sinceScore / 0.7
            var pop = world
            pop.opacity = 1 - k * k
            pop.addFilter(.shadow(color: .black.opacity(0.5), radius: 3, y: 1))
            pop.draw(Text("+1").font(.system(size: tall * 0.42, weight: .black, design: .rounded)).foregroundColor(MascotArt.gold),
                     at: CGPoint(x: centre.x + tall * 0.62, y: centre.y - tall * (0.45 + 0.6 * k)))
        }
    }

    /// The "hold still" ring filling up around Wakey.
    private static func ring(in world: GraphicsContext, centre: CGPoint, radius: CGFloat, done: Double, season: Season) {
        let circle = Path(ellipseIn: CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2))
        world.stroke(circle, with: .color(.white.opacity(0.35)), lineWidth: 6)
        var arc = Path()
        arc.addArc(center: centre, radius: radius, startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * done), clockwise: false)
        world.stroke(arc, with: .color(.green), style: StrokeStyle(lineWidth: 6, lineCap: .round))
    }
}
