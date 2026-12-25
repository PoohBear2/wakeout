import SwiftUI

/// The challenge screen: the camera counts the alarm's exercise.
///
/// On iPhone the app stays PORTRAIT-locked and the camera preview is never
/// rotated. (On iPad the interface rotates freely; the preview and the
/// detection frames follow the horizon — see `HorizonLevelRotation`.)
/// What changes with the exercise is where the phone sits:
///
///   • Floor moves (pushups, plank, sit-ups) — phone propped on its side
///     (top to the LEFT). ALL of the HUD is *drawn* rotated 90° on one
///     landscape canvas, so it reads the right way up.
///   • Standing moves (squats, jacks, lunges, high knees, burpees) — phone
///     leaning upright; the HUD is drawn as-is.
///
/// Flow: a setup card shows the move and where to put the phone → the user
/// takes the start position and holds it a beat (no GO button) → the counter
/// runs. Pushups keep their fit-into dotted silhouette; every other move
/// shows a little guide figure that always demonstrates the NEXT position
/// and flashes green when it is hit.
///
/// On a real alarm (`showsClose: false`) there is no close and no reset — the
/// only ways out are finishing or the delayed emergency exit.
///
/// Practice (`isFreeWorkout: true`): no target — the counter just counts up,
/// a Finish button is always available, and progress is kept if the app is
/// backgrounded.
struct ExerciseChallengeView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var detector = ExerciseDetector()

    var exercise: Exercise = .pushup
    /// Reps, or seconds for a hold.
    var targetAmount: Int = 10
    var difficulty: Difficulty = .standard
    /// When false, there's no close button (used for a real alarm).
    var showsClose: Bool = true
    /// Called when the target is reached.
    var onFinished: (() -> Void)?
    /// Called with the session's form report just before `onFinished`, and
    /// on an emergency exit / Finish if anything was measured.
    var onFormReport: ((FormReport) -> Void)?
    /// If set, a delayed "Skip alarm" exit appears.
    var onEmergencyExit: (() -> Void)?
    /// Open-ended practice session: no target, the user decides when to stop.
    var isFreeWorkout: Bool = false
    /// Practice: the first rep (or the first seconds of a hold) just counted.
    var onFreeWorkoutFirstRep: (() -> Void)?
    /// Practice ended via Finish — called with the amount done (reps or
    /// seconds), after the form report has been delivered.
    var onFreeWorkoutFinished: ((Int) -> Void)?

    @State private var freeWorkoutEnded = false
    @State private var firstRepReported = false

    @State private var showEmergency = false
    @State private var confirmingEmergency = false
    /// Brief green flash whenever a position is reached.
    @State private var hitFlash = false
    /// The skeleton's colour answers one question: "am I in the picture?"
    /// White until every body part this exercise needs is in frame, green
    /// from then on — whether or not the user is in position yet (the
    /// status pill says what to do next). Back to white the moment a
    /// needed part leaves the frame.
    private var seesEnough: Bool {
        let s = detector.state
        guard detector.phoneSteady, s.bodyVisible else { return false }
        switch s.cue {
        case .showWholeBody, .showFeet, .showArms, .roomOverhead, .comeCloser, .phoneMoving:
            return false
        default:
            return true
        }
    }

    /// The how-to card is open (info button). Hidden unless asked for.
    @State private var showGuide = false

    /// Floor move on a PHONE: the HUD is drawn turned onto its side (see
    /// above). An iPad's interface rotates by itself, so there the HUD is
    /// always drawn as-is, whichever way the iPad is propped.
    private var landscape: Bool { exercise.placement == .landscape && !Layout.isPad }
    private var isHold: Bool { exercise.kind == .hold }

    var body: some View {
        ZStack {
            // Round the picture, and until there is one: the exercise's
            // colour, dimmed, instead of a dead black screen.
            Color.black.ignoresSafeArea()
            LinearGradient(colors: [exercise.tint.opacity(0.55), .black],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()

            // The picture is never turned, so it is laid out on the screen
            // as it is: below the banner section, which for a phone on its
            // side runs along the screen's right edge.
            if landscape {
                HStack(spacing: 0) {
                    picture(alignment: .bottom)
                    Color.clear.frame(width: BannerSection<EmptyView, EmptyView>.height)
                }
                .ignoresSafeArea()
            } else {
                VStack(spacing: 0) {
                    Color.clear.frame(height: BannerSection<EmptyView, EmptyView>.height)
                    picture(alignment: .top)
                }
                .ignoresSafeArea(edges: .bottom)
            }

            oriented { hud }
        }
        .onAppear {
            detector.configure(exercise: exercise,
                               amount: isFreeWorkout ? ChallengeSetup.openEndedTarget : targetAmount,
                               difficulty: difficulty)
            detector.start()
        }
        .onDisappear {
            detector.stop()
        }
        // Delayed emergency exit. A `.task` (not `asyncAfter`) so SwiftUI
        // cancels it if the view goes away before the delay elapses.
        .task {
            guard onEmergencyExit != nil, !showEmergency else { return }
            try? await Task.sleep(for: .seconds(ChallengeSetup.skipAppearsAfter))
            guard !Task.isCancelled, !detector.isFinished else { return }
            withAnimation { showEmergency = true }
        }
        // The target flipped because a position was reached — flash green
        // briefly. Restarts (cancelling the previous flash) on every flip.
        .task(id: flashKey) {
            guard detector.state.isTracking else { return }
            hitFlash = true
            try? await Task.sleep(for: .seconds(0.35))
            guard !Task.isCancelled else { return }
            hitFlash = false
        }
        .onChange(of: detector.isFinished) { _, finished in
            if finished {
                deliverFormReport()
                onFinished?()
            }
        }
        .onChange(of: detector.amountDoneForFirstRep) { _, done in
            if isFreeWorkout, done, !firstRepReported {
                firstRepReported = true
                onFreeWorkoutFirstRep?()
            }
        }
        .onAppActivity { active in
            if active {
                detector.start()
            } else {
                detector.stop()
                // Alarm: backgrounding forfeits progress (no cheating).
                // Practice: keep it — nothing to cheat.
                if !detector.isFinished && !isFreeWorkout { detector.reset() }
            }
        }
    }

    /// What changes when a position is hit: the target for reps, the count
    /// for knee drives.
    private var flashKey: String {
        "\(detector.state.target == .peak ? 1 : 0)-\(detector.state.count)"
    }

    /// Draw `content` in the frame the user is looking at: a landscape
    /// canvas turned onto its side for floor moves, the plain portrait
    /// screen for standing ones.
    @ViewBuilder
    private func oriented<Content: View>(@ViewBuilder _ content: @escaping () -> Content) -> some View {
        if landscape {
            GeometryReader { proxy in
                // proxy.size is the FULL screen (safe area ignored below), so
                // the rotated canvas spans the phone's entire length and width.
                content()
                    .frame(width: proxy.size.height, height: proxy.size.width)
                    .rotationEffect(.degrees(90))
                    .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
            }
            .ignoresSafeArea()
        } else {
            content()
        }
    }

    /// The whole camera picture, with what the pose model sees drawn on it:
    /// green once it has locked on to the user.
    private func picture(alignment: Alignment) -> some View {
        // On its side a phone is so wide and low that filling it would cut
        // the person in half: there the whole picture shows, from the banner
        // to the bottom, with the count beside it.
        CameraPicture(shape: detector.pictureShape, alignment: alignment, fills: !Layout.isPad && !landscape) {
            ZStack {
                if let session = detector.session {
                    CameraPreview(session: session)
                } else {
                    Color.white.opacity(0.06)
                }
                SkeletonOverlay(feed: detector.skeleton, sideways: landscape,
                                color: seesEnough ? Color(red: 0.35, green: 0.95, blue: 0.55) : .white)
            }
        }
    }

    // MARK: - HUD

    private var hud: some View {
        ZStack {
            VStack(spacing: 0) {
                BannerSection {
                    // Practice: no close — Finish is the only way out, and
                    // it's always there (nothing done just closes).
                    if showsClose, !isFreeWorkout {
                        CloseChallengeButton { dismiss() }
                            .padding(.leading, landscape ? 40 : 0)   // clear of the phone's own top
                    }
                } trailing: {
                    guideButton.padding(.trailing, landscape ? 14 : 0)
                }
                stage
            }

            // Camera access denied: respect the choice — explain in context
            // why the camera is needed, offer a user-initiated route to
            // Settings, and (on a real alarm) a way to silence the alarm
            // without the camera so the user is never trapped.
            if detector.cameraDenied {
                CameraDeniedCard(
                    title: L("Camera needed to count your reps"),
                    message: L("The camera counts your reps to turn off the alarm. Everything stays on your phone. Nothing is recorded."),
                    onTurnOff: showsClose ? nil : onEmergencyExit,
                    onClose: showsClose ? { dismiss() } : nil)
            }

            if confirmingEmergency {
                SkipAlarmConfirm(onKeepGoing: { confirmingEmergency = false }) {
                    confirmingEmergency = false
                    deliverFormReport()
                    onEmergencyExit?()
                }
            }
        }
        .animation(.easeInOut(duration: 0.15), value: confirmingEmergency)
        .animation(.easeInOut(duration: 0.18), value: showGuide)
    }

    /// Everything below the banner section, over (or beside) the picture.
    private var stage: some View {
        ZStack {
            // The season's particles drift over the camera feed — faint,
            // never in the way.
            SeasonalBackdrop(subtle: true, transparent: true)
                .allowsHitTesting(false)

            if landscape {
                // The picture leaves a wide strip free on the left: count,
                // hint and buttons go there, and nothing covers the person.
                GeometryReader { area in
                    let picture = CameraPicture<EmptyView>.size(in: CGSize(width: area.size.height, height: area.size.width),
                                                                shape: detector.pictureShape)
                    HStack(spacing: 0) {
                        VStack(spacing: 14) {
                            Spacer(minLength: 0)
                            counter
                            statusPill
                            Spacer(minLength: 0)
                            waysOut
                        }
                        .padding(.leading, 44)      // clear of the status bar at the phone's top
                        .padding(.trailing, 12)
                        .padding(.vertical, 14)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        ZStack { guide }
                            .frame(width: picture.height)
                            .frame(maxHeight: .infinity)
                    }
                }
            } else {
                // Legibility gradient for the HUD's top and bottom edges.
                LinearGradient(
                    colors: [.black.opacity(0.45), .clear, .black.opacity(0.6)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea(edges: .bottom)
                .allowsHitTesting(false)

                guide

                ZStack {
                    counter
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    VStack(spacing: 10) {
                        statusPill
                        HStack { Spacer(); waysOut }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                }
                .padding(16)
            }
        }
    }

    private var waysOut: some View {
        HStack(spacing: 10) {
            if showEmergency, onEmergencyExit != nil {
                SkipAlarmButton { confirmingEmergency = true }
            }
            if isFreeWorkout { FinishPracticeButton { finishFreeWorkout() } }
        }
    }

    /// The centre of the screen: what to do.
    @ViewBuilder
    private var guide: some View {
        if exercise == .pushup {
            // The dotted silhouette — always showing the next position to
            // reach. Green while locked in during alignment, and flashing
            // green each time a position is hit.
            GeometryReader { area in
                // It grows and shrinks with the picture it lies on. (On its
                // side it is given exactly the picture's place.)
                let upright = CameraPicture<EmptyView>.size(in: area.size, shape: detector.pictureShape)
                PushupSilhouetteView(
                    pose: detector.state.target == .peak ? .bottom : .top,
                    highlighted: detector.state.aligning || hitFlash
                )
                .frame(width: landscape ? area.size.width : upright.width,
                       height: landscape ? area.size.height : upright.height)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        } else if showGuide {
            // Asked for with the info button; a tap anywhere on it (or the
            // button again) puts it away. Never shown unasked: the picture
            // of the user is the thing they need to see.
            setupCard
                .onTapGesture { showGuide = false }
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
        }
    }

    /// Shows / hides the how-to card. In the banner section, on the right
    /// (close is on the left).
    @ViewBuilder
    private var guideButton: some View {
        if exercise != .pushup {
            Button {
                showGuide.toggle()
            } label: {
                Image(systemName: "info")
                    .font(.headline.weight(.bold))
                    .frame(width: 20, height: 20)
                    .padding(12)
                    .background {
                        if showGuide {
                            Circle().fill(.white)
                        } else {
                            Circle().fill(.ultraThinMaterial)
                        }
                    }
                    .foregroundStyle(showGuide ? .black : .white)
            }
            .accessibilityLabel(L("How to do it"))
        }
    }

    /// Before the count starts: the move, where the phone goes, how to begin.
    private var setupCard: some View {
        let locked = detector.state.aligning
        return VStack(spacing: 12) {
            ExerciseFigure(exercise: exercise, progress: locked ? 0 : nil,
                           color: locked ? .green : .white, lineWidth: 4.5)
                .frame(width: landscape ? 110 : 150, height: landscape ? 110 : 150)
            Text(exercise.title)
                .font(.title2.weight(.heavy))
            VStack(spacing: 6) {
                Label(exercise.setupLine, systemImage: "iphone")
                Label(exercise.startLine, systemImage: "figure.stand")
            }
            .font(.subheadline.weight(.semibold))
            .multilineTextAlignment(.leading)
            .labelStyle(SetupLabelStyle())
            if isHold {
                Text(L("Need a break? Your time is kept."))
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.75))
                    .multilineTextAlignment(.center)
            }
        }
        .foregroundStyle(.white)
        .padding(landscape ? 16 : 22)
        .frame(maxWidth: landscape ? 430 : 330)
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .strokeBorder(locked ? Color.green : Color.white.opacity(0.18), lineWidth: locked ? 3 : 1)
        )
        .animation(.easeInOut(duration: 0.2), value: locked)
        .padding(.horizontal, 24)
    }

    // MARK: - Counter

    @ViewBuilder
    private var counter: some View {
        VStack(spacing: 6) {
            if isHold {
                holdClock
            } else {
                Text(isFreeWorkout ? "\(detector.state.count)"
                                   : "\(detector.state.count) / \(detector.targetAmount)")
                    .font(.system(size: 64, weight: .heavy))
                    .monospacedDigit()
                    .tracking(-1)
                    .lineLimit(1)
                    .contentTransition(.numericText())
                    .animation(.snappy(duration: 0.2), value: detector.state.count)
            }
            if exercise != .pushup {
                Text(exercise.title.uppercased())
                    .font(.caption.weight(.heavy))
                    .tracking(1.6)
                    .foregroundStyle(.white.opacity(0.85))
            }
        }
        .foregroundStyle(.white)
        .shadow(radius: 8)
    }

    /// The hold clock: time banked so far in a ring that fills toward the
    /// target. It pauses — never resets — when the user drops out.
    private var holdClock: some View {
        let held = detector.state.heldSeconds
        let fraction = isFreeWorkout ? 0 : min(1, held / Double(max(1, detector.targetAmount)))
        let running = detector.state.holding
        return ZStack {
            Circle()
                .stroke(.white.opacity(0.22), lineWidth: 9)
            Circle()
                .trim(from: 0, to: fraction)
                .stroke(running ? Color.green : Color.white.opacity(0.75),
                        style: StrokeStyle(lineWidth: 9, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.15), value: fraction)
            VStack(spacing: 0) {
                Text(Exercise.clockText(held))
                    .font(.system(size: 40, weight: .heavy))
                    .monospacedDigit()
                    .tracking(-1)
                if !isFreeWorkout {
                    Text("/ " + Exercise.clockText(Double(detector.targetAmount)))
                        .font(.caption.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.8))
                }
            }
        }
        .frame(width: 124, height: 124)
        .background(Circle().fill(.black.opacity(0.3)))
    }

    // MARK: - Status pill

    /// One short line: what the camera sees, or what to fix.
    private var status: (text: String, icon: String, tone: ChallengePill.Tone) {
        guard detector.phoneSteady else {
            return (L("Keep the phone still"), "iphone.radiowaves.left.and.right", .fix)
        }
        switch detector.state.cue {
        case .go:
            // Everything is in view: say what to do NEXT, in two or three
            // words, and flip the moment it is done.
            if isHold { return (L("Holding strong"), "checkmark.circle.fill", .good) }
            let out = detector.state.target == .peak
            switch exercise {
            case .pushup, .squat, .lunge, .plank:
                return out ? (L("Go down"), "arrow.down", .good) : (L("Go up"), "arrow.up", .good)
            case .jumpingJack:
                return out ? (L("Arms up, feet apart"), "arrow.up", .good)
                           : (L("Arms down, feet together"), "arrow.down", .good)
            case .highKnees:
                return (L("Knees up"), "arrow.up", .good)
            case .burpee:
                return out ? (L("Hands to the floor"), "arrow.down", .good) : (L("Stand up"), "arrow.up", .good)
            case .situp:
                return out ? (L("Sit up"), "arrow.up", .good) : (L("Lie back"), "arrow.down", .good)
            case .flight, .dance, .hunt:   // their own screens (`ChallengeRouter`)
                return (exercise.title, "checkmark.circle.fill", .good)
            }
        case .holdStart:
            return (L("Hold it there…"), "checkmark.circle.fill", .good)
        case .showWholeBody:
            return (L("Step back to fit in frame"), "arrow.up.left.and.arrow.down.right", .fix)
        case .showFeet:
            // (The feet themselves are never required; this is the legs
            // missing altogether — nothing below the hips in view.)
            return (L("Show your knees"), "figure.stand", .fix)
        case .comeCloser:
            return (L("Come a little closer"), "arrow.down.right.and.arrow.up.left", .fix)
        case .showArms:
            return (L("Show both elbows"), "exclamationmark.triangle.fill", .fix)
        case .roomOverhead:
            return (L("Step back: room for your arms"), "arrow.up.to.line", .fix)
        case .getInStart:
            return (exercise.startLine, "figure.stand", .wait)
        case .sideOn:
            return (L("Turn side-on to the phone"), "arrow.triangle.2.circlepath", .fix)
        case .raiseHips:
            return (L("Lift your hips"), "arrow.up", .nudge)
        case .lowerHips:
            return (L("Lower your hips"), "arrow.down", .nudge)
        case .straighten:
            return (L("Straighten your body"), "minus", .fix)
        case .resting:
            return (L("Paused. Jump back in anytime"), "pause.fill", .wait)
        case .phoneMoving:
            return (L("Keep the phone still"), "iphone.radiowaves.left.and.right", .fix)
        case .showFace, .keepMoving:       // the camera games' cues
            return (exercise.startLine, "figure.stand", .wait)
        }
    }

    private var statusPill: some View {
        let s = status
        return ChallengePill(text: s.text, icon: s.icon, tone: s.tone)
    }

    // MARK: - Practice

    /// End a practice session: hand the coach the form report, then report
    /// the amount done. With nothing done, just close.
    private func finishFreeWorkout() {
        guard !freeWorkoutEnded else { return }
        freeWorkoutEnded = true
        let amount = detector.amountDone
        guard amount > 0 else { dismiss(); return }
        detector.stop()
        deliverFormReport()
        onFreeWorkoutFinished?(amount)
    }

    /// Analyze whatever was measured and hand the report up.
    private func deliverFormReport() {
        guard let onFormReport,
              let report = FormCoach.analyze(exercise: exercise, reps: detector.repForms,
                                             hold: detector.holdForm) else { return }
        onFormReport(report)
    }
}

/// Icon in a fixed column so two wrapped lines of setup text line up.
private struct SetupLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            configuration.icon
                .frame(width: 20)
                .foregroundStyle(.white.opacity(0.8))
            configuration.title
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

extension ExerciseDetector {
    /// True once a practice session has really begun: the first rep, or the
    /// first three seconds of a hold. (Opening the camera and leaving costs
    /// nothing.)
    var amountDoneForFirstRep: Bool {
        exercise.kind == .hold ? state.heldSeconds >= 3 : state.count > 0
    }
}

#Preview("Squats") {
    ExerciseChallengeView(exercise: .squat, targetAmount: 12)
}

#Preview("Plank") {
    ExerciseChallengeView(exercise: .plank, targetAmount: 40)
}
