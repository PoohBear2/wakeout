import CoreText
import Foundation
import SceneKit
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// The item hunt's slot machine as a real object: an old countertop
/// one-armed bandit in enamel, chrome and glass, modelled and lit in 3D.
/// The reels are drums that turn, stop dead and kick back a little; the
/// lever swings on its hub; the bulbs round the sign chase.
///
/// All motion is a pure function of the clock (`update(at:)`), so the same
/// scene can be drawn off screen, frame by frame, to look at it.
final class SlotMachineScene: NSObject, SCNSceneRendererDelegate {
    let scene = SCNScene()
    let camera = SCNNode()

    /// How the machine is painted.
    struct Finish {
        var enamel: UInt32
        /// The lettering on the sign.
        var sign: UInt32
        var stripe: UInt32 = 0xEBD3A0
        /// Brass trim instead of chrome.
        var brass = false
    }

    /// When each reel stops, seconds after the pull.
    static let stops: [Double] = [1.5, 2.15, 2.9]
    private static let slots = 12
    private static let radius: Float = 1.3
    private static let front: Float = 1.0

    private struct Reel {
        var symbols: [HuntItem]
        /// In slots; whole numbers have a symbol on the pay line.
        var from = 0.0, to = 0.0
    }
    private struct State {
        var reels: [Reel] = []
        var spunAt: Double?
        /// The hand on the lever, 0 … 1; nil = let go.
        var held: Double?
        var letGoAt = -100.0, letGoFrom = 0.0
        /// The machine worked its own lever (tap, button).
        var workedAt = -100.0
        var won = false
        var inviting = false
        var calm = false
    }
    private struct Strip { var sharp: CGImage, soft: CGImage, smear: CGImage }

    private let lock = NSLock()
    private var state = State()
    private var strips: [Strip] = []
    private var drums: [SCNNode] = []
    private var bulbs: [(glass: SCNMaterial, glow: SCNMaterial)] = []
    private let lever = SCNNode()
    /// What is seen through the window: left out of the badge's picture,
    /// which has its own flat reels (Scripts/make_slot_badges).
    private(set) var inside: [SCNNode] = []
    private let sign = SCNMaterial()
    private let payLamp = SCNMaterial()
    private let pool: [HuntItem]
    private let finish: Finish
    private let work = DispatchQueue(label: "slot.strips", qos: .userInitiated)

    init(pool: [HuntItem], finish: Finish) {
        self.pool = pool.isEmpty ? HuntItem.allCases : pool
        self.finish = finish
        super.init()
        for reel in 0..<3 {
            state.reels.append(Reel(symbols: fill(reel, seed: 0)))
        }
        strips = state.reels.map { Self.strip($0.symbols) }
        build()
        update(at: 0)
    }

    // MARK: - Playing it

    /// Pull: every reel turns and stops, left to right, on `item`.
    func spin(to item: HuntItem, at time: Double) {
        lock.lock()
        var fresh: [[HuntItem]] = []
        for i in 0..<3 {
            var reel = state.reels[i]
            let here = Int(reel.to.rounded())
            let slot = Self.slots
            // Lands on the far side of the drum, where a new symbol can be
            // put without anyone seeing it; the ones on show stay.
            let landing = here + slot / 2 + i
            var symbols = fill(i, seed: here + i * 5 + 1)
            for near in -1...1 { symbols[wrap(here + near)] = reel.symbols[wrap(here + near)] }
            symbols[wrap(landing)] = item
            reel.symbols = symbols
            reel.from = Double(here)
            reel.to = Double(landing + slot * (3 + i * 2))
            state.reels[i] = reel
            fresh.append(symbols)
        }
        state.spunAt = time
        state.won = true
        // Nobody's hand on the lever: it goes down by itself.
        if state.held == nil, time - state.letGoAt > 0.3 { state.workedAt = time }
        // No blur to paint behind: it stands still, or stopped long ago.
        let now = state.calm || CACurrentMediaTime() - time > Self.stops[0]
        lock.unlock()
        if now {
            install(fresh.map(Self.strip))
        } else {
            // Painted while the reels are already a blur.
            work.async { [weak self] in self?.install(fresh.map(Self.strip)) }
        }
    }

    /// A hand on the lever, 0 (up) … 1 (all the way down); nil lets go.
    func hold(_ pull: Double?, at time: Double) {
        lock.lock(); defer { lock.unlock() }
        if let pull {
            state.held = min(1, max(0, pull))
        } else if let was = state.held {
            state.held = nil
            state.letGoAt = time
            state.letGoFrom = was
        }
    }

    func set(inviting: Bool, calm: Bool) {
        lock.lock(); defer { lock.unlock() }
        state.inviting = inviting
        state.calm = calm
    }

    private func install(_ new: [Strip]) {
        lock.lock(); strips = new; lock.unlock()
    }

    private func wrap(_ i: Int) -> Int { ((i % Self.slots) + Self.slots) % Self.slots }

    /// A reel's worth of symbols, in a different order on every reel.
    private func fill(_ reel: Int, seed: Int) -> [HuntItem] {
        let step = [5, 7, 11][reel % 3]
        return (0..<Self.slots).map { pool[(($0 * step + reel * 4 + seed) % pool.count + pool.count) % pool.count] }
    }

    // MARK: - Every frame

    /// Called once, off the main thread, when the machine is on screen.
    var onFirstPicture: (@Sendable () -> Void)?

    func renderer(_ renderer: any SCNSceneRenderer, updateAtTime time: TimeInterval) { update(at: time) }

    func renderer(_ renderer: any SCNSceneRenderer, didRenderScene scene: SCNScene, atTime time: TimeInterval) {
        guard let told = onFirstPicture else { return }
        onFirstPicture = nil
        told()
    }

