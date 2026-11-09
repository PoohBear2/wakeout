import SwiftUI

/// The body position the dotted pushup silhouette is asking for.
enum SilhouettePose: Equatable {
    /// Plank with arms extended — the start (and end) of every rep.
    case top
    /// Chest lowered, elbows bent — the bottom of the rep.
    case bottom
}

/// The dotted silhouette overlay for Detection v4.
///
/// Shows a dashed, front-facing outline of the position the user must reach
/// next (`SilhouettePose.top` or `.bottom`). Both poses share the same
/// topology — head, shoulder line, two arms, planted hands, ground line — so
/// the shape morphs smoothly between them when the target flips. The hands
/// stay in the same spot in both poses, exactly like a real pushup.
///
/// The same two silhouettes are used at every difficulty level.
struct PushupSilhouetteView: View {
    let pose: SilhouettePose
    /// Green highlight — while the user is locked into the top silhouette
    /// during alignment, and as a brief flash whenever a position is reached.
    let highlighted: Bool

    var body: some View {
        PushupSilhouetteShape(progress: pose == .top ? 0 : 1)
            .stroke(style: StrokeStyle(lineWidth: 3.5, lineCap: .round, dash: [7, 8]))
            .foregroundStyle(highlighted ? Color.green : Color.white.opacity(0.9))
            .shadow(color: .black.opacity(0.55), radius: 3)
            .animation(.easeInOut(duration: 0.28), value: pose)
            .animation(.easeInOut(duration: 0.15), value: highlighted)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// One shape, two poses: `progress` 0 is the top position (plank, arms
/// extended), 1 is the bottom position (chest lowered, elbows flared). Every
/// control point is linearly interpolated, so SwiftUI can animate the morph.
struct PushupSilhouetteShape: Shape {
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        // Draw inside a centered 3:4 box so proportions hold on any screen.
        let boxW = min(rect.width, rect.height * 0.75)
        let boxH = boxW * 4 / 3
        let box = CGRect(x: rect.midX - boxW / 2,
                         y: rect.midY - boxH / 2,
                         width: boxW, height: boxH)

        func lerp(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * progress }
        func P(_ top: CGPoint, _ bottom: CGPoint) -> CGPoint {
            CGPoint(x: box.minX + lerp(top.x, bottom.x) * box.width,
                    y: box.minY + lerp(top.y, bottom.y) * box.height)
        }

        // Normalized control points (x, y with y down), top-pose / bottom-pose.
        let headC   = P(CGPoint(x: 0.500, y: 0.315), CGPoint(x: 0.500, y: 0.615))
        let headR   = lerp(0.082, 0.092) * box.width
        let shL     = P(CGPoint(x: 0.365, y: 0.455), CGPoint(x: 0.315, y: 0.720))
        let shR     = P(CGPoint(x: 0.635, y: 0.455), CGPoint(x: 0.685, y: 0.720))
        let elbL    = P(CGPoint(x: 0.335, y: 0.635), CGPoint(x: 0.185, y: 0.780))
        let elbR    = P(CGPoint(x: 0.665, y: 0.635), CGPoint(x: 0.815, y: 0.780))
        // Hands are planted: identical in both poses.
        let handL   = P(CGPoint(x: 0.305, y: 0.825), CGPoint(x: 0.305, y: 0.825))
        let handR   = P(CGPoint(x: 0.695, y: 0.825), CGPoint(x: 0.695, y: 0.825))

        var path = Path()

        // Head
        path.addEllipse(in: CGRect(x: headC.x - headR, y: headC.y - headR,
                                   width: headR * 2, height: headR * 2))

        // Shoulder line
        path.move(to: shL)
        path.addLine(to: shR)

        // Arms — quad curves through the elbows: straight at the top pose,
        // flared outward at the bottom pose.
        path.move(to: shL)
        path.addQuadCurve(to: handL, control: elbL)
        path.move(to: shR)
        path.addQuadCurve(to: handR, control: elbR)

        // Hands
        let handW = 0.055 * box.width
        let handH = 0.028 * box.height
        for hand in [handL, handR] {
            path.addEllipse(in: CGRect(x: hand.x - handW / 2, y: hand.y - handH / 2,
                                       width: handW, height: handH))
        }

        // Ground reference under the hands
        let groundY = box.minY + 0.865 * box.height
        path.move(to: CGPoint(x: box.minX + 0.20 * box.width, y: groundY))
        path.addLine(to: CGPoint(x: box.minX + 0.80 * box.width, y: groundY))

        return path
    }
}

#Preview("Top") {
    ZStack {
        Color.black.ignoresSafeArea()
        PushupSilhouetteView(pose: .top, highlighted: false)
    }
}

#Preview("Bottom") {
    ZStack {
        Color.black.ignoresSafeArea()
        PushupSilhouetteView(pose: .bottom, highlighted: true)
    }
}
