import Foundation

/// Dance mode: the clock runs while you are really moving and stops when you
/// aren't. Nothing about HOW you dance is judged — only that your body is
/// in it.
///
/// Needs the head and both shoulders in the picture (torso up); hips and
/// legs help but are never required.
///
/// ## What counts as moving
/// Positions are measured in the dancer's own shoulder widths, with single
/// misplaced frames dropped (`last3`) and lightly smoothed. For every tracked point the tracker looks at how much ground it
/// has covered over the last second or so (`window`): the size of the box
/// that holds everywhere it has been. A point that stays inside a small box
/// (`step`) is standing still, whatever the model's jitter does inside it,
/// so a statue scores exactly zero however long it stands there. The jitter
/// is a fixed size in the PICTURE, so for someone small in it — across the
/// room — the box is bigger (`jitter`).
///
/// To run the clock:
///   • the boxes together have to reach the tier's `energy` (less when part
///     of the body is outside the picture: hands that dance out of shot
///     can't be asked for);
///   • at least two different points have to be moving — a waved hand is not
///     a dance, and neither is one joint the model keeps misplacing;
///   • the head or the chest has to have joined in lately (`bodyWindow`):
///     a small bounce under big arms is plenty.
///
/// The model reports one person per frame and, with two in the picture, can
/// hop between them — which would look like wild dancing. Frames of somebody
/// else are skipped (`isDancer`).
///
/// Time already danced is never taken away; standing still only pauses it.
final class DanceTracker: ExerciseTracking {
    private(set) var state = TrackerState()
    let repForms: [RepForm] = []
    let holdForm: HoldForm? = nil

    /// Shoulder widths of ground covered per second, all points together.
    private let energy: Double
    static let window: TimeInterval = 0.9
    static let bodyWindow: TimeInterval = 2
    /// Ground a point must cover to have moved at all.
    static let step = 0.07
    /// The box jitter alone can fill, in frame heights, with room to spare.
    static let jitter = 0.0115
    /// The same two for the head and chest, which are averages of several
    /// joints and so much steadier.
    static let bodyStep = 0.06, bodyJitter = 0.0072
    /// Further than this between two frames is the model jumping, not you.
    static let teleport = 1.3
    /// Moving this long starts the clock; still this long stops it.
    static let enter: TimeInterval = 0.35
    static let grace: TimeInterval = 0.3
    private static let maxStep: TimeInterval = 0.25
    static let lostAfter: TimeInterval = 3

    /// The energy right now against what is needed, 0 … 1.5: drives the
    /// lights on the dance floor.
    private(set) var intensity = 0.0

    private enum Point: Int, CaseIterable { case head, chest, leftElbow, rightElbow, leftWrist, rightWrist, hips }

    private var stabilizer = PoseStabilizer(agree: 0.30, coast: 0.25)
    private var last3: [[Vec]] = Array(repeating: [], count: Point.allCases.count)
    private var smooth: [Vec?] = Array(repeating: nil, count: Point.allCases.count)
    private var trail: [[(t: TimeInterval, p: Vec)]] = Array(repeating: [], count: Point.allCases.count)
    /// Frames on which the head or chest was moving.
    private var bodyMoves: [TimeInterval] = []
    private var scale: Double?
    private var lastTime: TimeInterval?
    private var movingSince: TimeInterval?
    private var lastMoving: TimeInterval?
    private var lostSince: TimeInterval?
    /// Whoever is in one frame: any of these can be out of sight.
    private struct Sighting {
        var t: TimeInterval
        var head: Vec?, chest: Vec?, size: Double?
    }
    /// Where the dancer was last seen, and since when it has been somebody
    /// else instead.
    private var dancer: Sighting?
    private var strangerSince: TimeInterval?
    /// After this long of only somebody else, they are the dancer.
    static let handover: TimeInterval = 1.2

    init(difficulty: Difficulty) {
        switch difficulty {
        case .beginner: energy = 0.55
        case .standard: energy = 0.90
        case .advanced: energy = 1.30
        }
        state.cue = .showFace
    }

