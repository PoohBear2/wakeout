import SwiftUI

/// The challenge screen, silhouette-guided (Detection v4).
///
/// The user faces the camera head-on and fits their body into a dotted
/// silhouette of the top pushup position. Holding it briefly arms the counter
/// (no GO button); the silhouette then always shows the NEXT position to
/// reach — bottom, then top — and flips the instant a position is hit. One
/// full top → bottom → top cycle is one rep.
///
/// The app stays PORTRAIT-locked and the on-screen camera preview is not
/// rotated (only the detector's video-data connection is turned 180° so the
/// pose model sees the user upright). ALL of the UI — silhouette, counter,
/// elbow status, close, emergency exit — is *drawn* rotated 90° on one
/// landscape canvas, so it
/// reads as landscape when the phone is propped on its side (top of the
/// phone to the LEFT). The silhouette stands upright in that frame, and the
/// HUD corners are its corners.
///
/// On the real alarm (`showsClose: false`) there is no close and no reset — the
/// only ways out are finishing the reps or the delayed emergency exit.
///
/// Free workout (`isFreeWorkout: true`, from the alarm list's workout
/// button): no target — the counter just counts up, a Finish button appears
/// after the first rep, and progress is kept if the app is backgrounded.
struct PushupChallengeView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var detector = PushupDetector()

    var targetReps: Int = 10
    var difficulty: Difficulty = .standard
    var exercise: Exercise = .pushup
    /// When false, there's no close button (used for a real alarm).
    var showsClose: Bool = true
    /// Called when the target is reached.
    var onFinished: (() -> Void)?
    /// Called with the session's form report (M12) just before `onFinished`,
    /// and on an emergency exit if at least one rep was measured.
    var onFormReport: ((FormReport) -> Void)?
    /// If set, a delayed "I can't do this right now" exit appears (breaks streak).
    var onEmergencyExit: (() -> Void)?
    /// Open-ended practice session: no rep target, user decides when to stop.
    var isFreeWorkout: Bool = false
    /// Free workout ended via Finish (or close) — called with the rep count,
    /// after the form report has been delivered.
    var onFreeWorkoutFinished: ((Int) -> Void)?

    /// Effectively unreachable target so the detector never "finishes" a
    /// free workout on its own.
    private static let openEndedTarget = 10_000
    @State private var freeWorkoutEnded = false

    /// Seconds before the emergency exit appears.
    private let emergencyAppearsAfter: TimeInterval = 60
    @State private var showEmergency = false
    @State private var confirmingEmergency = false
    /// Brief green flash of the silhouette whenever a position is reached.
    @State private var hitFlash = false

    var body: some View {
        ZStack {
            if let session = detector.session {
                CameraPreview(session: session)
                    .ignoresSafeArea()
            } else {
                Color.black.ignoresSafeArea()
            }

            // ALL UI — silhouette included — is simply DRAWN rotated 90° on
            // top of the untouched portrait screen: a landscape-sized canvas
            // (screen height × screen width) turned onto its side. The camera
            // preview is not affected in any way.
            GeometryReader { proxy in
                hud
                    .frame(width: proxy.size.height, height: proxy.size.width)
                    .rotationEffect(.degrees(90))
                    .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
            }
            .ignoresSafeArea()
        }
        .onAppear {
            detector.configure(targetReps: isFreeWorkout ? Self.openEndedTarget : targetReps,
                               difficulty: difficulty, exercise: exercise)
            detector.start()
        }
        .onDisappear {
            detector.stop()
        }
        // Delayed emergency exit. A `.task` (not `asyncAfter`) so SwiftUI
        // cancels it if the view goes away before the delay elapses.
        .task {
            guard onEmergencyExit != nil, !showEmergency else { return }
            try? await Task.sleep(for: .seconds(emergencyAppearsAfter))
            guard !Task.isCancelled, !detector.isFinished else { return }
            withAnimation { showEmergency = true }
        }
        // The target flipped because a position was reached — flash green
        // briefly. Restarts (cancelling the previous flash) on every flip.
        .task(id: detector.silhouette) {
            guard detector.isTracking else { return }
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
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                detector.start()
            } else if phase == .background {
                detector.stop()
                // Alarm: backgrounding forfeits progress (no cheating).
                // Free workout: keep the reps — nothing to cheat.
                if !detector.isFinished && !isFreeWorkout { detector.reset() }
            }
        }
    }

    // MARK: - Pieces

    /// Everything on screen, laid out on one landscape canvas: the silhouette
    /// standing upright in the center, close top-left, rep counter top-center,
    /// elbow status bottom-center, and the emergency exit in the bottom-right
    /// corner. Each piece is anchored to its own edge, so nothing overlaps.
    private var hud: some View {
        ZStack {
            // Legibility gradient for the HUD's top and bottom edges.
            LinearGradient(
                colors: [.black.opacity(0.6), .clear, .black.opacity(0.7)],
                startPoint: .top,
                endPoint: .bottom
            )

            // The dotted silhouette — always showing the next position to
            // reach. Green while locked in during alignment, and flashing
            // green each time a position is hit. It stands upright in the
            // landscape frame, and the corners of the HUD (e.g. the
            // emergency exit at bottom-right) are relative to it.
            PushupSilhouetteView(
                pose: detector.silhouette,
                highlighted: detector.isAligned || hitFlash
            )

            ZStack {
                if showsClose {
                    Button {
                        // Free workout: never throw away counted reps —
                        // closing with reps done saves them like Finish.
                        if isFreeWorkout { finishFreeWorkout() } else { dismiss() }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.headline)
                            .padding(12)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity,
                           alignment: .topLeading)
                }

                counter
                    .frame(maxWidth: .infinity, maxHeight: .infinity,
                           alignment: .top)

                elbowIndicator
                    .frame(maxWidth: .infinity, maxHeight: .infinity,
                           alignment: .bottom)

                emergencyButton
                    .frame(maxWidth: .infinity, maxHeight: .infinity,
                           alignment: .bottomTrailing)

                finishButton
                    .frame(maxWidth: .infinity, maxHeight: .infinity,
                           alignment: .bottomTrailing)
            }
            .padding(20)

            // Camera access denied: respect the choice — explain in context
            // why the camera is needed, offer a user-initiated route to
            // Settings, and (on a real alarm) a way to silence the alarm
            // without the camera so the user is never trapped.
            if detector.cameraDenied {
                cameraDeniedOverlay
            }

            if confirmingEmergency {
                emergencyConfirmOverlay
            }
        }
        .animation(.easeInOut(duration: 0.15), value: confirmingEmergency)
    }

    /// Shown instead of the challenge when camera access is denied or
    /// restricted. Nothing here happens automatically: opening Settings and
    /// silencing the alarm are both explicit user choices.
    private var cameraDeniedOverlay: some View {
        // Light-purple card with a dark-purple border: pops unmistakably
        // against the dark camera/black backdrop, so dark ink for the text.
        let cardFill = Color(red: 0.93, green: 0.90, blue: 1.00)
        let cardBorder = Color(red: 0.30, green: 0.24, blue: 0.66)
        let ink = Color(red: 0.20, green: 0.15, blue: 0.45)
        return VStack(spacing: 14) {
            Image(systemName: "camera.fill")
                .font(.system(size: 40))
                .foregroundStyle(cardBorder)

            Text(L("Camera needed to count pushups"))
                .font(.title3.weight(.bold))
                .foregroundStyle(ink)
                .multilineTextAlignment(.center)

            Text(L("The camera counts your reps to turn off the alarm. Everything stays on your phone. Nothing is recorded."))
                .font(.subheadline)
                .foregroundStyle(ink.opacity(0.75))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 8)

            Button {
                PermissionsChecker.openSettings()
            } label: {
                Text(L("Open Settings"))
                    .font(.headline)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(Theme.gradient,
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)

            if !showsClose, let onEmergencyExit {
                Button {
                    onEmergencyExit()
                } label: {
                    Text(L("Turn off alarm (counts as missed)"))
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(ink.opacity(0.85))
                        .padding(.vertical, 10)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(24)
        .frame(maxWidth: 480)   // a readable column, not a full-width sheet
        .background(cardFill,
                    in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(cardBorder, lineWidth: 2)
        )
        .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
        .padding(.horizontal, 24)
    }

    @ViewBuilder
    private var emergencyButton: some View {
        if showEmergency, onEmergencyExit != nil {
            Button { confirmingEmergency = true } label: {
                Text(L("I can’t do this right now"))
                    .font(.footnote.weight(.semibold))
                    .lineLimit(1)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule())
                    .foregroundStyle(.white)
            }
            .transition(.opacity)
        }
    }

    /// Landscape replacement for the system confirmation dialog (which always
    /// renders in the portrait interface): drawn inside the rotated HUD, so
    /// it reads the same way as everything else on the screen.
    private var emergencyConfirmOverlay: some View {
        ZStack {
            Color.black.opacity(0.55)
                .onTapGesture { confirmingEmergency = false }

            VStack(spacing: 12) {
                Text(L("Skip this alarm?"))
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)

                Text(L("You can turn the alarm off without finishing, but it will break your streak and count as missed."))
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.85))
                    .multilineTextAlignment(.center)

                HStack(spacing: 12) {
                    Button { confirmingEmergency = false } label: {
                        Text(L("Keep going"))
                            .font(.headline)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(.white.opacity(0.15), in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Button {
                        confirmingEmergency = false
                        deliverFormReport()
                        onEmergencyExit?()
                    } label: {
                        Text(L("Skip (breaks streak)"))
                            .font(.headline)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(Color.red.opacity(0.9), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.top, 4)
            }
            .padding(24)
            .frame(maxWidth: 460)
            .background(.black.opacity(0.9),
                        in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        .transition(.opacity)
    }

    /// Free workout: ends the session once at least one rep is counted.
    @ViewBuilder
    private var finishButton: some View {
        if isFreeWorkout, detector.repCount > 0 {
            Button { finishFreeWorkout() } label: {
                Label(L("Finish"), systemImage: "checkmark")
                    .font(.headline)
                    .lineLimit(1)
                    .padding(.horizontal, 20).padding(.vertical, 12)
                    .background(Theme.gradient, in: Capsule())
                    .foregroundStyle(.white)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .transition(.opacity)
        }
    }

    /// End a free workout: hand the coach the form report, then report the
    /// rep count. With no reps, just close.
    private func finishFreeWorkout() {
        guard !freeWorkoutEnded else { return }
        freeWorkoutEnded = true
        let reps = detector.repCount
        guard reps > 0 else { dismiss(); return }
        detector.stop()
        deliverFormReport()
        onFreeWorkoutFinished?(reps)
    }

    /// Rep counter — a single line ("3 / 20"), top-center of the HUD. In a
    /// free workout there's no target, so it's just the count.
    private var counter: some View {
        Text(isFreeWorkout ? "\(detector.repCount)"
                           : "\(detector.repCount) / \(detector.targetReps)")
            .font(.system(size: 64, weight: .heavy))
            .monospacedDigit()
            .tracking(-1)
            .lineLimit(1)
            .foregroundStyle(.white)
            .shadow(radius: 8)
    }

    /// Always-visible elbow status: green when both elbows are tracked, red
    /// when they're not. Informational only — mid-rep dropouts are tolerated
    /// (only the two endpoint positions are judged; see `PushupDetector`),
    /// but the user should be able to see at a glance whether they're framed.
    /// Phone movement takes priority: while the phone moves nothing counts.
    private var elbowIndicator: some View {
        let ok = detector.phoneSteady && detector.elbowsVisible
        return HStack(spacing: 8) {
            Image(systemName: !detector.phoneSteady ? "iphone.radiowaves.left.and.right"
                  : ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
            Text(!detector.phoneSteady ? L("Keep the phone still")
                 : ok ? L("Elbows in view") : L("Show both elbows"))
        }
        .font(.headline)
        .foregroundStyle(.white)
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(
            Capsule().fill(ok ? Color.green.opacity(0.85) : Color.red.opacity(0.9))
        )
        .shadow(radius: 6)
        .animation(.easeInOut(duration: 0.15), value: ok)
        .animation(.easeInOut(duration: 0.15), value: detector.phoneSteady)
    }

    /// Analyze whatever reps were measured and hand the report up.
    private func deliverFormReport() {
        guard let onFormReport,
              let report = FormAnalyzer.analyze(reps: detector.repForms) else { return }
        onFormReport(report)
    }
}

#Preview {
    PushupChallengeView()
}