    func update(at time: Double) {
        lock.lock()
        let state = state, strips = strips
        lock.unlock()
        let t = state.spunAt.map { time - $0 } ?? 1000

        for (i, drum) in drums.enumerated() {
            let reel = state.reels[i], stop = Self.stops[i]
            let position = state.spunAt == nil || state.calm ? reel.to : Self.turn(reel, t, stop)
            drum.simdEulerAngles = SIMD3(Float(position / Double(Self.slots) * 2 * .pi), 0, 0)
            // What a camera would catch: the faster, the more it smears.
            let speed = state.calm || t >= stop || t < 0 ? 0 : (Self.turn(reel, t + 0.008, stop) - Self.turn(reel, t - 0.008, stop)) / 0.016
            let picture = speed > 9 ? strips[i].smear : speed > 2.5 ? strips[i].soft : strips[i].sharp
            if let material = drum.geometry?.firstMaterial, (material.diffuse.contents as AnyObject?) !== picture {
                material.diffuse.contents = picture
            }
        }

        lever.simdEulerAngles = SIMD3(Float(-0.16 + 1.42 * pull(state, time)), 0, 0)

        let landed = state.won && t > Self.stops[2], spinning = t >= 0 && t < Self.stops[2]
        for (i, bulb) in bulbs.enumerated() {
            let on: Bool
            if state.calm { on = true }
            else if landed { on = t > Self.stops[2] + 2.4 || (Int(t * 7) + i) % 2 == 0 }
            else if spinning { on = (i - Int(t * 16)) % 4 == 0 || (i - Int(t * 16)) % 4 == -1 }
            else { on = (i + Int(time * 2.2)) % 3 != 0 }
            bulb.glass.emission.intensity = on ? 1.0 : 0.10
            bulb.glow.transparency = on ? 0.85 : 0
        }
        payLamp.emission.intensity = landed ? 0.75 + 0.25 * sin(time * 9) : 0.12
        sign.emission.intensity = spinning ? 0.56 + 0.10 * sin(time * 31) : 0.62
    }

    /// Up to speed, steady, then stopped dead by its brake with a small
    /// kick back: how a mechanical reel really moves.
    private static func turn(_ reel: Reel, _ t: Double, _ stop: Double) -> Double {
        guard t > 0 else { return reel.from }
        let way = reel.to - reel.from
        guard t < stop else {
            let s = t - stop
            return reel.to + 0.20 * sin(s * 30) * exp(-s * 11)
        }
        let ramp = 0.22, area = stop - ramp / 2
        let covered = t < ramp ? t * t / (2 * ramp) : t - ramp / 2
        return reel.from + way * covered / area
    }

    private func pull(_ state: State, _ time: Double) -> Double {
        if let held = state.held { return held }
        let w = time - state.workedAt
        if w >= 0, w < 1.7, !state.calm {
            return w < 0.16 ? w / 0.16 : cos((w - 0.16) * 11) * exp(-(w - 0.16) * 5)
        }
        let s = time - state.letGoAt
        if s >= 0, s < 1.6 { return state.letGoFrom * cos(s * 11) * exp(-s * 5) }
        guard state.inviting, !state.calm else { return 0 }
        // Now and then it twitches: "pull me".
        let beat = time.truncatingRemainder(dividingBy: 2.6)
        return beat < 0.7 ? 0.13 * sin(beat / 0.7 * .pi) : 0
    }

    // MARK: - Building it

