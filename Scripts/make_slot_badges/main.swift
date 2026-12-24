import AppKit
import SceneKit

// Photographs the app's own 3D slot machine, twice per look:
//   Slot/       straight on, without its reels, for the hunt's badge
//               (GameFigure draws flat reels behind the window)
//   SlotStill/  exactly as SlotMachineView shows it, to stand in for the
//               moment the live one takes to be drawn
// Scripts/make_slot_badges/run.sh

func L(_ s: String) -> String { s }

@main struct Run {
    static func main() {
        let out = CommandLine.arguments[1]
        let renderer = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
        /// Drawn at twice the size, then halved.
        func photograph(_ machine: SlotMachineScene, _ eye: SCNNode, _ w: Int, _ h: Int, _ path: String) {
            machine.scene.background.contents = NSColor.clear
            renderer.scene = machine.scene
            renderer.pointOfView = eye
            machine.update(at: 0.3)
            let shot = renderer.snapshot(atTime: 0.3, with: CGSize(width: w * 2, height: h * 2), antialiasingMode: .multisampling4X)
            let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.interpolationQuality = .high
            c.draw(shot.cgImage(forProposedRect: nil, context: nil, hints: nil)!, in: CGRect(x: 0, y: 0, width: w, height: h))
            let file = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, "public.heic" as CFString, 1, nil)!
            CGImageDestinationAddImage(file, c.makeImage()!, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
            guard CGImageDestinationFinalize(file) else { fatalError("could not write \(path)") }
        }
        for folder in ["Slot", "SlotStill"] { try! FileManager.default.createDirectory(atPath: out + "/" + folder, withIntermediateDirectories: true) }
        for season in Season.allCases {
            let machine = SlotMachineScene(pool: HuntItem.allCases, finish: .init(season))
            photograph(machine, machine.camera, 900, 960, out + "/SlotStill/\(season.rawValue).heic")
            machine.inside.forEach { $0.isHidden = true }
            let lens = SCNCamera()
            lens.usesOrthographicProjection = true
            // 4.4 units square: GameFigure's numbers for the window rely on it.
            lens.orthographicScale = 2.2
            lens.zNear = 1; lens.zFar = 40
            let eye = SCNNode()
            eye.camera = lens
            eye.simdPosition = SIMD3(0.2, 2.15, 14)
            machine.scene.rootNode.addChildNode(eye)
            photograph(machine, eye, 520, 520, out + "/Slot/\(season.rawValue).heic")
        }
    }
}
