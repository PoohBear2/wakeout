import AppKit
import SwiftUI

// Draws the app logo from the app's own Wakey, so the two can never drift
// apart: the Home Screen icon (light, dark, tinted) and the logo inside the
// app (light, dark).  Scripts/make_app_icon/run.sh

/// Wakey looking straight at you, bells up, mouth open.
func hero() -> MascotPose {
    var p = MascotPose()
    p.mouth = 0.85
    p.eyes = 1
    p.wings = 16
    return p
}

struct Logo: View {
    enum Style { case light, dark, tinted }
    let style: Style

    var body: some View {
        Canvas { context, size in
            let w = size.width, box = CGRect(origin: .zero, size: size)
            let middle = CGPoint(x: w / 2, y: w * 0.50)
            switch style {
            case .light:
                context.fill(Path(box), with: .linearGradient(Gradient(colors: [Color(hex: 0xFF5E9C), Color(hex: 0x8F6BFF)]),
                                                              startPoint: .zero, endPoint: CGPoint(x: w, y: w)))
                rays(context, middle, w, .white.opacity(0.13))
                context.fill(Path(box), with: .radialGradient(Gradient(colors: [.white.opacity(0.42), .clear]),
                                                              center: middle, startRadius: 0, endRadius: w * 0.56))
            case .dark:
                context.fill(Path(box), with: .linearGradient(Gradient(colors: [Color(hex: 0x3A2466), Color(hex: 0x140C28)]),
                                                              startPoint: .zero, endPoint: CGPoint(x: w, y: w)))
                rays(context, middle, w, Color(hex: 0xB79BFF).opacity(0.10))
                context.fill(Path(box), with: .radialGradient(Gradient(colors: [Color(hex: 0xB46BFF).opacity(0.50), Color(hex: 0xFF4D8D).opacity(0.16), .clear]),
                                                              center: middle, startRadius: 0, endRadius: w * 0.54))
                stars(context, w)
            case .tinted:
                break
            }
            var g = context
            MascotArt.draw(in: &g, centre: CGPoint(x: w / 2, y: w * 0.505), height: w * 0.93, pose: hero(), time: 1, look: .of(.classic))
        }
        .frame(width: 1024, height: 1024)
        .grayscale(style == .tinted ? 1 : 0)
        .contrast(style == .tinted ? 1.15 : 1)
    }

    private func rays(_ context: GraphicsContext, _ centre: CGPoint, _ w: CGFloat, _ colour: Color) {
        for i in 0..<12 {
            let a = Double(i) * .pi / 6 + 0.13
            var ray = Path()
            ray.move(to: centre)
            ray.addLine(to: CGPoint(x: centre.x + cos(a - 0.11) * w, y: centre.y + sin(a - 0.11) * w))
            ray.addLine(to: CGPoint(x: centre.x + cos(a + 0.11) * w, y: centre.y + sin(a + 0.11) * w))
            ray.closeSubpath()
            context.fill(ray, with: .color(colour))
        }
    }

    private func stars(_ context: GraphicsContext, _ w: CGFloat) {
        for (x, y, r) in [(0.12, 0.17, 0.018), (0.87, 0.13, 0.013), (0.93, 0.80, 0.016), (0.08, 0.80, 0.012), (0.50, 0.055, 0.010)] {
            var star = Path()
            for k in 0..<8 {
                let a = Double(k) * .pi / 4, d = (k % 2 == 0 ? 1 : 0.32) * r * w * 1.6
                let p = CGPoint(x: x * w + cos(a) * d, y: y * w + sin(a) * d)
                k == 0 ? star.move(to: p) : star.addLine(to: p)
            }
            star.closeSubpath()
            context.fill(star, with: .color(Color(hex: 0xFFE9A8)))
        }
    }
}

@main struct Run {
    @MainActor static func main() {
        let out = CommandLine.arguments[1]
        func save(_ logo: Logo, _ name: String, opaque: Bool) {
            let r = ImageRenderer(content: logo)
            r.scale = 1
            r.isOpaque = opaque
            guard let image = r.cgImage else { fatalError("could not draw \(name)") }
            // Straight sRGB, and no alpha channel at all where Apple forbids one.
            let info = opaque ? CGImageAlphaInfo.noneSkipLast : .premultipliedLast
            let c = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info.rawValue)!
            c.draw(image, in: CGRect(x: 0, y: 0, width: 1024, height: 1024))
            let rep = NSBitmapImageRep(cgImage: c.makeImage()!)
            try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out + "/" + name))
        }
        save(Logo(style: .light), "icon-1024.png", opaque: true)
        save(Logo(style: .dark), "icon-1024-dark.png", opaque: true)
        save(Logo(style: .tinted), "icon-1024-tinted.png", opaque: false)
    }
}
