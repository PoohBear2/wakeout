import Foundation

/// Pushup detection v4.6 — the field-tuned state machine, camera-free.
///
/// This is the exact logic that shipped inside `PushupDetector` (silhouette
/// guided, endpoint-only, elbow-angle driven, with the v4.3–v4.5 anti-cheat
/// and robustness layers — see DETECTION_PROTOCOL.md), lifted out of the
/// camera class so it can be driven by tests and by the pose simulator.
/// Thresholds and ordering are unchanged.
///
/// The user faces the phone head-on. TOP = arms relatively straight,
/// BOTTOM = elbows bent; one rep is top → bottom → top. In `TrackerState`
/// terms the TOP is `.rest` and the BOTTOM is `.peak`.
///
/// ## Only the two ENDPOINTS are judged
/// Nothing between top and bottom is evaluated; frames where the arms can't
/// be tracked are ignored and can never void a rep. Setup restarts only
/// after a long continuous absence.
///
/// ## Anti-cheat
/// 1. The phone must be still (fed in by the caller from CoreMotion).
/// 2. Hands stay planted: the wrist midpoint may not wander more than
///    `maxWristDrift` shoulder-widths from where it was at the last top,
///    and on every endpoint frame the wrists must be in the floor band of
///    the picture and below the elbows (no "air pushups").
/// 3. A real range of motion, every rep (v4.6). The elbows must swing
///    `minSwing` degrees within the rep, and the SHOULDERS THEMSELVES must
///    come down toward the planted hands by `minDrop` of their height and
///    come back up. Bending the arms a little — kneeling, or with the hands
///    doing the moving — is not a pushup, however the angles read. Only the
///    shoulder part is waived, and only when the shoulders are cut off by
///    the top of the picture and cannot be measured.
///
/// ## Robustness
/// The BOTTOM needs the body in view; the TOP needs only straight arms —
/// shoulders the model places just outside the frame are accepted for the
/// angle, and with no shoulders at all a forearm-only top applies.
final class PushupTracker: ExerciseTracking {
    private(set) var state = TrackerState()
    private(set) var repForms: [RepForm] = []
    var holdForm: HoldForm? { nil }

    // MARK: - Tuning

    private let topAngle: Double
    private let bottomAngle: Double
    /// How long the top position must be held to finish alignment.
    private let alignHold: TimeInterval = 0.6
    /// Horizontal band the shoulder midpoint must sit in at alignment.
    private let alignXBand: ClosedRange<Double> = 0.28...0.72
    /// Wrists must sit in the lower part of the frame (hands on the floor),
    /// at alignment AND on every endpoint frame.
    private let alignWristMaxY: Double = 0.55
    /// A boundary condition must hold this many consecutive frames.
    private let confirmFrames = 3
    /// Minimum time between reaching one position and the next.
    private let minPhaseDuration: TimeInterval = 0.30
    /// Arms untracked this long while counting = the user walked away.
    private let abandonedAfter: TimeInterval = 4.0
    /// Wrist midpoint may move at most this many shoulder-widths from its
    /// position at the last confirmed top.
    private let maxWristDrift: Double = 0.6
    /// Bottom: the shoulders must have come down by this fraction of their
    /// height above the hands at the last top.
    private let minDrop: Double
    /// Top: …and risen back by this much of that same required drop.
    private let riseShare: Double = 0.7
    /// Degrees the elbows must travel inside one rep, down and back up.
    private let minSwing: Double
    /// Shoulder-free TOP: both forearms within this of vertical…
    private let topForearmTilt: Double = 22
    /// …and the elbows risen above the wrists by this factor vs the bottom.
    private let topElbowRise: Double = 1.25

    // MARK: - State

    private enum Phase { case aligning, counting }
    private var phase: Phase = .aligning
    /// The position being waited for while counting.
    private var waitingForBottom = false

