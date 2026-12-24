import SwiftUI

/// Dance mode: music on, lights on, and the clock runs for as long as the
/// dancer does. Stand still and the lights go down and the clock waits; the
/// time already danced is kept.
struct DanceChallengeView: View {
    let setup: ChallengeSetup

    @StateObject private var detector = ExerciseDetector()
    /// Chosen once, so "Mix it up" doesn't change tracks mid-dance.
    @State private var track: DanceTrack?
    private let season = Season.current

    var body: some View {
        CameraGameScreen(detector: detector, setup: setup, season: season, pill: pill) {
            ZStack {
                DanceFloor(feed: detector.floor, dancing: detector.state.holding, bpm: track?.bpm ?? 120, season: season)
                // The dancer's own skeleton, as neon.
                SkeletonOverlay(feed: detector.skeleton, sideways: false,
                                color: detector.state.holding ? season.accentColors[1] : .white, upperBody: true)
                    .opacity(detector.state.holding ? 0.9 : 0.5)
            }
        } header: {
            VStack(spacing: 10) {
                DanceClock(held: detector.state.heldSeconds,
                           target: setup.isFreeWorkout ? nil : setup.targetAmount,
                           running: detector.state.holding, season: season)
                if let track {
                    Label(track.title, systemImage: "music.note")
                        .font(.caption.weight(.bold))
                        .lineLimit(1)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(.black.opacity(0.35), in: Capsule())
                }
            }
        }
        .onAppear(perform: startMusic)
        .onDisappear {
            // A real alarm's song stops with the alarm (`stopRinging`).
            if !RingtonePlayer.shared.isRinging { RingtonePlayer.shared.stopPreview() }
        }
        .onChange(of: detector.isFinished) { _, done in
            if done, !RingtonePlayer.shared.isRinging { RingtonePlayer.shared.stopPreview() }
        }
    }

    private func startMusic() {
        let chosen = track ?? DanceTrack.pick(setup.song)
        track = chosen
        if setup.showsClose || setup.isFreeWorkout {
            RingtonePlayer.shared.startPracticeSong(chosen.fileName)
        } else {
            RingtonePlayer.shared.setRingSong(chosen.fileName)
        }
    }

    private var pill: ChallengePill? {
        guard detector.phoneSteady, detector.state.cue != .phoneMoving else {
            return ChallengePill(text: L("Paused. Keep the phone still"), icon: "iphone.radiowaves.left.and.right", tone: .fix)
        }
        switch detector.state.cue {
        case .showFace:
            return ChallengePill(text: L("Show your head and shoulders"), icon: "figure.stand", tone: .fix)
        case .go:
            return ChallengePill(text: L("Keep it going!"), icon: "figure.dance", tone: .good)
        default:
            return detector.state.heldSeconds > 0
                ? ChallengePill(text: L("Clock paused. Keep moving!"), icon: "pause.fill", tone: .nudge)
                : ChallengePill(text: L("Start dancing!"), icon: "figure.dance", tone: .wait)
        }
    }
}

// MARK: - Clock

/// Time danced, in a ring that fills toward the target.
private struct DanceClock: View {
    let held: Double
    let target: Int?
    let running: Bool
    let season: Season

    var body: some View {
        let fraction = target.map { min(1, held / Double(max(1, $0))) } ?? 0
        ZStack {
            Circle().fill(.black.opacity(0.35))
            Circle().stroke(.white.opacity(0.22), lineWidth: 10)
            Circle()
                .trim(from: 0, to: fraction)
                .stroke(running ? AnyShapeStyle(AngularGradient(colors: season.accentColors + [season.accentColors[0]], center: .center))
                                : AnyShapeStyle(Color.white.opacity(0.75)),
                        style: StrokeStyle(lineWidth: 10, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.15), value: fraction)
            VStack(spacing: 0) {
                Text(Exercise.clockText(held))
                    .font(.system(size: 42, weight: .heavy, design: .rounded))
                    .monospacedDigit()
                if let target {
                    Text("/ " + Exercise.clockText(Double(target)))
                        .font(.caption.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.85))
                }
            }
            .foregroundStyle(.white)
        }
        .frame(width: 130, height: 130)
        .shadow(color: running ? season.accent.opacity(0.7) : .black.opacity(0.3), radius: running ? 18 : 8)
        .animation(.easeInOut(duration: 0.3), value: running)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Lights

/// Beams, drifting mirror-ball dots and a glowing floor in the theme's
/// colours, all as bright as the dancing is lively — with Wakey dancing in
/// the corner on the same beat.
private struct DanceFloor: View {
    @ObservedObject var feed: DanceFeed
    let dancing: Bool
    let bpm: Double
    let season: Season
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
            // The song's own clock keeps lights and Wakey on the beat.
            let t = RingtonePlayer.shared.songTime ?? timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, size in
                DanceScene.draw(in: &context, size: size, beats: t * bpm / 60, intensity: feed.intensity,
                                dancing: dancing, season: season, calm: reduceMotion)
            }
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

#Preview {
    DanceChallengeView(setup: ChallengeSetup(exercise: .dance, targetAmount: 30))
}
