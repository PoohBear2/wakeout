import Foundation

/// The flying game as an alarm challenge. It plugs into the same slot as the
/// exercise trackers, so the camera, the phone-is-moving check, the target,
/// the alarm and practice all work as they do for a push-up.
///
/// Two clocks feed it: pose frames (24 a second) say where the head is, and
/// the screen (60 or 120 a second) moves the world with `advance`.
final class FlightTracker: ExerciseTracking {
    private let difficulty: Difficulty
    private(set) var state = TrackerState()
    private(set) var game: FlightGame
    private(set) var head: HeadTracker
    let repForms: [RepForm] = []
    let holdForm: HoldForm? = nil

    private var steady = true
    private var lastAdvance: Double?
    /// Screen time since a pose frame last arrived. A camera that stalls
    /// must pause the game too, not leave Wakey flying blind.
    private var sinceFrame = 0.0
    private let seed: UInt64?

    init(difficulty: Difficulty, seed: UInt64? = nil) {
        self.difficulty = difficulty
        self.seed = seed
        head = HeadTracker(difficulty: difficulty)
        game = FlightGame(difficulty: difficulty, seed: seed ?? .random(in: 1...UInt64.max))
        refresh()
    }

    func reset() {
        head = HeadTracker(difficulty: difficulty)
        let aspect = game.aspect
        game = FlightGame(difficulty: difficulty, aspect: aspect, seed: seed ?? .random(in: 1...UInt64.max))
        lastAdvance = nil
        sinceFrame = 0
        state = TrackerState()
        refresh()
    }

    /// How far the head has to go for the whole screen.
    var travel: HeadTracker.Travel { .of(difficulty) }

    /// The shape of the screen the game is drawn on.
    func layout(aspect: Double) {
        guard aspect > 0.2, abs(aspect - game.aspect) > 0.001 else { return }
        game.aspect = aspect
    }

    // MARK: - From the camera

    func ingest(_ frame: PoseFrame, phoneSteady: Bool, voidRep: Bool) -> [TrackerEvent] {
        steady = phoneSteady
        sinceFrame = 0
        let was = state.isTracking
        // A moving phone makes any head look as if it is moving.
        if phoneSteady { head.ingest(frame) }
        refresh()
        return !was && state.isTracking ? [.started] : []
    }

    // MARK: - From the screen

    /// Move the world up to `now` (seconds, any steady clock).
    func advance(to now: Double) -> [TrackerEvent] {
        defer { lastAdvance = now }
        guard let last = lastAdvance, now > last else { return [] }
        let dt = min(now - last, 0.05)
        sinceFrame += dt
        let canSee = steady && sinceFrame < 0.5
        let events = game.step(dt, target: canSee ? head.target : nil)
        refresh()
        return events.compactMap { event in
            switch event {
            case .scored(let n):  return .rep(n)
            case .crashed:        return .crashed
            case .restarted:      return nil
            }
        }
    }

    private func refresh() {
        state.count = game.score
        state.isTracking = head.isCalibrated
        state.bodyVisible = head.target != nil
        state.aligning = false
        switch head.status {
        case .searching:   state.cue = .showFace
        case .tooClose:    state.cue = .showWholeBody
        case .calibrating: state.cue = .holdStart; state.aligning = true; state.bodyVisible = true
        case .tracking:    state.cue = .go
        }
        if !steady { state.cue = .phoneMoving }
    }
}