    private func build() {
        let root = scene.rootNode
        scene.lightingEnvironment.contents = Self.studio()
        scene.lightingEnvironment.intensity = 1.35

        let enamel = Self.paint(finish.enamel), trim = finish.brass ? Self.metal(0xF0C36A, 0.16) : Self.metal(0xF1F3F5, 0.09)
        let black = Self.paint(0x0D0D10), front = Self.front

        // The case: a deep shell behind a thick front with a window in it.
        let outline = Self.outline(inset: 0)
        let shell = CGMutablePath(); shell.addPath(outline); shell.addPath(Self.outline(inset: 0.16))
        root.addChildNode(Self.solid(shell, depth: 2.3, chamfer: 0.05, enamel, z: front - 0.18 - 1.15))
        let face = CGMutablePath(); face.addPath(outline)
        face.addPath(Self.panel(-1.27, 1.33, 2.54, 1.36, 0.06))
        face.addPath(Self.panel(-0.62, 0.50, 1.24, 0.42, 0.10))
        root.addChildNode(Self.solid(face, depth: 0.2, chamfer: 0.07, enamel, z: front - 0.1))
        let back = SCNNode(geometry: SCNBox(width: 3.0, height: 2.7, length: 0.02, chamferRadius: 0))
        back.geometry?.materials = [black]
        back.simdPosition = SIMD3(0, 1.62, front - 2.2)
        inside.append(back)
        root.addChildNode(back)

        // Feet and plinth.
        root.addChildNode(Self.box(3.62, 0.24, 2.75, 0.05, black, SIMD3(0, 0.12, front - 1.2)))
        root.addChildNode(Self.box(3.46, 0.07, 2.62, 0.03, trim, SIMD3(0, 0.27, front - 1.2)))

        // Trim: the window's bezel, the bars between the reels, speed lines.
        let bezel = CGMutablePath()
        bezel.addPath(Self.panel(-1.43, 1.17, 2.86, 1.68, 0.17)); bezel.addPath(Self.panel(-1.25, 1.35, 2.50, 1.32, 0.05))
        root.addChildNode(Self.solid(bezel, depth: 0.2, chamfer: 0.075, trim, z: front + 0.05))
        let liner = CGMutablePath()
        liner.addPath(Self.panel(-1.40, 1.20, 2.80, 1.62, 0.05)); liner.addPath(Self.panel(-1.255, 1.345, 2.51, 1.33, 0.04))
        root.addChildNode(Self.solid(liner, depth: 0.5, chamfer: 0, black, z: front - 0.27))
        // A pinstripe, a finger's width in from the edge.
        let stripe = CGMutablePath()
        stripe.addPath(Self.outline(inset: 0.092)); stripe.addPath(Self.outline(inset: 0.116))
        root.addChildNode(Self.solid(stripe, depth: 0.012, chamfer: 0, Self.paint(finish.stripe), z: front + 0.004))
        for x in [-0.42, 0.42] as [Float] { root.addChildNode(Self.box(0.055, 1.36, 0.1, 0.02, trim, SIMD3(x, 2.01, front - 0.06))) }
        for (i, y) in [0.96, 0.88, 0.80, 0.72, 0.64, 0.56].enumerated() {
            for side in [-1, 1] as [Float] {
                let long = Float(0.74 - Double(i) * 0.03)
                let bar = SCNNode(geometry: SCNCapsule(capRadius: 0.019, height: CGFloat(long)))
                bar.geometry?.materials = [trim]
                bar.simdEulerAngles = SIMD3(0, 0, .pi / 2)
                bar.simdPosition = SIMD3(side * (0.80 + long / 2), Float(y), front + 0.012)
                root.addChildNode(bar)
            }
        }

        // The payout cup.
        let mouth = CGMutablePath()
        mouth.addPath(Self.panel(-0.70, 0.42, 1.40, 0.58, 0.16)); mouth.addPath(Self.panel(-0.58, 0.53, 1.16, 0.36, 0.09))
        root.addChildNode(Self.solid(mouth, depth: 0.14, chamfer: 0.055, trim, z: front + 0.03))
        let dark = CGMutablePath()
        dark.addPath(Self.panel(-0.66, 0.46, 1.32, 0.50, 0.12)); dark.addPath(Self.panel(-0.585, 0.525, 1.17, 0.37, 0.09))
        root.addChildNode(Self.solid(dark, depth: 0.45, chamfer: 0, black, z: front - 0.25))
        root.addChildNode(Self.box(1.3, 0.5, 0.02, 0, black, SIMD3(0, 0.71, front - 0.46)))
        // Its bowl, bulging out toward you: a wall and a floor.
        func half(_ r: CGFloat, _ squash: CGFloat) -> CGPath {
            let p = CGMutablePath()
            for i in 0...40 {
                let a = CGFloat(i) / 40 * .pi, at = CGPoint(x: r * cos(a), y: r * squash * pow(sin(a), 0.8))
                i == 0 ? p.move(to: at) : p.addLine(to: at)
            }
            p.closeSubpath()
            return p
        }
        let wall = CGMutablePath(); wall.addPath(half(0.66, 0.60)); wall.addPath(half(0.60, 0.57))
        for (path, tall, paint, y) in [(wall as CGPath, 0.17, trim, 0.545), (half(0.62, 0.58), 0.03, black, 0.485)] as [(CGPath, CGFloat, SCNMaterial, Float)] {
            let part = Self.solid(path, depth: tall, chamfer: tall > 0.1 ? 0.02 : 0, paint, z: 0)
            part.simdEulerAngles = SIMD3(.pi / 2, 0, 0)
            part.geometry.map { ($0 as? SCNShape)?.chamferMode = .both }
            part.simdPosition = SIMD3(0, y, front + 0.06)
            root.addChildNode(part)
        }

        reels(root)
        signboard(root, trim)
        arm(root, trim)
        lights(root)
    }

    private func reels(_ root: SCNNode) {
        for i in 0..<3 {
            let drum = SCNNode(geometry: Self.drum(width: 0.80, radius: Self.radius))
            let paper = SCNMaterial()
            paper.lightingModel = .physicallyBased
            paper.diffuse.contents = strips[i].sharp
            paper.diffuse.mipFilter = .linear
            paper.diffuse.wrapT = .repeat
            paper.diffuse.maxAnisotropy = 8
            paper.roughness.contents = 0.62
            paper.metalness.contents = 0.0
            drum.geometry?.materials = [paper]
            drum.simdPosition = SIMD3(Float(i - 1) * 0.84, 2.01, Self.front - 0.14 - Self.radius)
            root.addChildNode(drum)
            drums.append(drum)
            inside.append(drum)
        }
        // The case keeps the light off the reels at the top and the edges.
        let shade = Self.sheet(2.54, 1.36, Self.shade(), .alpha, SIMD3(0, 2.01, Self.front - 0.105), order: 1)
        root.addChildNode(shade)
        inside.append(shade)
        // The pay line and its lamps.
        payLamp.lightingModel = .physicallyBased
        payLamp.diffuse.contents = HuntArt.rgb(0x5A0B12)
        payLamp.emission.contents = HuntArt.rgb(0xFF2A33)
        payLamp.roughness.contents = 0.2
        for side in [-1, 1] as [Float] {
            let arrow = CGMutablePath()
            arrow.move(to: CGPoint(x: -0.06, y: -0.075)); arrow.addLine(to: CGPoint(x: 0.075, y: 0)); arrow.addLine(to: CGPoint(x: -0.06, y: 0.075)); arrow.closeSubpath()
            let node = Self.solid(arrow, depth: 0.05, chamfer: 0.015, payLamp, z: Self.front + 0.17)
            node.simdPosition.x = side * -1.34
            node.simdPosition.y = 2.01
            if side > 0 { node.simdEulerAngles = SIMD3(0, 0, 0) } else { node.simdEulerAngles = SIMD3(0, 0, .pi) }
            root.addChildNode(node)
        }
        let line = SCNMaterial()
        line.lightingModel = .constant
        line.diffuse.contents = HuntArt.rgb(0xC5202E)
        line.transparency = 0.55
        let hair = SCNNode(geometry: SCNPlane(width: 2.5, height: 0.012))
        hair.geometry?.materials = [line]
        hair.simdPosition = SIMD3(0, 2.01, Self.front - 0.09)
        hair.renderingOrder = 2
        root.addChildNode(hair)
        inside.append(hair)
        // Glass: only ever seen by what it reflects.
        let glass = Self.sheet(2.52, 1.34, Self.glare(), .add, SIMD3(0, 2.01, Self.front + 0.02), order: 3)
        root.addChildNode(glass)
        inside.append(glass)
    }