    func reset() {
        state = TrackerState()
        state.cue = .showFace
        stabilizer = PoseStabilizer(agree: 0.30, coast: 0.25)
        scale = nil
        lastTime = nil
        intensity = 0
        dancer = nil
        strangerSince = nil
        forget()
    }

    /// The same person as a moment ago? Weighs how far the head and chest
    /// have jumped against how much the size has changed; a dancer never
    /// does much of both between two frames.
    private func isDancer(_ seen: Sighting) -> Bool {
        guard let last = dancer, let size = last.size else { return true }
        var jump = 0.0
        if let a = seen.head, let b = last.head { jump = max(jump, Vec.distance(a, b) / size / 0.65) }
        if let a = seen.chest, let b = last.chest { jump = max(jump, Vec.distance(a, b) / size / 0.55) }
        let change = seen.size.map { abs(Foundation.log($0 / size)) / Foundation.log(1.55) } ?? 0
        return jump + change < 1
    }

    private func forget() {
        last3 = Array(repeating: [], count: Point.allCases.count)
        smooth = Array(repeating: nil, count: Point.allCases.count)
        trail = Array(repeating: [], count: Point.allCases.count)
        bodyMoves.removeAll()
        movingSince = nil
        lastMoving = nil
    }

    func ingest(_ raw: PoseFrame, phoneSteady: Bool, voidRep: Bool) -> [TrackerEvent] {
        let t = raw.time
        let dt = lastTime.map { min(max(t - $0, 0), Self.maxStep) } ?? 0
        lastTime = t

        guard phoneSteady else {
            // Everything in the picture moves when the phone does.
            state.cue = .phoneMoving
            forget()
            dancer = nil
            return pause()
        }
        let seen = Sighting(t: t, head: raw.pt(.nose, minScore: 0.30),
                            chest: raw.mid(.leftShoulder, .rightShoulder, minScore: 0.30, margin: 0.04),
                            size: Self.shoulderWidth(raw))
        if isDancer(seen) {
            if seen.head != nil || seen.chest != nil {
                dancer = Sighting(t: t, head: seen.head ?? dancer?.head, chest: seen.chest ?? dancer?.chest, size: seen.size ?? dancer?.size)
                strangerSince = nil
            }
        } else {
            let since = strangerSince ?? t
            strangerSince = since
            if t - since > Self.handover {
                dancer = seen
                strangerSince = nil
                scale = nil
                stabilizer = PoseStabilizer(agree: 0.30, coast: 0.25)
                forget()
            } else if t - (dancer?.t ?? t) > 0.4 {
                state.cue = .showFace
                forget()
                intensity = 0
                return pause()
            }
            return coast(dt)
        }
        let frame = stabilizer.apply(raw)
        guard let points = Self.read(frame), let width = Self.shoulderWidth(frame) else {
            state.bodyVisible = false
            state.cue = .showFace
            if lostSince == nil { lostSince = t }
            if t - (lostSince ?? t) > 0.4 {
                forget()
                intensity = 0
                return pause()
            }
            return coast(dt)
        }
        lostSince = nil
        state.bodyVisible = true
        var events: [TrackerEvent] = []
        if !state.isTracking { state.isTracking = true; events.append(.started) }

        // The dancer's size: follows them if they step closer, but slowly,
        // so turning sideways (narrow shoulders) doesn't magnify everything.
        let size = scale.map { max($0 * (1 - 0.25 * dt), width) } ?? width
        scale = size

        let step = max(Self.step, Self.jitter / size), bodyStep = max(Self.bodyStep, Self.bodyJitter / size)
        var total = 0.0, movers = 0, watched = 0
        for (i, seen) in points.enumerated() {
            if let seen {
                last3[i].append(seen)
                if last3[i].count > 3 { last3[i].removeFirst() }
                let point = Self.middle(last3[i])
                if let before = smooth[i], Vec.distance(point, before) / size < Self.teleport {
                    smooth[i] = before + (point - before) * (1 - exp(-dt / 0.05))
                } else {
                    smooth[i] = point
                    trail[i].removeAll()
                }
                trail[i].append((t, smooth[i]!))
            }
            trail[i].removeAll { t - $0.t > Self.window }
            guard trail[i].count >= 3 else { continue }
            // (Only what has been in the picture for a while.)
            if t - trail[i][0].t > Self.window * 0.6 { watched += 1 }
            let isBody = i == Point.head.rawValue || i == Point.chest.rawValue
            let xs = trail[i].map(\.p.x), ys = trail[i].map(\.p.y)
            let ground = Vec(x: xs.max()! - xs.min()!, y: ys.max()! - ys.min()!).length / size
            guard ground >= (isBody ? bodyStep : step) else { continue }
            movers += 1
            total += min(ground, 1.2) / Self.window
            if isBody { bodyMoves.append(t) }
        }
        bodyMoves.removeAll { t - $0 > Self.bodyWindow }
        let needed = energy * max(0.45, Double(watched) / Double(Point.allCases.count))
        let moving = total >= needed && movers >= 2 && bodyMoves.count >= 4
        intensity += (min(1.5, total / needed) - intensity) * min(1, dt / 0.15)

        if moving {
            if movingSince == nil { movingSince = t }
            lastMoving = t
        } else if let since = lastMoving, t - since > Self.grace {
            movingSince = nil
        }

        if state.holding {
            if movingSince == nil {
                events += pause()
            } else {
                state.heldSeconds += dt
            }
        } else if let since = movingSince, t - since >= Self.enter {
            state.holding = true
            events.append(.holdBegan)
        }
        state.cue = state.holding ? .go : .keepMoving
        return events
    }