    /// Outvotes single-frame joint hallucinations before the features see
    /// them (otherwise a hallucinated elbow followed by a dropout would be
    /// COASTED on by `PushupFeatures` for most of a second).
    private var stabilizer = PoseStabilizer()
    private var features = PushupFeatures()
    private var alignStart: TimeInterval?
    private var medianWindow: [Double] = []
    private var smoothedAngle: Double?
    private var framesAtTarget = 0
    private var phaseStart: TimeInterval = 0
    private var armsLostSince: TimeInterval?

    private var topRef: (lift: Double, wrist: Vec, shoulderWidth: Double, shoulderY: Double)?
    private var bottomLift: Double?
    /// Shoulder height (pixels) at the confirmed bottom; nil when the
    /// shoulders could not be measured there.
    private var bottomShoulderY: Double?
    private var bottomElbowLift: Double?
    private var repMaxAngle = -Double.infinity

    // Form capture.
    private var descentStart: TimeInterval = 0
    private var bottomTime: TimeInterval?
    private var repMinAngle = Double.infinity
    private var lockoutOpen = false

    init(difficulty: Difficulty) {
        let t = difficulty.thresholds
        topAngle = Double(t.top)
        bottomAngle = Double(t.bottom)
        minDrop = difficulty.pushupTravel.drop
        minSwing = difficulty.pushupTravel.swing
    }

    func reset() {
        state = TrackerState()
        repForms.removeAll()
        stabilizer.reset()
        features = PushupFeatures()
        returnToAlignment()
    }

    // MARK: - Per-frame state machine

    /// Set false to feed the raw keypoints straight through (used by the
    /// tests to compare against the pre-stabilizer behaviour).
    var stabilizes = true

    func ingest(_ frame: PoseFrame, phoneSteady: Bool, voidRep: Bool) -> [TrackerEvent] {
        let sample = features.extract(stabilizes ? stabilizer.apply(frame) : frame)
        let t = sample.time
        var events: [TrackerEvent] = []

        // Green whenever this frame can judge the endpoint we're waiting
        // for. Waiting for the TOP, the forearms alone do.
        let waitingTop = phase == .counting && !waitingForBottom
        state.bodyVisible = sample.elbowsVisible || (waitingTop && sample.forearmsVisible)

        // Phone moving → nothing this frame says anything about the user.
        // A brief bump just pauses; sustained handling or a shake mid-count
        // voids the half-finished rep (earned reps stay).
        guard phoneSteady else {
            state.cue = .phoneMoving
            if phase == .counting && voidRep {
                returnToAlignment()
                events.append(.lost)
            } else {
                state.aligning = false
                alignStart = nil
                framesAtTarget = 0
                medianWindow.removeAll()
                smoothedAngle = nil
            }
            return events
        }

        // While waiting for the TOP, a frame with the elbows and wrists but
        // NO shoulders is still judged.
        if waitingTop, !sample.elbowsVisible, sample.forearmsVisible,
           let tilt = sample.forearmTilt, let elbowLift = sample.elbowLift,
           let wristMid = sample.wristMidPx, let wristMidY = sample.wristMidY {
            armsLostSince = nil
            medianWindow.removeAll()
            smoothedAngle = nil
            state.cue = .go
            topWithoutShoulders(tilt: tilt, elbowLift: elbowLift, wristMid: wristMid,
                                wristMidY: wristMidY, at: t, events: &events)
            return events
        }

        guard sample.elbowsVisible, let rawAngle = sample.elbowAngle,
              let shoulderMidX = sample.shoulderMidX,
              let wristMidY = sample.wristMidY,
              let geo = sample.geometry else {
            state.aligning = false
            state.cue = .showArms
            alignStart = nil
            framesAtTarget = 0
            medianWindow.removeAll()
            smoothedAngle = nil
            if phase == .counting {
                if armsLostSince == nil { armsLostSince = t }
                if let lost = armsLostSince, t - lost > abandonedAfter {
                    returnToAlignment()
                    events.append(.lost)
                }
            }
            return events
        }
        armsLostSince = nil

        // 5-frame median kills 1–2 frame joint hallucinations before they
        // can reach the state machine; the EMA then smooths what's left.
        medianWindow.append(rawAngle)
        if medianWindow.count > 5 { medianWindow.removeFirst() }
        let median = medianWindow.sorted()[medianWindow.count / 2]
        let angle = (smoothedAngle.map { 0.5 * $0 + 0.5 * median }) ?? median
        smoothedAngle = angle

        switch phase {
        case .aligning:
            let matched = angle >= topAngle
                && alignXBand.contains(shoulderMidX)
                && wristMidY <= alignWristMaxY
                && geo.elbowLift > 0   // hands below the elbows: planted, not held up
            state.aligning = matched
            state.cue = matched ? .holdStart : .getInStart
            if matched {
                if alignStart == nil { alignStart = t }
                if let start = alignStart, t - start >= alignHold {
                    beginCounting(at: t, geometry: geo)
                    events.append(.started)
                }
            } else {
                alignStart = nil
            }

        case .counting:
            state.cue = .go
            trackForm(angle: angle)
            if angle > repMaxAngle { repMaxAngle = angle }
            let angleAtTarget = waitingForBottom ? angle <= bottomAngle : angle >= topAngle
            var atTarget = angleAtTarget
                && bodyMatches(geo, bottom: waitingForBottom, angle: angle, wristMidY: wristMidY)
            // Shoulders only guessed (cut off above the frame) while waiting
            // for the TOP: the forearms may decide instead.
            if !atTarget, !waitingForBottom, geo.shouldersExtrapolated,
               let tilt = sample.forearmTilt, let elbowLift = sample.elbowLift {
                atTarget = forearmsSayTop(tilt: tilt, elbowLift: elbowLift,
                                          wristMid: geo.wristMid, wristMidY: wristMidY)
            }
            framesAtTarget = atTarget ? framesAtTarget + 1 : 0
            guard framesAtTarget >= confirmFrames,
                  t - phaseStart >= minPhaseDuration else { return events }
            framesAtTarget = 0
            phaseStart = t
            if waitingForBottom {
                reachedBottom(at: t, lift: geo.lift, elbowLift: geo.elbowLift,
                              shoulderY: geo.shouldersExtrapolated ? nil : geo.shoulderY, events: &events)
            } else {
                reachedTop(at: t, angle: angle,
                           topRef: (geo.lift, geo.wristMid, geo.shoulderWidth, geo.shoulderY), events: &events)
            }
        }
        return events
    }