    private func signboard(_ root: SCNNode, _ trim: SCNMaterial) {
        let front = Self.front
        let ring = CGMutablePath(); ring.addPath(Self.arch(1.24, 0)); ring.addPath(Self.arch(1.24, 0.17))
        root.addChildNode(Self.solid(ring, depth: 0.14, chamfer: 0.05, trim, z: front + 0.04))

        sign.lightingModel = .physicallyBased
        let picture = Self.lettering(finish.sign)
        sign.diffuse.contents = picture
        sign.emission.contents = picture
        sign.roughness.contents = 0.12
        sign.metalness.contents = 0.0
        sign.clearCoat.contents = 1.0
        let box = Self.arch(1.24, 0.15).boundingBoxOfPath
        let board = SCNNode(geometry: SCNPlane(width: box.width, height: box.height))
        sign.transparencyMode = .aOne
        board.geometry?.materials = [sign]
        board.simdPosition = SIMD3(Float(box.midX), Float(box.midY), front + 0.03)
        root.addChildNode(board)

        // Bulbs all the way round the ring, each in its own little socket.
        let glow = Self.halo()
        for at in Self.points(on: Self.arch(1.24, 0.085), count: 30) {
            let glass = SCNMaterial()
            glass.lightingModel = .physicallyBased
            glass.diffuse.contents = HuntArt.rgb(0xFFE7B8)
            glass.emission.contents = HuntArt.rgb(0xFFD07A)
            glass.roughness.contents = 0.15
            let bulb = SCNNode(geometry: SCNSphere(radius: 0.043))
            bulb.geometry?.materials = [glass]
            bulb.simdPosition = SIMD3(Float(at.x), Float(at.y), front + 0.125)
            root.addChildNode(bulb)
            let halo = Self.sheet(0.30, 0.30, glow, .alpha, SIMD3(Float(at.x), Float(at.y), front + 0.114), order: 4)
            root.addChildNode(halo)
            bulbs.append((glass, halo.geometry!.firstMaterial!))
        }
    }

    private func arm(_ root: SCNNode, _ trim: SCNMaterial) {
        let hub = SIMD3<Float>(1.66, 1.62, 0.42)
        func disc(_ r: CGFloat, _ h: CGFloat, _ x: Float) {
            let node = SCNNode(geometry: SCNCylinder(radius: r, height: h))
            (node.geometry as? SCNCylinder)?.radialSegmentCount = 64
            node.geometry?.materials = [trim]
            node.simdEulerAngles = SIMD3(0, 0, .pi / 2)
            node.simdPosition = hub + SIMD3(x, 0, 0)
            root.addChildNode(node)
        }
        disc(0.34, 0.07, 0.03); disc(0.24, 0.12, 0.10); disc(0.15, 0.22, 0.20)
        lever.simdPosition = hub + SIMD3(0.24, 0, 0)
        root.addChildNode(lever)
        let rod = SCNNode(geometry: SCNCone(topRadius: 0.045, bottomRadius: 0.075, height: 1.72))
        rod.geometry?.materials = [trim]
        rod.simdPosition = SIMD3(0, 0.86, 0)
        lever.addChildNode(rod)
        let collar = SCNNode(geometry: SCNCylinder(radius: 0.085, height: 0.07))
        collar.geometry?.materials = [trim]
        collar.simdPosition = SIMD3(0, 1.66, 0)
        lever.addChildNode(collar)
        let ball = SCNNode(geometry: SCNSphere(radius: 0.225))
        (ball.geometry as? SCNSphere)?.segmentCount = 64
        ball.geometry?.materials = [Self.paint(0xB4101C)]
        ball.simdPosition = SIMD3(0, 1.88, 0)
        lever.addChildNode(ball)
    }

    private func lights(_ root: SCNNode) {
        let key = SCNLight()
        key.type = .directional
        key.intensity = 720
        key.color = HuntArt.rgb(0xFFF1DC)
        key.castsShadow = true
        key.shadowMapSize = CGSize(width: 2048, height: 2048)
        key.shadowSampleCount = 16
        key.shadowRadius = 7
        key.shadowColor = HuntArt.rgb(0x000000, 0.55)
        key.orthographicScale = 4.2
        key.zNear = 1; key.zFar = 24
        let lamp = SCNNode()
        lamp.light = key
        lamp.simdPosition = SIMD3(-3.4, 8.2, 8.5)
        lamp.simdLook(at: SIMD3(0, 1.8, 0))
        root.addChildNode(lamp)

        // A lamp close by, so the enamel shades off across the front.
        let near = SCNLight()
        near.type = .omni
        near.intensity = 70
        near.color = HuntArt.rgb(0xFFE2BC)
        near.attenuationStartDistance = 1.5
        near.attenuationEndDistance = 6.5
        near.attenuationFalloffExponent = 1.4
        let bulb = SCNNode()
        bulb.light = near
        bulb.simdPosition = SIMD3(-2.6, 4.6, 3.6)
        root.addChildNode(bulb)

        // It stands on something.
        root.addChildNode({
            let floor = Self.sheet(4.3, 3.7, Self.shadow(), .alpha, SIMD3(0.02, 0.0, Self.front - 1.1), order: -1)
            floor.simdEulerAngles = SIMD3(-.pi / 2, 0, 0)
            return floor
        }())

        let lens = SCNCamera()
        lens.fieldOfView = 24
        lens.projectionDirection = .horizontal
        lens.zNear = 1; lens.zFar = 40
        camera.camera = lens
        camera.simdPosition = SIMD3(1.05, 3.55, 11.4)
        camera.simdLook(at: SIMD3(0.12, 2.12, 0))
        root.addChildNode(camera)
    }

