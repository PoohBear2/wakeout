import QuartzCore
import SceneKit
import SwiftUI

/// The slot machine on screen: a live 3D one-armed bandit (see
/// `SlotMachineScene`) in the colours of the current look. Pull the lever
/// (or tap the machine) and the reels stop one after another on the item.
struct SlotMachineView: View {
    /// What the current spin lands on; nil before the first pull.
    let item: HuntItem?
    /// When the current spin began; nil = not spinning yet.
    let spunAt: Date?
    let pool: [HuntItem]
    let season: Season
    let canPull: Bool
    let onPull: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var machine = Machine()
    @State private var fired = false

    /// When each reel stops, seconds after the pull.
    static let stops = SlotMachineScene.stops
    static var spinTime: Double { stops[2] + 0.25 }
    /// Width over height of the picture; the machine fills nearly all of it.
    static let aspect = 0.9375

    var body: some View {
        GeometryReader { room in
            ZStack {
                // A photograph of it stands in until the real one has been
                // drawn, so there is never an empty space to look at.
                if !machine.onScreen {
                    Image("SlotStill/\(season.rawValue)").resizable()
                }
                MachineStage(machine: machine)
            }
                .contentShape(Rectangle())
                .gesture(lever(travel: room.size.height * 0.34))
        }
        .aspectRatio(Self.aspect, contentMode: .fit)
        .onAppear(perform: follow)
        .task { await machine.build(pool: pool, season: season) }
        .onChange(of: spunAt) { follow() }
        .onChange(of: canPull) { follow() }
        .onChange(of: reduceMotion) { follow() }
        // The button below pulls it and the text says what it landed on;
        // VoiceOver needn't hear either twice.
        .accessibilityHidden(true)
    }

    private func follow() {
        machine.wanted = .init(item: item, spunAt: spunAt, inviting: canPull, calm: reduceMotion)
    }

    /// Pull it down far enough, or just tap.
    private func lever(travel: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { drag in
                guard canPull, !fired, drag.translation.height > 6 else { return }
                let pull = min(1, max(0, drag.translation.height / travel))
                machine.scene?.hold(pull, at: CACurrentMediaTime())
                if pull > 0.85 { release() }
            }
            .onEnded { drag in
                machine.scene?.hold(nil, at: CACurrentMediaTime())
                if canPull, !fired, abs(drag.translation.height) < 10, abs(drag.translation.width) < 10 { onPull() }
                fired = false
            }
    }

    private func release() {
        fired = true
        onPull()
        machine.scene?.hold(nil, at: CACurrentMediaTime())
    }
}

/// Owns the scene. It is modelled and its strips are printed off the main
/// thread, so opening the screen never stutters.
@MainActor private final class Machine: ObservableObject {
    struct Wanted: Equatable {
        var item: HuntItem?
        var spunAt: Date?
        var inviting = false, calm = false
    }

    @Published private(set) var scene: SlotMachineScene?
    @Published private(set) var onScreen = false
    /// What the screen asks for. It may ask before the scene exists (a quick
    /// pull, or a hunt picked up again), so it is kept and caught up with.
    var wanted = Wanted() { didSet { if wanted != oldValue { follow() } } }
    private var spun: Date?

    func build(pool: [HuntItem], season: Season) async {
        guard scene == nil else { return }
        let made = await Task.detached(priority: .userInitiated) {
            SlotMachineScene(pool: pool, finish: .init(season))
        }.value
        made.onFirstPicture = { [weak self] in
            Task { @MainActor in
                self?.onScreen = true
                #if DEBUG
                DebugHooks.log("🎰 machine on screen, showing \(self?.wanted.item?.rawValue ?? "-")")
                #endif
            }
        }
        scene = made
        follow()
        #if DEBUG
        DebugHooks.log("🎰 machine built")
        #endif
    }

    private func follow() {
        guard let scene else { return }
        scene.set(inviting: wanted.inviting, calm: wanted.calm)
        guard let spunAt = wanted.spunAt, let item = wanted.item, spun != spunAt else { return }
        spun = spunAt
        // Joined late, it is simply that far into the spin (or past it).
        scene.spin(to: item, at: CACurrentMediaTime() - Date().timeIntervalSince(spunAt))
    }
}

private struct MachineStage: UIViewRepresentable {
    @ObservedObject var machine: Machine

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView(frame: .zero)
        view.backgroundColor = .clear
        view.isOpaque = false
        view.antialiasingMode = .multisampling4X
        view.preferredFramesPerSecond = 60
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        guard let machine = machine.scene, view.scene !== machine.scene else { return }
        view.scene = machine.scene
        view.pointOfView = machine.camera
        view.delegate = machine
        // The reels are turned by the clock, not by SceneKit's own
        // animations, so it has to be told to keep drawing.
        view.rendersContinuously = true
        view.isPlaying = true
    }

    static func dismantleUIView(_ view: SCNView, coordinator: ()) {
        view.isPlaying = false
        view.rendersContinuously = false
        view.delegate = nil
        view.scene = nil
    }
}

/// An item as it is printed on the reels.
struct HuntIcon: View {
    let item: HuntItem
    var size: CGFloat = 44

    var body: some View {
        Canvas { context, canvas in
            context.withCGContext { HuntArt.draw(item, in: $0, rect: CGRect(origin: .zero, size: canvas)) }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The same on a square of reel paper, for dark or busy backgrounds.
struct HuntCard: View {
    let item: HuntItem
    var size: CGFloat = 56

    var body: some View {
        HuntIcon(item: item, size: size * 0.74)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous).fill(Color(hex: 0xF6EFDD)))
            .overlay(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous).strokeBorder(.black.opacity(0.14), lineWidth: 1))
            .shadow(color: .black.opacity(0.28), radius: size * 0.08, y: size * 0.04)
    }
}