    /// Shoulder-free TOP judgement: the shoulders (and head) have left the
    /// frame — routine with the phone close — but both forearms are in view.
    private func topWithoutShoulders(tilt: Double, elbowLift: Double, wristMid: Vec,
                                     wristMidY: Double, at t: TimeInterval,
                                     events: inout [TrackerEvent]) {
        guard let ref = topRef else {
            framesAtTarget = 0
            return
        }
        let atTop = forearmsSayTop(tilt: tilt, elbowLift: elbowLift,
                                   wristMid: wristMid, wristMidY: wristMidY)
        framesAtTarget = atTop ? framesAtTarget + 1 : 0
        guard framesAtTarget >= confirmFrames,
              t - phaseStart >= minPhaseDuration else { return }
        framesAtTarget = 0
        phaseStart = t
        // The angle isn't measurable; record the lockout as the tier's top
        // bar and keep the previous top's shoulder geometry as the reference.
        reachedTop(at: t, angle: topAngle,
                   topRef: (ref.lift, wristMid, ref.shoulderWidth, ref.shoulderY), events: &events)
    }

    /// Both forearms near-vertical, elbows risen back relative to the
    /// confirmed bottom, hands still planted on the floor.
    private func forearmsSayTop(tilt: Double, elbowLift: Double, wristMid: Vec,
                                wristMidY: Double) -> Bool {
        guard let ref = topRef, let bottomElbowLift, bottomElbowLift > 0 else { return false }
        guard wristMidY <= alignWristMaxY, elbowLift > 0 else { return false }
        let drift = Vec.distance(wristMid, ref.wrist) / max(ref.shoulderWidth, 1)
        return abs(tilt) <= topForearmTilt
            && elbowLift >= bottomElbowLift * topElbowRise
            && drift <= maxWristDrift
    }

