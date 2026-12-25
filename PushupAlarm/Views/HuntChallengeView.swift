import SwiftUI
import UIKit

/// The item hunt: pull the lever, the machine picks something in your home,
/// you get up and take one photo of it. The right thing turns the alarm
/// off; anything else and the alarm keeps ringing while you try again.
struct HuntChallengeView: View {
    let setup: ChallengeSetup

    private enum Phase: Equatable {
        case machine, spinning, landed
        case camera, checking
        /// The photo was looked at: right, wrong, or it couldn't be.
        case right, wrong, unsure
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var camera = HuntCamera()

    @State private var phase = Phase.machine
    @State private var item: HuntItem?
    @State private var spunAt: Date?
    @State private var spinsLeft = HuntStore.extraSpins
    @State private var photo: UIImage?
    /// The recogniser itself failed (not "wrong item"). Twice and the photo
    /// is taken on trust: a fault of ours must never hold anyone hostage.
    @State private var faults = 0
    @State private var showSkip = false
    @State private var confirmingSkip = false
    @State private var reported = false
    @State private var flash = false

    private let season = Season.current
    private let pool = HuntStore.available()
    /// Only a real alarm owes an item; practice is free to play.
    private var isAlarm: Bool { !setup.showsClose && !setup.isFreeWorkout }
    /// Where the banner sits on every challenge screen, and where it ends.
    private static let bannerTop: CGFloat = 22
    private static var belowBanner: CGFloat { bannerTop + WakeoutBanner.height + 10 }
    private var showsCamera: Bool { [.camera, .checking, .wrong, .unsure, .right].contains(phase) }

    var body: some View {
        ZStack {
            if showsCamera { finder } else { machine }

            WakeoutBanner(season: season)
                .padding(.top, Self.bannerTop)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            exits

            if camera.denied, showsCamera {
                CameraDeniedCard(
                    title: L("Camera needed to check your find"),
                    message: L("One photo turns off the alarm. It is checked on your phone, then thrown away."),
                    onTurnOff: isAlarm ? { HuntStore.setCurrent(nil); setup.onEmergencyExit?() } : nil,
                    onClose: isAlarm ? nil : { dismiss() })
            }
            if confirmingSkip {
                SkipAlarmConfirm(onKeepGoing: { confirmingSkip = false }) {
                    confirmingSkip = false
                    HuntStore.setCurrent(nil)
                    setup.onEmergencyExit?()
                }
            }
        }
        .animation(.easeInOut(duration: 0.25), value: phase)
        .animation(.easeInOut(duration: 0.15), value: confirmingSkip)
        .onAppear(perform: resume)
        .onDisappear { camera.stop() }
        .onChange(of: showsCamera) { _, on in on ? camera.start() : camera.stop() }
        .onAppActivity { active in
            guard showsCamera, phase != .right else { return }
            active ? camera.start() : camera.stop()
        }
        .task {
            guard setup.onEmergencyExit != nil, !showSkip else { return }
            try? await Task.sleep(for: .seconds(ChallengeSetup.skipAppearsAfter))
            guard !Task.isCancelled else { return }
            withAnimation { showSkip = true }
        }
        #if DEBUG
        .task { await autoplay() }
        #endif
    }

    // MARK: - The machine

