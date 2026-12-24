import Foundation

/// Turns the pose model's view of a face into one number: how high the
/// player's head is asking Wakey to fly, 0 (bottom) … 1 (top).
///
/// Distances are measured in the player's own SHOULDER WIDTHS, so it works
/// the same at arm's length and across the room, for a child and an adult.
///
///   1. It waits for a face and shoulders (`sighting`).
///   2. "Hold still": over about a second it learns where the head rests
///      and how big the player is in the picture.
///   3. From then on, head up is Wakey up. Ducking has a long travel and
///      stretching up a short one, because that is how necks work.
///
/// People slump, shift in bed or step sideways mid-game. If the head goes
/// past the end of its travel, the resting point is dragged along with it,
/// so coming back always responds at once and nobody gets stuck pressed
/// against the top or bottom.
///
/// The model reports one person per frame, and with two in the picture (a
/// partner, a child, a poster) it can hop between them. Whoever was there
/// for "hold still" is the player; anyone else is ignored for as long as
/// the player keeps turning up (`isPlayer`).
struct HeadTracker {
    /// Head travel, in shoulder widths (about 40 cm), from rest to the top
    /// and from rest to the bottom of the screen.
    struct Travel: Equatable {
        var up: Double
        var down: Double

        static func of(_ difficulty: Difficulty) -> Travel {
            switch difficulty {
            case .beginner: return Travel(up: 0.26, down: 0.38)
            case .standard: return Travel(up: 0.30, down: 0.46)
            case .advanced: return Travel(up: 0.36, down: 0.58)
            }
        }
    }

    enum Status: Equatable {
        /// No face and shoulders in the picture.
        case searching
        /// Seen, but so close that there is no room to move in the picture.
        case tooClose
        /// Learning the resting position: 0 … 1.
        case calibrating(Double)
        case tracking
    }

    /// What one frame says about the head, in frame heights.
    struct Sighting: Equatable {
        var y: Double
        var x: Double
        /// Shoulder width (measured, or worked out from the face when a
        /// shoulder is outside the picture).
        var scale: Double
    }

    private let travel: Travel
    private(set) var status: Status = .searching
    /// Where Wakey should be, or nil until calibrated / while out of sight.
    private(set) var target: Double?

    private var centre = 0.0
    private var scale = 1.0
    private var room = Travel(up: 1, down: 1)
    private var filter = OneEuro(minCutoff: 2.4, beta: 3.0)
    private var samples: [(t: Double, s: Sighting)] = []
    private var lastSeen = -Double.infinity
    private var recent: [Double] = []
    private var lastSighting: Sighting?
    /// Since when somebody else has been seen instead of the player.
    private var strangerSince: Double?

    /// How long the head must rest to calibrate.
    static let calibrationTime = 0.9
    /// Movement allowed while "still", in shoulder widths.
    static let stillness = 0.07
    /// A face that vanishes for less than this is a blink of the model.
    static let patience = 0.45
    /// After this long of seeing only somebody else, they are the player
    /// (or the player has moved much closer): hold still and start again.
    static let handover = 1.2

    init(difficulty: Difficulty) {
        travel = .of(difficulty)
    }

    var isCalibrated: Bool { status == .tracking || room.up < 1 }

    /// Forget the player and start over.
    mutating func reset(difficulty: Difficulty) { self = HeadTracker(difficulty: difficulty) }

    // MARK: - Reading a face

    /// The head in this frame, or nil unless there is really a person: a
    /// nose and both eyes the model is sure of, sensibly arranged, with at
    /// least one shoulder below them. Pointed at an empty room the model
    /// scatters low-scoring points around; they must not fly Wakey.
    static func sighting(in f: PoseFrame) -> Sighting? {
        guard let nose = f.pt(.nose, minScore: 0.35),
              let left = f.pt(.leftEye, minScore: 0.30), let right = f.pt(.rightEye, minScore: 0.30) else { return nil }
        let eyes = Vec.mid(left, right)
        let apart = Vec.distance(left, right)
        guard apart > 0.008, Vec.distance(nose, eyes) < apart * 3.2 else { return nil }

        let a = f.pt(.leftShoulder, minScore: 0.30, margin: 0.05), b = f.pt(.rightShoulder, minScore: 0.30, margin: 0.05)
        guard let shoulder = a ?? b, shoulder.y < eyes.y else { return nil }

        // From the face, for when a shoulder is out of the picture or the
        // body is turned: ears are about 0.37 of a shoulder width apart,
        // eyes about 0.16.
        var face = apart / 0.16
        if let l = f.pt(.leftEar, minScore: 0.3), let r = f.pt(.rightEar, minScore: 0.3) {
            face = max(face, Vec.distance(l, r) / 0.37)
        }
        var scale = face
        if let a, let b {
            let shoulders = Vec.distance(a, b)
            // Believe the shoulders unless they disagree wildly with the face.
            if shoulders > face * 0.55, shoulders < face * 2.2 { scale = shoulders }
        }
        guard scale > 0.04 else { return nil }
        // The nose and the eyes together: a nod moves both, a glance to the
        // side moves neither up nor down.
        return Sighting(y: (nose.y + eyes.y) / 2, x: (nose.x + eyes.x) / 2, scale: scale)
    }