    private func reachedBottom(at t: TimeInterval, lift: Double, elbowLift: Double,
                               shoulderY: Double?, events: inout [TrackerEvent]) {
        waitingForBottom = false
        state.target = .rest
        bottomTime = t
        bottomLift = lift
        bottomShoulderY = shoulderY
        bottomElbowLift = elbowLift
        events.append(.half)
    }

    private func reachedTop(at t: TimeInterval, angle: Double,
                            topRef newRef: (lift: Double, wrist: Vec, shoulderWidth: Double, shoulderY: Double),
                            events: inout [TrackerEvent]) {
        state.count += 1
        recordRep(angle: angle, at: t)
        topRef = newRef
        bottomLift = nil
        bottomShoulderY = nil
        bottomElbowLift = nil
        repMaxAngle = -.infinity
        waitingForBottom = true
        state.target = .peak
        events.append(.rep(state.count))
    }

    /// Anti-cheat geometry for an endpoint frame: the hands stayed planted
    /// on the floor, the elbows really travelled, and the shoulders really
    /// dropped / rose.
    private func bodyMatches(_ g: PushupFeatures.Geometry, bottom: Bool,
                             angle: Double, wristMidY: Double) -> Bool {
        guard let ref = topRef, ref.shoulderWidth > 1, ref.lift > 1 else { return false }
        guard wristMidY <= alignWristMaxY, g.elbowLift > 0 else { return false }
        let drift = Vec.distance(g.wristMid, ref.wrist) / ref.shoulderWidth
        guard drift <= maxWristDrift else { return false }
        // The elbows: a real bend and a real straightening, every rep.
        let swing = bottom ? repMaxAngle - angle : angle - repMinAngle
        guard swing >= minSwing else { return false }
        // The shoulders. Cut off by the top of the picture they are a guess
        // and cannot gate; the elbows and the planted hands decide alone.
        if g.shouldersExtrapolated { return true }
        let needed = minDrop * ref.lift
        if bottom {
            return ref.shoulderY - g.shoulderY >= needed
        } else {
            guard let low = bottomShoulderY else { return true }
            return g.shoulderY - low >= riseShare * needed
        }
    }

    private func beginCounting(at t: TimeInterval, geometry geo: PushupFeatures.Geometry) {
        topRef = (geo.lift, geo.wristMid, geo.shoulderWidth, geo.shoulderY)
        bottomLift = nil
        bottomShoulderY = nil
        bottomElbowLift = nil
        repMaxAngle = -.infinity
        phase = .counting
        waitingForBottom = true
        state.isTracking = true
        state.aligning = false
        state.target = .peak
        state.cue = .go
        alignStart = nil
        framesAtTarget = 0
        phaseStart = t
        armsLostSince = nil
        descentStart = t
        bottomTime = nil
        repMinAngle = .infinity
        lockoutOpen = false
    }

    // MARK: - Form capture

    /// Tracks the deepest point of the current rep and the lockout of the
    /// rep that was just counted.
    private func trackForm(angle: Double) {
        if lockoutOpen {
            if angle >= topAngle, let i = repForms.indices.last {
                repForms[i].lockoutAngle = max(repForms[i].lockoutAngle, angle)
            } else {
                lockoutOpen = false   // the next descent has begun
            }
        }
        // Depth is tracked through the WHOLE rep: the deepest point usually
        // comes after the bottom is confirmed, not before.
        if angle < repMinAngle { repMinAngle = angle }
    }

    private func recordRep(angle: Double, at t: TimeInterval) {
        let bottom = bottomTime ?? t
        repForms.append(RepForm(
            index: repForms.count + 1,
            bottomAngle: repMinAngle.isFinite ? repMinAngle : bottomAngle,
            lockoutAngle: angle,
            descent: max(0, bottom - descentStart),
            ascent: max(0, t - bottom)))
        descentStart = t
        bottomTime = nil
        repMinAngle = .infinity
        lockoutOpen = true
    }

