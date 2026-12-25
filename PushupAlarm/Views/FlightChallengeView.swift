import SwiftUI

/// "Wakey Wings": the live camera fills the screen, Wakey flies over it and
/// follows the player's head, and the current look's pipes come in from the
/// right. One point a pipe; touch one and it is back to zero; reach the
/// score that was set and the alarm is off.
struct FlightChallengeView: View {
    let setup: ChallengeSetup

    @StateObject private var detector = ExerciseDetector()
    private let season = Season.current

    var body: some View {
        CameraGameScreen(detector: detector, setup: setup, season: season, pill: pill) {
            FlightSceneView(feed: detector.flight, season: season)
                .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                    if size.height > 0 { detector.screenAspect = size.width / size.height }
                }
                #if DEBUG
                .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                    // The full height of the screen is the full travel.
                    detector.draggedHead = -drag.translation.height / 700
                })
                #endif
        } header: {
            FlightScore(score: detector.state.count, target: setup.isFreeWorkout ? nil : setup.targetAmount,
                        feed: detector.flight)
        }
        .practiceMusic(ChallengeMusic.flight, setup: setup, finished: detector.isFinished)
    }

    /// What the player needs to be told, or nil while they are flying.
    private var pill: ChallengePill? {
        guard detector.phoneSteady else {
            return ChallengePill(text: L("Paused. Keep the phone still"), icon: "iphone.radiowaves.left.and.right", tone: .fix)
        }
        switch detector.state.cue {
        case .phoneMoving:
            return ChallengePill(text: L("Paused. Keep the phone still"), icon: "iphone.radiowaves.left.and.right", tone: .fix)
        case .showFace:
            return detector.state.isTracking
                ? ChallengePill(text: L("Paused. Where did you go?"), icon: "face.dashed", tone: .wait)
                : ChallengePill(text: L("Show your face and shoulders"), icon: "face.dashed", tone: .fix)
        case .showWholeBody:
            return ChallengePill(text: L("Move back a little"), icon: "arrow.up.left.and.arrow.down.right", tone: .fix)
        case .holdStart:
            return ChallengePill(text: L("Hold still for a second"), icon: "face.smiling", tone: .good)
        default:
            return detector.state.count == 0
                ? ChallengePill(text: L("Head up, fly up. Head down, dive."), icon: "arrow.up.and.down", tone: .good)
                : nil
        }
    }
}

// MARK: - Score

/// The score, big, with the score to reach. It swells with every point and
/// shakes red when it is lost.
private struct FlightScore: View {
    let score: Int
    let target: Int?
    @ObservedObject var feed: FlightFeed
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shot = feed.snapshot
        let sinceCrash = shot.map { $0.time - $0.crashedAt } ?? .infinity
        let sinceScore = shot.map { $0.time - $0.scoredAt } ?? .infinity
        let crashed = sinceCrash < FlightGame.crashPause
        Group {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(score)")
                    .font(.system(size: 60, weight: .heavy, design: .rounded))
                    .foregroundStyle(crashed ? Color(red: 1, green: 0.45, blue: 0.45) : .white)
                    .scaleEffect(reduceMotion ? 1 : 1 + 0.28 * max(0, 1 - sinceScore / 0.25))
                if let target {
                    Text("/ \(target)")
                        .font(.system(size: 30, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white.opacity(0.85))
                }
            }
            .monospacedDigit()
        }
        // Pipes pass right behind it: a soft plate keeps it readable. No
        // bigger than the numbers, or Wakey disappears behind it up there.
        .padding(.horizontal, 18).padding(.vertical, 1)
        .background(RoundedRectangle(cornerRadius: 26, style: .continuous).fill(.black.opacity(0.42)))
        .overlay(alignment: .bottom) {
            if crashed {
                Text(L("Bonk! Back to 0"))
                    .font(.headline.weight(.heavy))
                    .foregroundStyle(.white)
                    .fixedSize()
                    // The pipe that was hit is right behind these words.
                    .padding(.horizontal, 14).padding(.vertical, 5)
                    .background(Capsule().fill(Color(red: 0.86, green: 0.16, blue: 0.26).opacity(0.92)))
                    .offset(y: 38)
            }
        }
        .offset(x: crashed && !reduceMotion ? 7 * sin(sinceCrash * 46) * max(0, 1 - sinceCrash / 0.4) : 0)
        .shadow(color: .black.opacity(0.35), radius: 8, y: 2)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - The world

private struct FlightSceneView: View {
    @ObservedObject var feed: FlightFeed
    let season: Season
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Canvas { context, size in
            FlightScene.draw(in: &context, size: size, shot: feed.snapshot, season: season, calm: reduceMotion)
        }
        .contentShape(Rectangle())
        .accessibilityHidden(true)
    }
}

#Preview {
    FlightChallengeView(setup: ChallengeSetup(exercise: .flight, targetAmount: 5))
}