    // MARK: - Per frame

    mutating func ingest(_ frame: PoseFrame) {
        guard let seen = Self.sighting(in: frame) else {
            if frame.time - lastSeen > Self.patience { lose() }
            return
        }
        let gap = frame.time - lastSeen
        if isCalibrated, !isPlayer(seen) {
            let since = strangerSince ?? frame.time
            strangerSince = since
            if gap > Self.patience { lose() }
            if frame.time - since > Self.handover {
                room = Travel(up: 1, down: 1)
                strangerSince = nil
                lastSighting = nil
                status = .searching
                samples = []
            }
            return
        }
        strangerSince = nil
        lastSeen = frame.time
        lastSighting = seen

        if status == .tracking {
            follow(seen, at: frame.time, after: gap)
            return
        }
        if isCalibrated {
            // Back in the picture: same player, same place. Carry on with
            // what was learned, but from where the head is now.
            filter.reset()
            recent = []
            status = .tracking
            follow(seen, at: frame.time, after: gap)
            return
        }
        calibrate(seen, at: frame.time)
    }

    /// The same person as before? Nobody doubles in size, and the whole game
    /// is played within about a shoulder width: further than that in one go
    /// is somebody else's head (or a player who has sat down somewhere new,
    /// who then gets a fresh "hold still").
    private func isPlayer(_ seen: Sighting) -> Bool {
        let size = seen.scale / scale
        guard size > 0.55, size < 1.8 else { return false }
        guard let last = lastSighting else { return true }
        let moved = (pow(seen.x - last.x, 2) + pow(seen.y - last.y, 2)).squareRoot()
        return moved / scale < 1.1
    }

    private mutating func lose() {
        target = nil
        samples = []
        if isCalibrated || status != .searching { status = .searching }
    }

    private mutating func calibrate(_ seen: Sighting, at t: Double) {
        samples.append((t, seen))
        samples.removeAll { t - $0.t > Self.calibrationTime + 0.05 }
        let ys = samples.map(\.s.y), xs = samples.map(\.s.x)
        let size = Self.median(samples.map(\.s.scale))
        // Moved: only what came after the movement counts.
        if (ys.max()! - ys.min()!) > size * Self.stillness * 2 || (xs.max()! - xs.min()!) > size * Self.stillness * 3 {
            samples.removeFirst(samples.count / 2)
            status = .calibrating(0)
            return
        }
        let held = t - samples[0].t
        guard held >= Self.calibrationTime, samples.count >= 8 else {
            status = .calibrating(min(1, held / Self.calibrationTime))
            return
        }
        let y = Self.median(ys)
        // Travel can't run off the edge of the picture.
        let up = min(travel.up, (0.98 - y) / size), down = min(travel.down, (y - 0.06) / size)
        guard up > 0.13, down > 0.20 else {
            samples.removeFirst(samples.count / 2)
            status = .tooClose
            return
        }
        centre = y
        scale = size
        room = Travel(up: up, down: down)
        samples = []
        filter.reset()
        recent = []
        status = .tracking
        follow(seen, at: t, after: 0)
    }

    private mutating func follow(_ seen: Sighting, at t: Double, after gap: Double) {
        // Median of three: one hallucinated frame is outvoted.
        recent.append(seen.y)
        if recent.count > 3 { recent.removeFirst() }
        let raw = recent.count == 3 ? Self.median(recent) : seen.y
        let y = filter.filter(raw / scale, at: t) * scale
        var d = (y - centre) / scale
        // Past the end of the travel: take the resting point along.
        if d > room.up * 1.12 { centre = y - room.up * 1.12 * scale; d = room.up * 1.12 }
        if d < -room.down * 1.12 { centre = y + room.down * 1.12 * scale; d = -room.down * 1.12 }
        let rest = FlightGame.rest
        target = min(0.97, max(0.03, d >= 0 ? rest + (1 - rest) * d / room.up : rest + rest * d / room.down))
    }

    private static func median(_ values: [Double]) -> Double {
        let v = values.sorted()
        guard !v.isEmpty else { return 0 }
        return v.count % 2 == 1 ? v[v.count / 2] : (v[v.count / 2 - 1] + v[v.count / 2]) / 2
    }
}

/// The One Euro filter (Casiez et al., 2012): steady when the signal is
/// still, quick when it moves — less shake without the lag of plain
/// averaging.
struct OneEuro {
    let minCutoff: Double
    let beta: Double
    private var value: Double?
    private var speed = 0.0
    private var time = 0.0

    init(minCutoff: Double, beta: Double) {
        self.minCutoff = minCutoff
        self.beta = beta
    }

    mutating func reset() { value = nil; speed = 0 }

    mutating func filter(_ x: Double, at t: Double) -> Double {
        guard let last = value, t > time else {
            if value == nil { value = x; time = t }
            return value ?? x
        }
        let dt = min(t - time, 0.25)
        time = t
        func alpha(_ cutoff: Double) -> Double { 1 / (1 + 1 / (2 * .pi * cutoff * dt)) }
        speed += alpha(1.0) * ((x - last) / dt - speed)
        let a = alpha(minCutoff + beta * abs(speed))
        let next = last + a * (x - last)
        value = next
        return next
    }
}