    private func returnToAlignment() {
        phase = .aligning
        waitingForBottom = false
        state.isTracking = false
        state.aligning = false
        state.target = .rest
        alignStart = nil
        framesAtTarget = 0
        medianWindow.removeAll()
        smoothedAngle = nil
        armsLostSince = nil
        topRef = nil
        bottomLift = nil
        bottomShoulderY = nil
        bottomElbowLift = nil
        repMaxAngle = -.infinity
    }
}

// MARK: - Feature extraction

/// Reduces a pose to the few arm numbers the pushup machine needs, with the
/// per-joint gates the field testing settled on. Stateful only for joint
/// coasting (a joint solidly seen a moment ago bridges a brief dropout).
struct PushupFeatures {
    /// Body geometry in PIXELS (y up), for the anti-cheat checks.
    struct Geometry {
        /// Shoulder midpoint height above the wrist midpoint.
        var lift: Double
        var wristMid: Vec
        var shoulderWidth: Double
        /// Shoulder midpoint height in the picture (pixels, y up).
        var shoulderY: Double
        /// Elbow midpoint height above the wrist midpoint.
        var elbowLift: Double
        /// One or both shoulders were placed by the model OUTSIDE the frame.
        /// The angle is still usable; `lift` is a guess and must not gate.
        var shouldersExtrapolated: Bool
    }

    struct Sample {
        /// BOTH arms fully tracked: elbow + wrist in frame on each side and
        /// the shoulders available (in frame or extrapolated just outside).
        var elbowsVisible = false
        /// Both elbows and both wrists in frame — shoulders may be gone.
        var forearmsVisible = false
        /// Mean shoulder–elbow–wrist angle over both arms, degrees.
        var elbowAngle: Double?
        var shoulderMidX: Double?
        var wristMidY: Double?
        var geometry: Geometry?
        /// Mean OUTWARD tilt of the forearms from vertical, degrees.
        var forearmTilt: Double?
        /// Elbow midpoint height above the wrist midpoint, pixels.
        var elbowLift: Double?
        /// Wrist midpoint in pixels.
        var wristMidPx: Vec?
        var time: TimeInterval = 0
    }

    /// 0.3 matches Google's MoveNet samples and is kept for the ELBOWS — the
    /// joints the whole design hangs on.
    private let minConfidence = 0.3
    /// Wrists blend into the floor, so the model is less sure of them.
    private let wristMinConfidence = 0.22
    /// Shoulders the model has to EXTRAPOLATE (cut off at the top of a
    /// close setup) score lower by nature.
    private let extrapolatedShoulderMinConfidence = 0.18
    /// How far outside the frame an extrapolated shoulder may be placed.
    private let shoulderOutMargin = 0.45
    /// Wrists may sit a hair outside the bottom edge.
    private let wristOutMargin = 0.04
    /// A joint solidly tracked this recently keeps its last position
    /// through a momentary dropout.
    private let jointCoast: TimeInterval = 0.75
    private var lastSeen: [Joint: (loc: Vec, t: TimeInterval)] = [:]

    /// Normalized location (x, y in 0…1, y up) — NOT aspect corrected; the
    /// pixel conversions below do that explicitly, as the original did.
    private func inFrame(_ p: Vec, margin: Double = -0.005) -> Bool {
        (-margin...(1 + margin)).contains(p.x) && (-margin...(1 + margin)).contains(p.y)
    }