    // MARK: - Shapes

    /// The front's outline: straight sides, soft shoulders, an arched crown.
    private static func outline(inset d: CGFloat) -> CGPath {
        let w = 1.66 - d, p = CGMutablePath()
        p.move(to: CGPoint(x: -w, y: 0.24 + d))
        p.addLine(to: CGPoint(x: -w, y: 2.88))
        p.addQuadCurve(to: CGPoint(x: -w + 0.24, y: 3.12 - d * 0.6), control: CGPoint(x: -w, y: 3.12 - d * 0.6))
        p.addCurve(to: CGPoint(x: 0, y: 4.22 - d), control1: CGPoint(x: -1.30 + d, y: 3.86 - d), control2: CGPoint(x: -0.72, y: 4.22 - d))
        p.addCurve(to: CGPoint(x: w - 0.24, y: 3.12 - d * 0.6), control1: CGPoint(x: 0.72, y: 4.22 - d), control2: CGPoint(x: 1.30 - d, y: 3.86 - d))
        p.addQuadCurve(to: CGPoint(x: w, y: 2.88), control: CGPoint(x: w, y: 3.12 - d * 0.6))
        p.addLine(to: CGPoint(x: w, y: 0.24 + d))
        p.closeSubpath()
        return p
    }

    /// The sign: a low arch inside the crown.
    private static func arch(_ w: CGFloat, _ d: CGFloat) -> CGPath {
        let w = w - d, bottom = 3.02 + d, side = 3.20, top = 4.04 - d, p = CGMutablePath()
        p.move(to: CGPoint(x: -w + 0.08, y: bottom))
        p.addQuadCurve(to: CGPoint(x: -w, y: bottom + 0.08), control: CGPoint(x: -w, y: bottom))
        p.addLine(to: CGPoint(x: -w, y: max(side, bottom + 0.09)))
        p.addCurve(to: CGPoint(x: 0, y: top), control1: CGPoint(x: -w + 0.10, y: top - 0.22), control2: CGPoint(x: -w * 0.58, y: top))
        p.addCurve(to: CGPoint(x: w, y: max(side, bottom + 0.09)), control1: CGPoint(x: w * 0.58, y: top), control2: CGPoint(x: w - 0.10, y: top - 0.22))
        p.addLine(to: CGPoint(x: w, y: bottom + 0.08))
        p.addQuadCurve(to: CGPoint(x: w - 0.08, y: bottom), control: CGPoint(x: w, y: bottom))
        p.closeSubpath()
        return p
    }

    private static func panel(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> CGPath {
        CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: r, cornerHeight: r, transform: nil)
    }

    private static func solid(_ path: CGPath, depth: CGFloat, chamfer: CGFloat, _ material: SCNMaterial, z: Float) -> SCNNode {
        #if canImport(UIKit)
        let bezier = UIBezierPath(cgPath: path)
        bezier.usesEvenOddFillRule = true
        #else
        let bezier = NSBezierPath(cgPath: path)
        bezier.windingRule = .evenOdd
        #endif
        bezier.flatness = 0.003
        let shape = SCNShape(path: bezier, extrusionDepth: depth)
        shape.chamferRadius = chamfer
        shape.chamferMode = .front
        // A rounded edge, not a bevel: it is where metal catches the light.
        #if canImport(UIKit)
        let edge = UIBezierPath()
        #else
        let edge = NSBezierPath()
        #endif
        edge.move(to: CGPoint(x: 0, y: 1))
        for i in 1...8 {
            let a = Double(i) / 8 * .pi / 2, at = CGPoint(x: sin(a), y: cos(a))
            #if canImport(UIKit)
            edge.addLine(to: at)
            #else
            edge.line(to: at)
            #endif
        }
        shape.chamferProfile = edge
        shape.materials = [material]
        let node = SCNNode(geometry: shape)
        node.simdPosition = SIMD3(0, 0, z)
        return node
    }

    private static func box(_ w: CGFloat, _ h: CGFloat, _ l: CGFloat, _ r: CGFloat, _ material: SCNMaterial, _ at: SIMD3<Float>) -> SCNNode {
        let box = SCNBox(width: w, height: h, length: l, chamferRadius: r)
        box.chamferSegmentCount = 5
        box.materials = [material]
        let node = SCNNode(geometry: box)
        node.simdPosition = at
        return node
    }

    /// A flat picture: shade, glare, glow. Never lit, never casts a shadow.
    private static func sheet(_ w: CGFloat, _ h: CGFloat, _ image: CGImage, _ blend: SCNBlendMode, _ at: SIMD3<Float>, order: Int) -> SCNNode {
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = image
        material.blendMode = blend
        material.writesToDepthBuffer = false
        let node = SCNNode(geometry: SCNPlane(width: w, height: h))
        node.geometry?.materials = [material]
        node.simdPosition = at
        node.renderingOrder = order
        node.castsShadow = false
        return node
    }

