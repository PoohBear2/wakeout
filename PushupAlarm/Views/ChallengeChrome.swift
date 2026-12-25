import SwiftUI
import Combine
import UIKit

// The parts every challenge screen shares, whatever it asks for: the ways
// OUT (close, skip, finish), the camera-is-off card, the status pill, and
// the lifecycle around the camera games. One copy, so a new kind of
// challenge can never ship without its exits.

/// Everything a challenge screen is told, and everything it reports back.
/// The same set for every exercise, game and hunt.
struct ChallengeSetup {
    var exercise: Exercise = .pushup
    /// Reps, points, or seconds for a hold / dance.
    var targetAmount: Int = 10
    var difficulty: Difficulty = .standard
    /// Dance mode's music (see `DanceTrack`).
    var song: String = DanceTrack.mixID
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
    /// Practice: it has really begun.
    var onFreeWorkoutFirstRep: (() -> Void)?
    /// Practice ended via Finish, with the amount done.
    var onFreeWorkoutFinished: ((Int) -> Void)?

    /// Effectively unreachable, so a practice session never "finishes" by
    /// itself.
    static let openEndedTarget = 100_000
    /// Seconds before "Skip alarm" appears.
    static let skipAppearsAfter: TimeInterval = 60
}

/// Picks the screen for a challenge. Alarms, practice and onboarding all go
/// through here.
struct ChallengeRouter: View {
    let setup: ChallengeSetup

    var body: some View {
        switch setup.exercise {
        case .flight:
            FlightChallengeView(setup: setup)
        case .dance:
            DanceChallengeView(setup: setup)
        case .hunt:
            HuntChallengeView(setup: setup)
        default:
            ExerciseChallengeView(
                exercise: setup.exercise, targetAmount: setup.targetAmount, difficulty: setup.difficulty,
                showsClose: setup.showsClose, onFinished: setup.onFinished, onFormReport: setup.onFormReport,
                onEmergencyExit: setup.onEmergencyExit, isFreeWorkout: setup.isFreeWorkout,
                onFreeWorkoutFirstRep: setup.onFreeWorkoutFirstRep, onFreeWorkoutFinished: setup.onFreeWorkoutFinished)
        }
    }
}

extension View {
    /// Called with `false` when the app goes to the background and `true`
    /// when it is in front again.
    ///
    /// Not `scenePhase`: a ringing alarm is hosted in a window of its own
    /// (`AlarmWindow`), and SwiftUI only updates the scene phase inside its
    /// own scenes. There it never changes, so leaving the app went unnoticed.
    func onAppActivity(_ action: @escaping (_ active: Bool) -> Void) -> some View {
        self
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in action(false) }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in action(true) }
    }
}

// MARK: - The banner

/// The app's logo and name, and nothing else, at the very top of EVERY
/// challenge screen the whole time it is up. A rule, not a decoration: a new
/// kind of challenge must show it too. Big enough to notice at arm's length,
/// small enough to leave the picture alone.
struct WakeoutBanner: View {
    var season: Season = .current

    /// What the banner takes up, for screens that lay out around it.
    static var height: CGFloat { Layout.isPad ? 92 : 62 }

    var body: some View {
        let h = Self.height, logo = h * 0.78
        HStack(spacing: h * 0.17) {
            Image("AppLogo")
                .resizable()
                .scaledToFit()
                .frame(width: logo, height: logo)
                .clipShape(RoundedRectangle(cornerRadius: logo * 0.28, style: .continuous))
            Wordmark(size: h * 0.62, season: season, sticker: false)
        }
        .padding(.leading, h * 0.2)
        .padding(.trailing, h * 0.32)
        .frame(height: h)
        // White with a dark edge, like the success screen's cards: it stands
        // out from any room, and any look's letters stand out from it.
        .background(Capsule().fill(.white))
        .overlay(Capsule().strokeBorder(MascotArt.ink, lineWidth: h * 0.045))
        .background(Capsule().fill(MascotArt.ink).offset(y: h * 0.055)
            .shadow(color: .black.opacity(0.35), radius: 8, y: 3))
        .fixedSize()
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Wakeout")
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("wakeout-banner")
    }
}

// MARK: - Ways out

struct CloseChallengeButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.headline)
                .padding(12)
                .background(.ultraThinMaterial, in: Circle())
        }
        .foregroundStyle(.white)
        .accessibilityLabel(L("Close"))
        .frame(height: WakeoutBanner.height)   // level with the banner
    }
}