    private var machine: some View {
        ZStack {
            LinearGradient(colors: season.backdropColors(dark: true), startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
            RadialGradient(colors: [season.accent.opacity(0.45), .clear], center: .center, startRadius: 10, endRadius: 460)
                .ignoresSafeArea()
            SeasonalBackdrop(season: season, subtle: true, transparent: true)

            VStack(spacing: 0) {
                Spacer(minLength: 0)
                // Wakey looks over the top of the machine.
                Mascot(mood: phase == .landed ? .cheer : phase == .spinning ? .look : .wave, size: 112, season: season)
                    .padding(.bottom, -52)
                SlotMachineView(item: item, spunAt: spunAt, pool: pool, season: season,
                                canPull: phase == .machine, onPull: spin)
                    .frame(maxWidth: 460)
                    // The picture has air round the machine; use it.
                    .padding(.horizontal, -14)
                    .layoutPriority(-1)
                Spacer(minLength: 12)
                prompt
                Spacer(minLength: 12)
                buttons
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 64)
            .readableColumn(Layout.narrowColumn)
            .fillsPad()
            .padding(.top, Self.belowBanner)
        }
    }

    private var prompt: some View {
        VStack(spacing: 4) {
            switch phase {
            case .landed:
                Text(L("Today, find"))
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.white.opacity(0.8))
                HStack(spacing: 12) {
                    if let item { HuntCard(item: item, size: 50) }
                    Text(item?.name ?? "")
                        .font(.system(size: 34, weight: .heavy, design: .rounded))
                }
            case .spinning:
                Text(L("Round and round…"))
                    .font(.title2.weight(.heavy))
            default:
                Text(L("What will it be?"))
                    .font(.title2.weight(.heavy))
                Text(L("Find it, take one photo, alarm off."))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.8))
            }
        }
        .foregroundStyle(.white)
        .multilineTextAlignment(.center)
        .lineLimit(2)
        .minimumScaleFactor(0.7)
        .frame(minHeight: 72)
        .transition(.opacity)
    }

    private var buttons: some View {
        VStack(spacing: 6) {
            if phase == .landed {
                Button { phase = .camera } label: { Label(L("Open the camera"), systemImage: "camera.fill") }
                    .buttonStyle(BubbleButtonStyle(season: season))
                spinAgain
            } else {
                Button(action: spin) { Text(L("Pull the lever")) }
                    .buttonStyle(BubbleButtonStyle(season: season))
                    .disabled(phase != .machine)
                    .opacity(phase == .machine ? 1 : 0.4)
                // Holds the second row's place, so nothing jumps.
                Text(" ").font(.subheadline.weight(.bold)).padding(.vertical, 8)
            }
        }
    }

    /// "I don't have that": another pull, a couple of times per alarm.
    @ViewBuilder private var spinAgain: some View {
        let free = !isAlarm
        Button {
            if !free { spinsLeft -= 1 }
            phase = .machine
            photo = nil
            DispatchQueue.main.async { spin() }
        } label: {
            Text(free ? L("Spin again") : L("Don't have one? Spin again (%d left)", spinsLeft))
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.white.opacity(0.9))
                .padding(.vertical, 8)
                .padding(.horizontal, 14)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(free || spinsLeft > 0 ? 1 : 0)
        .disabled(!free && spinsLeft <= 0)
    }

    private func spin() {
        guard phase == .machine else { return }
        item = HuntStore.draw()
        spunAt = Date()
        phase = .spinning
        let mine = spunAt
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        for (i, stop) in SlotMachineView.stops.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + stop) {
                guard spunAt == mine else { return }
                UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
                if i < 2 { RepSounds.shared.bottom() } else { RepSounds.shared.rep() }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + SlotMachineView.spinTime) {
            guard spunAt == mine, phase == .spinning else { return }
            phase = .landed
            remember()
        }
    }

    /// The app was closed mid-hunt: the same item is still owed.
    private func resume() {
        guard isAlarm, item == nil, let owed = HuntStore.current() else { return }
        item = owed.item
        spinsLeft = owed.spinsLeft
        spunAt = Date().addingTimeInterval(-60)
        phase = .landed
    }

    private func remember() {
        guard isAlarm, let item else { return }
        HuntStore.setCurrent(.init(item: item, spinsLeft: spinsLeft, at: Date()))
    }

    // MARK: - The camera

    private var finder: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let session = camera.session {
                CameraPreview(session: session).ignoresSafeArea()
            }
            if let photo, phase != .camera {
                Image(uiImage: photo)
                    .resizable()
                    .scaledToFill()
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                    .clipped()
                    .ignoresSafeArea()
            }
            Color.white.opacity(flash ? 0.85 : 0).ignoresSafeArea().allowsHitTesting(false)
            LinearGradient(colors: [.black.opacity(0.55), .clear, .clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
                .allowsHitTesting(false)

            VStack(spacing: 14) {
                HStack(spacing: 10) {
                    if let item { HuntCard(item: item, size: 40) }
                    Text(L("Find %@", item?.name ?? ""))
                        .font(.title2.weight(.heavy))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
                    .padding(.leading, 8).padding(.trailing, 20).padding(.vertical, 8)
                    .background(season.gradient, in: Capsule())
                    .overlay(Capsule().strokeBorder(.white.opacity(0.4), lineWidth: 1))
                    .shadow(radius: 8)
                    .padding(.horizontal, 56)
                Spacer()
                // Without a camera there is only the card that says so.
                if phase == .camera, !camera.denied { corners }
                Spacer()
                if !camera.denied { verdict }
                if phase == .camera, !camera.denied { controls } else if phase == .wrong || phase == .unsure { retry }
            }
            .padding(.top, Self.belowBanner)
            .padding(.bottom, 64)
        }
    }

    /// Where to put the thing.
    private var corners: some View {
        CornerMarks()
            .stroke(.white.opacity(0.9), style: StrokeStyle(lineWidth: 4, lineCap: .round))
            .aspectRatio(1, contentMode: .fit)
            .frame(maxWidth: 270)
            .shadow(radius: 4)
            .overlay {
                if camera.session == nil, !camera.denied, photo == nil {
                    ProgressView().tint(.white).controlSize(.large)
                }
            }
            .allowsHitTesting(false)
    }

    @ViewBuilder private var verdict: some View {
        switch phase {
        case .camera:
            ChallengePill(text: L("Fill the frame with it"), icon: "viewfinder", tone: .wait)
        case .checking:
            HStack(spacing: 10) {
                ProgressView().tint(.white)
                Text(L("Checking…")).font(.headline)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 18).padding(.vertical, 10)
            .background(.black.opacity(0.55), in: Capsule())
        case .right:
            VStack(spacing: 8) {
                Mascot(mood: .cheer, size: 150, season: season)
                ChallengePill(text: L("Found it!"), icon: "checkmark.circle.fill", tone: .good)
            }
        case .wrong:
            ChallengePill(text: L("That doesn't look like %@", item?.name ?? ""), icon: "xmark.circle.fill", tone: .fix)
        case .unsure:
            ChallengePill(text: L("That photo couldn't be checked. Take another."), icon: "exclamationmark.triangle.fill", tone: .nudge)
        default:
            EmptyView()
        }
    }

    private var controls: some View {
        VStack(spacing: 10) {
            HStack {
                Color.clear.frame(width: 56, height: 56)
                Spacer()
                Button(action: shoot) {
                    ZStack {
                        Circle().strokeBorder(.white, lineWidth: 5).frame(width: 82, height: 82)
                        Circle().fill(season.gradient).frame(width: 66, height: 66)
                    }
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("Take the photo"))
                Spacer()
                Button { camera.setTorch(!camera.torchOn) } label: {
                    Image(systemName: camera.torchOn ? "flashlight.on.fill" : "flashlight.off.fill")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(camera.torchOn ? .black : .white)
                        .frame(width: 56, height: 56)
                        .background(Circle().fill(camera.torchOn ? AnyShapeStyle(.white) : AnyShapeStyle(.ultraThinMaterial)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("Light"))
                .opacity(camera.hasTorch ? 1 : 0)
                .disabled(!camera.hasTorch)
            }
            .padding(.horizontal, 36)
            .frame(maxWidth: 460)
            spinAgain
        }
    }

    private var retry: some View {
        VStack(spacing: 6) {
            Button { photo = nil; phase = .camera } label: { Label(L("Try again"), systemImage: "camera.fill") }
                .buttonStyle(BubbleButtonStyle(season: season))
                .frame(maxWidth: 420)
            spinAgain
        }
        .padding(.horizontal, 24)
    }

    private func shoot() {
        guard phase == .camera, let item else { return }
        phase = .checking
        if !reduceMotion {
            flash = true
            withAnimation(.easeOut(duration: 0.35)) { flash = false }
        }
        Task {
            guard let shot = await camera.takePhoto(for: item) else { return settle(nil) }
            photo = UIImage(cgImage: shot.image, scale: 1, orientation: UIImage.Orientation(shot.orientation))
            #if DEBUG && targetEnvironment(simulator)
            // The Simulator's image classifier gives the same answer for
            // every picture ("night sky"), so there the test photo's file
            // name decides. The classifier itself is tested by HuntTests.
            if DebugHuntPhotos.isOn {
                try? await Task.sleep(for: .seconds(0.6))
                settle(ItemRecognizer.Verdict(found: DebugHuntPhotos.lastWasRight, strength: DebugHuntPhotos.lastWasRight ? 1 : 0))
                return
            }
            #endif
            let verdict = await Task.detached(priority: .userInitiated) {
                try? ItemRecognizer.look(at: shot.image, orientation: shot.orientation, for: item)
            }.value
            settle(verdict)
        }
    }

    private func settle(_ verdict: ItemRecognizer.Verdict?) {
        guard phase == .checking else { return }
        #if DEBUG
        DebugHooks.log("🎰 \(item?.rawValue ?? "-") verdict=\(verdict.map { "\($0.found) \(String(format: "%.2f", $0.strength))" } ?? "failed")")
        #endif
        if verdict == nil { faults += photo == nil ? 0 : 1 }
        if verdict?.found == true || faults >= 2 {
            phase = .right
            RepSounds.shared.rep()
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            HuntStore.setCurrent(nil)
            camera.setTorch(false)
            // A beat to enjoy it, then the alarm is off.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { win() }
        } else {
            phase = verdict == nil ? .unsure : .wrong
            UINotificationFeedbackGenerator().notificationOccurred(.error)
        }
    }

    private func win() {
        guard !reported else { return }
        reported = true
        if setup.isFreeWorkout {
            setup.onFreeWorkoutFirstRep?()
            setup.onFreeWorkoutFinished?(1)
        } else {
            setup.onFinished?()
        }
    }

    // MARK: - Ways out

    private var exits: some View {
        ZStack {
            if setup.showsClose || setup.isFreeWorkout {
                CloseChallengeButton { dismiss() }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            if showSkip, setup.onEmergencyExit != nil, phase != .right {
                SkipAlarmButton { confirmingSkip = true }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            }
        }
        .padding([.horizontal, .bottom], 16)
        .padding(.top, Self.bannerTop)
    }

    #if DEBUG
    private func autoplay() async {
        guard UserDefaults.standard.bool(forKey: "debugHuntAuto") else { return }
        try? await Task.sleep(for: .seconds(1.5))
        spin()
        try? await Task.sleep(for: .seconds(SlotMachineView.spinTime + 1.2))
        if phase == .landed { phase = .camera }
        for _ in 0..<6 where phase != .right {
            try? await Task.sleep(for: .seconds(1.5))
            if phase == .wrong || phase == .unsure { photo = nil; phase = .camera; try? await Task.sleep(for: .seconds(1)) }
            shoot()
        }
    }
    #endif
}

private struct CornerMarks: Shape {
    func path(in r: CGRect) -> Path {
        let arm = min(r.width, r.height) * 0.16
        return Path { p in
            for (x, y, dx, dy) in [(r.minX, r.minY, 1.0, 1.0), (r.maxX, r.minY, -1.0, 1.0),
                                   (r.minX, r.maxY, 1.0, -1.0), (r.maxX, r.maxY, -1.0, -1.0)] {
                p.move(to: CGPoint(x: x + arm * dx, y: y))
                p.addQuadCurve(to: CGPoint(x: x, y: y + arm * dy), control: CGPoint(x: x, y: y))
            }
        }
    }
}

private extension UIImage.Orientation {
    init(_ o: CGImagePropertyOrientation) {
        switch o {
        case .up: self = .up
        case .upMirrored: self = .upMirrored
        case .down: self = .down
        case .downMirrored: self = .downMirrored
        case .left: self = .left
        case .leftMirrored: self = .leftMirrored
        case .right: self = .right
        case .rightMirrored: self = .rightMirrored
        }
    }
}

#Preview {
    HuntChallengeView(setup: ChallengeSetup(exercise: .hunt, targetAmount: 1))
}