    /// A drum lying on its side, its picture running once round it.
    private static func drum(width: Float, radius: Float) -> SCNGeometry {
        let n = 144
        var points: [SCNVector3] = [], normals: [SCNVector3] = [], uv: [CGPoint] = [], faces: [Int32] = []
        for i in 0...n {
            let f = Double(i) / Double(n), a = f * 2 * .pi, y = sin(a), z = cos(a)
            for side in [-0.5, 0.5] {
                points.append(SCNVector3(Double(width) * side, y * Double(radius), z * Double(radius)))
                normals.append(SCNVector3(0, y, z))
                uv.append(CGPoint(x: side + 0.5, y: 1 - f))
            }
            if i < n {
                let b = Int32(i * 2)
                faces += [b, b + 1, b + 2, b + 1, b + 3, b + 2]
            }
        }
        return SCNGeometry(sources: [SCNGeometrySource(vertices: points), SCNGeometrySource(normals: normals), SCNGeometrySource(textureCoordinates: uv)],
                           elements: [SCNGeometryElement(indices: faces, primitiveType: .triangles)])
    }

    private static func points(on path: CGPath, count: Int) -> [CGPoint] {
        var line: [CGPoint] = [], here = CGPoint.zero, start = CGPoint.zero
        path.applyWithBlock { e in
            let p = e.pointee.points
            func add(_ f: (CGFloat) -> CGPoint) { for i in 1...24 { line.append(f(CGFloat(i) / 24)) } }
            let a = here
            switch e.pointee.type {
            case .moveToPoint: here = p[0]; start = here; line.append(here)
            case .addLineToPoint: let b = p[0]; add { CGPoint(x: a.x + (b.x - a.x) * $0, y: a.y + (b.y - a.y) * $0) }; here = b
            case .addQuadCurveToPoint:
                let c = p[0], b = p[1]
                add { t in let s = 1 - t; return CGPoint(x: s * s * a.x + 2 * s * t * c.x + t * t * b.x, y: s * s * a.y + 2 * s * t * c.y + t * t * b.y) }; here = b
            case .addCurveToPoint:
                let c = p[0], d = p[1], b = p[2]
                add { t in
                    let s = 1 - t, k0 = s * s * s, k1 = 3 * s * s * t, k2 = 3 * s * t * t, k3 = t * t * t
                    return CGPoint(x: k0 * a.x + k1 * c.x + k2 * d.x + k3 * b.x, y: k0 * a.y + k1 * c.y + k2 * d.y + k3 * b.y)
                }; here = b
            case .closeSubpath: let b = start; add { CGPoint(x: a.x + (b.x - a.x) * $0, y: a.y + (b.y - a.y) * $0) }; here = b
            @unknown default: break
            }
        }
        var along: [CGFloat] = [0]
        for i in 1..<line.count { along.append(along[i - 1] + hypot(line[i].x - line[i - 1].x, line[i].y - line[i - 1].y)) }
        let total = along.last ?? 1
        return (0..<count).map { k in
            let want = total * CGFloat(k) / CGFloat(count)
            let i = along.firstIndex { $0 >= want } ?? 0
            return line[i]
        }
    }

    // MARK: - Materials