    /// A moment the model lost sight of the dancer (an arm across the face,
    /// a blurred frame): a running clock runs on through it.
    private func coast(_ dt: TimeInterval) -> [TrackerEvent] {
        if state.holding {
            state.heldSeconds += dt
            state.cue = .go
        }
        return []
    }

    private func pause() -> [TrackerEvent] {
        guard state.holding else { return [] }
        state.holding = false
        return [.holdPaused]
    }

    /// The middle one of up to three positions, axis by axis: one frame in
    /// the wrong place never gets through.
    private static func middle(_ p: [Vec]) -> Vec {
        guard p.count == 3 else { return p[p.count - 1] }
        func mid(_ a: Double, _ b: Double, _ c: Double) -> Double { max(min(a, b), min(max(a, b), c)) }
        return Vec(x: mid(p[0].x, p[1].x, p[2].x), y: mid(p[0].y, p[1].y, p[2].y))
    }

    // MARK: - Reading the body

    /// The points that can dance, or nil unless head and both shoulders are
    /// really there.
    private static func read(_ f: PoseFrame) -> [Vec?]? {
        // The head is the middle of the nose and both eyes, or it is not
        // measured this frame: swapping between "nose" and "eyes" would
        // look like nodding.
        let nose = f.pt(.nose, minScore: 0.30), eyes = f.mid(.leftEye, .rightEye, minScore: 0.30)
        guard let face = nose ?? eyes,
              let chest = f.mid(.leftShoulder, .rightShoulder, minScore: 0.30, margin: 0.04),
              face.y > chest.y else { return nil }
        var head: Vec?
        if let nose, let eyes { head = Vec(x: (nose.x + 2 * eyes.x) / 3, y: (nose.y + 2 * eyes.y) / 3) }
        let limb = 0.32
        return [head, chest,
                f.pt(.leftElbow, minScore: limb), f.pt(.rightElbow, minScore: limb),
                f.pt(.leftWrist, minScore: limb), f.pt(.rightWrist, minScore: limb),
                f.mid(.leftHip, .rightHip, minScore: limb)]
    }

    private static func shoulderWidth(_ f: PoseFrame) -> Double? {
        guard let a = f.pt(.leftShoulder, minScore: 0.30, margin: 0.04),
              let b = f.pt(.rightShoulder, minScore: 0.30, margin: 0.04) else { return nil }
        var width = Vec.distance(a, b)
        // Side-on, the shoulders line up; the head's height above them
        // (about 0.7 of a shoulder width) still gives the size.
        if let nose = f.pt(.nose, minScore: 0.30) { width = max(width, Vec.distance(nose, Vec.mid(a, b)) / 0.75) }
        return width > 0.05 ? width : nil
    }
}