    mutating func extract(_ frame: PoseFrame) -> Sample {
        var sample = Sample()
        sample.time = frame.time
        let now = frame.time
        let width = frame.width, height = frame.height

        func raw(_ j: Joint) -> (loc: Vec, conf: Double) {
            let k = frame[j]
            return (Vec(x: k.x, y: k.y), k.score)
        }

        /// A joint that must be IN the frame to count. Momentary dropouts
        /// coast on the last position.
        func joint(_ name: Joint, minConfidence: Double, margin: Double = -0.005) -> Vec? {
            let r = raw(name)
            if r.conf > minConfidence {
                if inFrame(r.loc, margin: margin) {
                    lastSeen[name] = (r.loc, now)
                    return r.loc
                }
                return nil   // out of frame: no coasting, it is really gone
            }
            if let last = lastSeen[name], now - last.t <= jointCoast, now >= last.t {
                return last.loc
            }
            return nil
        }

        /// A shoulder: in frame at the normal bar, or EXTRAPOLATED by the
        /// model just outside it.
        func shoulder(_ name: Joint) -> (loc: Vec, extrapolated: Bool)? {
            if let p = joint(name, minConfidence: minConfidence) { return (p, false) }
            let r = raw(name)
            if r.conf > extrapolatedShoulderMinConfidence, inFrame(r.loc, margin: shoulderOutMargin) {
                return (r.loc, true)
            }
            return nil
        }

        func px(_ p: Vec) -> Vec { Vec(x: p.x * width, y: p.y * height) }

        func elbowAngle(shoulder: Vec, elbow: Vec, wrist: Vec) -> Double? {
            let s = px(shoulder) - px(elbow), w = px(wrist) - px(elbow)
            guard s.length > 1, w.length > 1 else { return nil }
            return Vec.angle(px(shoulder), px(elbow), px(wrist))
        }

        /// OUTWARD tilt of a forearm from vertical, degrees.
        func forearmTilt(elbow: Vec, wrist: Vec, outward: Double) -> Double? {
            let dx = (elbow.x - wrist.x) * width * outward
            let dy = (elbow.y - wrist.y) * height
            guard dy > 1 else { return nil }   // elbow not above the wrist at all
            return atan2(dx, dy) * 180 / .pi
        }

        let ls = shoulder(.leftShoulder), rs = shoulder(.rightShoulder)
        let le = joint(.leftElbow, minConfidence: minConfidence)
        let re = joint(.rightElbow, minConfidence: minConfidence)
        let lw = joint(.leftWrist, minConfidence: wristMinConfidence, margin: wristOutMargin)
        let rw = joint(.rightWrist, minConfidence: wristMinConfidence, margin: wristOutMargin)

        if let le, let re, let lw, let rw {
            let leftIsRight: Double = le.x > re.x ? 1 : -1
            if let lt = forearmTilt(elbow: le, wrist: lw, outward: leftIsRight),
               let rt = forearmTilt(elbow: re, wrist: rw, outward: -leftIsRight) {
                sample.forearmsVisible = true
                sample.forearmTilt = (lt + rt) / 2
                let elbowMid = px(Vec.mid(le, re)), wristMid = px(Vec.mid(lw, rw))
                sample.elbowLift = elbowMid.y - wristMid.y
                sample.wristMidPx = wristMid
                sample.wristMidY = (lw.y + rw.y) / 2
            }
        }

        if let ls, let rs, let le, let re, let lw, let rw,
           let leftAngle = elbowAngle(shoulder: ls.loc, elbow: le, wrist: lw),
           let rightAngle = elbowAngle(shoulder: rs.loc, elbow: re, wrist: rw) {
            sample.elbowsVisible = true
            sample.elbowAngle = (leftAngle + rightAngle) / 2
            sample.shoulderMidX = (ls.loc.x + rs.loc.x) / 2
            sample.wristMidY = (lw.y + rw.y) / 2
            let shoulderMid = px(Vec.mid(ls.loc, rs.loc))
            let elbowMid = px(Vec.mid(le, re)), wristMid = px(Vec.mid(lw, rw))
            sample.geometry = Geometry(lift: shoulderMid.y - wristMid.y,
                                       wristMid: wristMid,
                                       shoulderWidth: Vec.distance(px(ls.loc), px(rs.loc)),
                                       shoulderY: shoulderMid.y,
                                       elbowLift: elbowMid.y - wristMid.y,
                                       shouldersExtrapolated: ls.extrapolated || rs.extrapolated)
        }
        return sample
    }
}