    /// Baked enamel under a clear coat.
    private static func paint(_ hex: UInt32) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = HuntArt.rgb(hex)
        m.metalness.contents = 0.0
        m.roughness.contents = 0.34
        m.clearCoat.contents = 1.0
        m.clearCoatRoughness.contents = 0.04
        return m
    }

    private static func metal(_ hex: UInt32, _ roughness: Double) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = HuntArt.rgb(hex)
        m.metalness.contents = 1.0
        m.roughness.contents = roughness
        return m
    }

    // MARK: - Pictures

    private static func picture(_ w: Int, _ h: Int, _ draw: (CGContext, CGFloat, CGFloat) -> Void) -> CGImage {
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        // y runs down, like everything else that draws here.
        c.translateBy(x: 0, y: CGFloat(h)); c.scaleBy(x: 1, y: -1)
        draw(c, CGFloat(w), CGFloat(h))
        return c.makeImage()!
    }

    private static func gradient(_ stops: [(CGFloat, CGColor)]) -> CGGradient {
        CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: stops.map(\.1) as CFArray, locations: stops.map(\.0))!
    }

    /// One reel's paper strip, and the same strip as the eye sees it moving:
    /// squeezed to a few rows, so that stretching it back smears it.
    private static func strip(_ symbols: [HuntItem]) -> Strip {
        let wide = 320, cell = 262
        let sharp = picture(wide, cell * slots) { c, w, h in
            c.setFillColor(HuntArt.rgb(0xF6EFDD)); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
            // Paper darkens a little toward the rims.
            c.drawLinearGradient(gradient([(0, HuntArt.rgb(0xB99B66, 0.34)), (0.10, HuntArt.rgb(0xB99B66, 0)), (0.90, HuntArt.rgb(0xB99B66, 0)), (1, HuntArt.rgb(0xB99B66, 0.34))]),
                                 start: .zero, end: CGPoint(x: w, y: 0), options: [])
            for i in 0..<slots {
                let size: CGFloat = 214
                // Slot 0 sits on the seam (v = 0), centred on it. The drum
                // turns downward, so the next slot is the one ABOVE.
                let y = CGFloat(i) * CGFloat(cell), symbol = symbols[(slots - i) % slots]
                for wrap in [0, h] where i == 0 || wrap == 0 {
                    HuntArt.draw(symbol, in: c, rect: CGRect(x: (w - size) / 2, y: y + wrap - size / 2, width: size, height: size))
                }
                c.setFillColor(HuntArt.rgb(0x2A1A16, 0.16))
                c.fill(CGRect(x: 0, y: y + CGFloat(cell) / 2 - 1.5, width: w, height: 3))
            }
        }
        func squeezed(_ rows: Int) -> CGImage {
            let c = CGContext(data: nil, width: wide / 2, height: rows * slots, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.interpolationQuality = .high
            c.draw(sharp, in: CGRect(x: 0, y: 0, width: wide / 2, height: rows * slots))
            return c.makeImage()!
        }
        return Strip(sharp: sharp, soft: squeezed(20), smear: squeezed(4))
    }

    /// A photographer's studio, wrapped round the machine: dark, with a big
    /// soft light overhead, a tall one on the left and a strip on the right.
    /// It is what the chrome has to reflect.
    private static func studio() -> CGImage {
        picture(1024, 512) { c, w, h in
            c.drawLinearGradient(gradient([(0, HuntArt.rgb(0xB4B8BF)), (0.30, HuntArt.rgb(0x7B7F88)), (0.47, HuntArt.rgb(0x4A4C55)), (0.52, HuntArt.rgb(0x1E1D22)), (0.60, HuntArt.rgb(0x3B3735)), (1, HuntArt.rgb(0x8A8078))]),
                                 start: .zero, end: CGPoint(x: 0, y: h), options: [])
            func light(_ x: CGFloat, _ y: CGFloat, _ lw: CGFloat, _ lh: CGFloat, _ colour: UInt32, soft: CGFloat) {
                c.saveGState()
                c.setShadow(offset: .zero, blur: soft, color: HuntArt.rgb(colour))
                c.setFillColor(HuntArt.rgb(colour))
                c.addPath(CGPath(roundedRect: CGRect(x: x * w, y: y * h, width: lw * w, height: lh * h), cornerWidth: 8, cornerHeight: 8, transform: nil))
                c.fillPath()
                c.restoreGState()
            }
            for x in stride(from: 0.0, to: 1.0, by: 0.25) { light(x + 0.03, 0.05, 0.19, 0.13, 0xFFFFFF, soft: 24) }
            light(0.08, 0.24, 0.07, 0.30, 0xFFF4E2, soft: 14)
            light(0.40, 0.22, 0.035, 0.34, 0xE8F1FF, soft: 10)
            light(0.60, 0.26, 0.10, 0.20, 0xFFFFFF, soft: 18)
            light(0.86, 0.22, 0.03, 0.32, 0xFFE9D0, soft: 10)
        }
    }

    /// Darkness gathering behind the bezel.
    private static func shade() -> CGImage {
        picture(320, 172) { c, w, h in
            c.drawLinearGradient(gradient([(0, HuntArt.rgb(0x120805, 0.80)), (0.13, HuntArt.rgb(0x120805, 0.40)), (0.32, HuntArt.rgb(0x120805, 0.06)), (0.72, HuntArt.rgb(0x120805, 0.04)), (0.90, HuntArt.rgb(0x120805, 0.32)), (1, HuntArt.rgb(0x120805, 0.62))]),
                                 start: .zero, end: CGPoint(x: 0, y: h), options: [])
            c.drawLinearGradient(gradient([(0, HuntArt.rgb(0x120805, 0.45)), (0.05, HuntArt.rgb(0x120805, 0)), (0.95, HuntArt.rgb(0x120805, 0)), (1, HuntArt.rgb(0x120805, 0.45))]),
                                 start: .zero, end: CGPoint(x: w, y: 0), options: [])
        }
    }

    /// A window across the room, faint in the glass.
    private static func glare() -> CGImage {
        picture(512, 272) { c, w, h in
            c.setFillColor(HuntArt.rgb(0x000000)); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
            for (x, wide, bright) in [(0.10, 0.20, 0.13), (0.33, 0.045, 0.08)] as [(CGFloat, CGFloat, CGFloat)] {
                c.saveGState()
                let p = CGMutablePath()
                p.move(to: CGPoint(x: (x + 0.17) * w, y: 0)); p.addLine(to: CGPoint(x: (x + wide + 0.17) * w, y: 0))
                p.addLine(to: CGPoint(x: (x + wide - 0.02) * w, y: h)); p.addLine(to: CGPoint(x: (x - 0.02) * w, y: h)); p.closeSubpath()
                c.addPath(p); c.clip()
                c.drawLinearGradient(gradient([(0, CGColor(gray: bright * 1.3, alpha: 1)), (0.65, CGColor(gray: bright * 0.3, alpha: 1)), (1, CGColor(gray: 0, alpha: 1))]),
                                     start: .zero, end: CGPoint(x: 0, y: h), options: [])
                c.restoreGState()
            }
        }
    }

    private static func halo() -> CGImage {
        picture(96, 96) { c, w, h in
            // See-through, not black: the screen behind shows round the crown.
            c.drawRadialGradient(gradient([(0, HuntArt.rgb(0xFFD27A, 0.80)), (0.25, HuntArt.rgb(0xFFB74A, 0.42)), (0.6, HuntArt.rgb(0xFFA12E, 0.10)), (1, HuntArt.rgb(0xFFA12E, 0))]),
                                 startCenter: CGPoint(x: w / 2, y: h / 2), startRadius: 0, endCenter: CGPoint(x: w / 2, y: h / 2), endRadius: w / 2, options: [])
        }
    }

    private static func shadow() -> CGImage {
        picture(300, 210) { c, w, h in
            c.translateBy(x: w / 2, y: h / 2); c.scaleBy(x: 1, y: h / w)
            c.drawRadialGradient(gradient([(0, HuntArt.rgb(0x000000, 0.80)), (0.52, HuntArt.rgb(0x000000, 0.62)), (0.78, HuntArt.rgb(0x000000, 0.18)), (1, HuntArt.rgb(0x000000, 0))]),
                                 startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: w / 2, options: [])
        }
    }

    /// Milk glass lit from behind, painted with the name.
    private static func lettering(_ colour: UInt32) -> CGImage {
        let shape = arch(1.24, 0.15), box = shape.boundingBoxOfPath, scale: CGFloat = 420
        return picture(Int(box.width * scale), Int(box.height * scale)) { c, w, h in
            var fit = CGAffineTransform(a: scale, b: 0, c: 0, d: -scale, tx: -box.minX * scale, ty: box.maxY * scale)
            c.addPath(shape.copy(using: &fit)!); c.clip()
            c.setFillColor(HuntArt.rgb(0xE9C98A)); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
            c.drawRadialGradient(gradient([(0, HuntArt.rgb(0xFFF3D2)), (0.55, HuntArt.rgb(0xFBDFA6)), (1, HuntArt.rgb(0xD9A95A))]),
                                 startCenter: CGPoint(x: w / 2, y: h * 0.62), startRadius: 0, endCenter: CGPoint(x: w / 2, y: h * 0.62), endRadius: w * 0.58, options: [])
            // Rays behind the name, as on an old fairground sign.
            for i in stride(from: 0, to: 24, by: 2) {
                let a = CGFloat(i) / 24 * 2 * .pi, b = CGFloat(i + 1) / 24 * 2 * .pi, m = CGPoint(x: w / 2, y: h * 0.62)
                c.move(to: m); c.addLine(to: CGPoint(x: m.x + cos(a) * w, y: m.y + sin(a) * w)); c.addLine(to: CGPoint(x: m.x + cos(b) * w, y: m.y + sin(b) * w)); c.closePath()
            }
            c.setFillColor(HuntArt.rgb(colour, 0.13)); c.fillPath()

            let font = CTFontCreateWithName("Futura-CondensedExtraBold" as CFString, h * 0.525, nil)
            let letters = Array("WAKEOUT")
            var glyphs: [(CGPath, CGFloat)] = [], x: CGFloat = 0
            for ch in letters {
                var code = Array(String(ch).utf16), glyph: [CGGlyph] = [0]
                CTFontGetGlyphsForCharacters(font, &code, &glyph, 1)
                var advance = CGSize.zero
                CTFontGetAdvancesForGlyphs(font, .horizontal, &glyph, &advance, 1)
                if let path = CTFontCreatePathForGlyph(font, glyph[0], nil) { glyphs.append((path, x)) }
                x += advance.width + h * 0.028
            }
            let total = x - h * 0.028, all = CGMutablePath()
            for (path, at) in glyphs {
                all.addPath(path, transform: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: (w - total) / 2 + at, ty: h * 0.80))
            }
            c.setLineJoin(.round)
            c.saveGState()
            c.translateBy(x: h * 0.014, y: h * 0.020)
            c.addPath(all); c.setStrokeColor(HuntArt.rgb(0x2A1108)); c.setFillColor(HuntArt.rgb(0x2A1108)); c.setLineWidth(h * 0.042); c.drawPath(using: .fillStroke)
            c.restoreGState()
            c.addPath(all); c.setStrokeColor(HuntArt.rgb(0x2A1108)); c.setLineWidth(h * 0.042); c.strokePath()
            c.addPath(all); c.setFillColor(HuntArt.rgb(colour)); c.fillPath()
            c.saveGState()
            c.addPath(all); c.clip()
            c.drawLinearGradient(gradient([(0, HuntArt.rgb(0xFFFFFF, 0.34)), (0.5, HuntArt.rgb(0xFFFFFF, 0.05)), (0.52, HuntArt.rgb(0x000000, 0)), (1, HuntArt.rgb(0x000000, 0.22))]),
                                 start: CGPoint(x: 0, y: h * 0.24), end: CGPoint(x: 0, y: h * 0.86), options: [])
            c.restoreGState()
        }
    }
}