struct SkipAlarmButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(L("Skip alarm"))
                .font(.footnote.weight(.semibold))
                .lineLimit(1)
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(.ultraThinMaterial, in: Capsule())
                .foregroundStyle(.white)
        }
        .transition(.opacity)
    }
}

/// Practice: always available — ends the session (with nothing done it
/// simply closes, costing nothing).
struct FinishPracticeButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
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

/// Replacement for the system confirmation dialog (which always renders in
/// the portrait interface): drawn inside the HUD, so it reads the same way
/// as everything else on the screen.
struct SkipAlarmConfirm: View {
    let onKeepGoing: () -> Void
    let onSkip: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.55)
                .ignoresSafeArea()
                .onTapGesture(perform: onKeepGoing)

            VStack(spacing: 12) {
                Text(L("Skip this alarm?"))
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)

                Text(L("You can turn the alarm off without finishing, but it will break your streak and count as missed."))
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.85))
                    .multilineTextAlignment(.center)

                HStack(spacing: 12) {
                    choice(L("Keep going"), fill: .white.opacity(0.15), action: onKeepGoing)
                    choice(L("Skip"), fill: .red.opacity(0.9), action: onSkip)
                }
                .padding(.top, 4)
            }
            .padding(24)
            .frame(maxWidth: 460)
            .background(.black.opacity(0.9),
                        in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .padding(.horizontal, 20)
        }
        .transition(.opacity)
    }

    private func choice(_ title: String, fill: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(fill, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Camera off

/// Shown instead of the challenge when camera access is denied or
/// restricted. Nothing here happens automatically: opening Settings and
/// silencing the alarm are both explicit user choices.
struct CameraDeniedCard: View {
    let title: String
    let message: String
    /// The real alarm's way out; nil in practice and try-outs.
    var onTurnOff: (() -> Void)?
    var onClose: (() -> Void)?

    var body: some View {
        // Light-purple card with a dark-purple border: pops unmistakably
        // against the dark camera/black backdrop, so dark ink for the text.
        let cardFill = Color(red: 0.93, green: 0.90, blue: 1.00)
        let cardBorder = Color(red: 0.30, green: 0.24, blue: 0.66)
        let ink = Color(red: 0.20, green: 0.15, blue: 0.45)
        return VStack(spacing: 14) {
            Image(systemName: "camera.fill")
                .font(.system(size: 40))
                .foregroundStyle(cardBorder)

            Text(title)
                .font(.title3.weight(.bold))
                .foregroundStyle(ink)
                .multilineTextAlignment(.center)

            Text(message)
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

            if let onTurnOff {
                quiet(L("Turn off alarm"), ink, onTurnOff)
            } else if let onClose {
                quiet(L("Close"), ink, onClose)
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

    private func quiet(_ title: String, _ ink: Color, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(ink.opacity(0.85))
                .padding(.vertical, 10)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Status pill

/// One short line: what the camera sees, or what to fix.
struct ChallengePill: View {
    enum Tone { case good, nudge, wait, fix }

    let text: String
    let icon: String
    let tone: Tone

    var body: some View {
        let fill: Color
        switch tone {
        case .good:  fill = Color.green.opacity(0.85)
        case .nudge: fill = Color.orange.opacity(0.92)
        case .wait:  fill = Color.black.opacity(0.55)
        case .fix:   fill = Color.red.opacity(0.9)
        }
        return HStack(spacing: 8) {
            Image(systemName: icon)
            Text(text)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .multilineTextAlignment(.leading)
        }
        .font(.headline)
        .foregroundStyle(.white)
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(Capsule().fill(fill))
        .shadow(radius: 6)
        .animation(.easeInOut(duration: 0.15), value: text)
    }
}

// MARK: - A camera game

/// The frame around the flying game and dance mode: live camera, the scene
/// on top of it, the HUD, and exactly the same rules as an exercise —
/// no close on a real alarm, "Skip alarm" after a minute, progress lost if
/// a real alarm is sent to the background, a way out when the camera is off.
struct CameraGameScreen<Scene: View, Header: View>: View {
    @ObservedObject var detector: ExerciseDetector
    let setup: ChallengeSetup
    let season: Season
    /// Nil hides the pill: nothing to say while all is well.
    let pill: ChallengePill?
    @ViewBuilder let scene: () -> Scene
    @ViewBuilder let header: () -> Header

    @Environment(\.dismiss) private var dismiss
    @State private var showSkip = false
    @State private var confirmingSkip = false
    @State private var begunReported = false
    @State private var ended = false

    var body: some View {
        ZStack {
            if let session = detector.session {
                CameraPreview(session: session)
                    .ignoresSafeArea()
                // A breath of the theme over the room.
                LinearGradient(colors: season.backdropColors(dark: true), startPoint: .top, endPoint: .bottom)
                    .opacity(0.22)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            } else {
                #if DEBUG
                DebugCameraBackground(detector: detector, season: season)
                #else
                CameraGamePlaceholder(season: season)
                #endif
            }

            SeasonalBackdrop(season: season, subtle: true, transparent: true)

            scene()
                .ignoresSafeArea()

            hud

            if detector.cameraDenied {
                CameraDeniedCard(
                    title: L("Camera needed to play"),
                    message: L("The camera follows your moves to turn off the alarm. Everything stays on your phone. Nothing is recorded."),
                    onTurnOff: setup.showsClose ? nil : setup.onEmergencyExit,
                    onClose: setup.showsClose ? { dismiss() } : nil)
            }

            if confirmingSkip {
                SkipAlarmConfirm(onKeepGoing: { confirmingSkip = false }) {
                    confirmingSkip = false
                    setup.onEmergencyExit?()
                }
            }
        }
        .animation(.easeInOut(duration: 0.15), value: confirmingSkip)
        .onAppear {
            detector.configure(exercise: setup.exercise,
                               amount: setup.isFreeWorkout ? ChallengeSetup.openEndedTarget : setup.targetAmount,
                               difficulty: setup.difficulty)
            detector.start()
        }
        .onDisappear { detector.stop() }
        // Delayed "Skip alarm". A `.task` (not `asyncAfter`) so SwiftUI
        // cancels it if the view goes away before the delay elapses.
        .task {
            guard setup.onEmergencyExit != nil, !showSkip else { return }
            try? await Task.sleep(for: .seconds(ChallengeSetup.skipAppearsAfter))
            guard !Task.isCancelled, !detector.isFinished else { return }
            withAnimation { showSkip = true }
        }
        .onChange(of: detector.isFinished) { _, finished in
            if finished { setup.onFinished?() }
        }
        .onChange(of: detector.amountDoneForFirstRep) { _, done in
            if setup.isFreeWorkout, done, !begunReported {
                begunReported = true
                setup.onFreeWorkoutFirstRep?()
            }
        }
        .onAppActivity { active in
            if active {
                detector.start()
            } else {
                detector.stop()
                // Alarm: backgrounding forfeits progress (no cheating).
                // Practice: keep it — nothing to cheat.
                if !detector.isFinished && !setup.isFreeWorkout { detector.reset() }
            }
        }
    }

    private var hud: some View {
        ZStack {
            if setup.showsClose, !setup.isFreeWorkout {
                CloseChallengeButton { dismiss() }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }

            VStack(spacing: 10) {
                WakeoutBanner(season: season)
                header()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            VStack(spacing: 10) {
                if let pill, !detector.cameraDenied {
                    pill.transition(.opacity)
                }
                HStack {
                    Spacer()
                    if showSkip, setup.onEmergencyExit != nil {
                        SkipAlarmButton { confirmingSkip = true }
                    }
                    if setup.isFreeWorkout { FinishPracticeButton(action: finishPractice) }
                }
            }
            .animation(.easeInOut(duration: 0.2), value: pill?.text)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
        .padding(16)
        .padding(.top, 6)
    }

    private func finishPractice() {
        guard !ended else { return }
        ended = true
        let amount = detector.amountDone
        guard amount > 0 else { dismiss(); return }
        detector.stop()
        setup.onFreeWorkoutFinished?(amount)
    }
}

/// Before the camera is up: the theme's colours instead of a black screen.
struct CameraGamePlaceholder: View {
    let season: Season

    var body: some View {
        ZStack {
            LinearGradient(colors: season.backdropColors(dark: true), startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [season.accent.opacity(0.35), .clear], center: .center, startRadius: 0, endRadius: 420)
        }
        .ignoresSafeArea()
    }
}