extension SlotMachineScene.Finish {
    /// One coat of real-looking enamel per look: the theme's colour as a
    /// paint shop would mix it, not as a screen would light it.
    init(_ season: Season) {
        switch season {
        case .classic:      self.init(enamel: 0x9E1140, sign: 0xB3122F)
        case .lunarNewYear: self.init(enamel: 0x9C0D12, sign: 0xA80F14, stripe: 0xF2C14E, brass: true)
        case .newYear:      self.init(enamel: 0x111116, sign: 0x8E1020, stripe: 0xE8B84A, brass: true)
        case .valentines:   self.init(enamel: 0xC23A5E, sign: 0xB3122F, stripe: 0xFFE3E6)
        case .easter:       self.init(enamel: 0x5FAF93, sign: 0xC0466F, stripe: 0xFFF1D6)
        case .halloween:    self.init(enamel: 0x24102F, sign: 0xC84A0A, stripe: 0xE8751A)
        case .christmas:    self.init(enamel: 0x0B4A2C, sign: 0xB01020, stripe: 0xF0D9A0, brass: true)
        case .winter:       self.init(enamel: 0x1F4E7D, sign: 0x1C4A80, stripe: 0xE3EEF7)
        case .spring:       self.init(enamel: 0x4F8A4C, sign: 0xB8406A, stripe: 0xFBE8C8)
        case .summer:       self.init(enamel: 0x0B7F8C, sign: 0xD0561A, stripe: 0xFFE2A0)
        case .autumn:       self.init(enamel: 0x7C3310, sign: 0x9A3A0C, stripe: 0xF0B45A, brass: true)
        }
    }
}
