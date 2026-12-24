import Foundation

/// What a tracker wants the user to do or fix right now. The challenge
/// screen turns it into one short line on the status pill.
enum TrackerCue: Equatable {
    /// Counting, nothing to fix.
    case go
    /// Not enough of the body is in the picture: step back.
    case showWholeBody
    /// Body found but nothing below the hips: the knees have to be in the
    /// picture (the feet do not). The name is historical.
    case showFeet
    /// The whole body is in view but tiny: too far from the phone.
    case comeCloser
    /// Pushups: both arms (elbows) must be in view.
    case showArms
    /// Standing moves with arms overhead: leave headroom.
    case roomOverhead
    /// Body in view, but not in the start position yet.
    case getInStart
    /// Start position matched: hold it for a beat.
    case holdStart
    /// Floor moves filmed from the side: the user is facing the phone.
    case sideOn
    /// Plank, clock still running: hips sagging / hips too high.
    case raiseHips
    case lowerHips
    /// Plank: the line is broken, so the clock is paused.
    case straighten
    /// Hold exercise: out of position, clock paused (progress is kept).
    case resting
    /// The phone itself is moving; nothing is judged.
    case phoneMoving
    /// Games: the face and shoulders have to be in the picture.
    case showFace
    /// Dancing: in the picture, but standing still, so the clock waits.
    case keepMoving
}

/// Which end of the move the user should reach NEXT. Drives the guide
/// figure: it always shows where to go, and flips the instant you get there.
enum PoseTarget: Equatable { case rest, peak }

/// The live, UI-facing state of a tracker.
struct TrackerState: Equatable {
    /// Setup finished; reps (or the hold clock) are live.
    var isTracking = false
    /// The start position is currently matched (setup lock-in in progress).
    var aligning = false
    /// This frame was judgeable.
    var bodyVisible = false
    var target: PoseTarget = .rest
    /// Reps counted so far.
    var count = 0
    /// Hold exercises: seconds accumulated so far (never resets on a break).
    var heldSeconds: Double = 0
    /// Hold exercises: the clock is running right now.
    var holding = false
    var cue: TrackerCue = .showWholeBody
}

enum TrackerEvent: Equatable {
    /// Setup locked in; counting begins.
    case started
    /// The far end of a rep was reached (the "ding").
    case half
    /// A rep was counted; the new total.
    case rep(Int)
    /// Hold: the clock started / resumed.
    case holdBegan
    /// Hold: the user dropped out of position; the clock paused.
    case holdPaused
    /// Tracking was lost for long enough that setup starts over.
    case lost
    /// The flying game: hit a pipe, back to zero.
    case crashed
}

/// A camera-free exercise tracker: feed it pose frames, read its state.
/// Everything that decides whether a rep counts lives behind this protocol,
/// so it can be driven by the camera, by the tests, or by the DEBUG pose
/// simulator with identical results.
protocol ExerciseTracking: AnyObject {
    var state: TrackerState { get }
    /// Per-rep measurements for the coach (rep exercises).
    var repForms: [RepForm] { get }
    /// Hold measurements for the coach (hold exercises).
    var holdForm: HoldForm? { get }
    /// - Parameters:
    ///   - phoneSteady: false while the phone itself is moving.
    ///   - voidRep: the movement was sustained or violent enough that a
    ///     half-finished rep must be thrown away.
    func ingest(_ frame: PoseFrame, phoneSteady: Bool, voidRep: Bool) -> [TrackerEvent]
    /// Forget all progress.
    func reset()
}

// MARK: - Calibration

/// What the setup pose taught us about this user in this spot: their size in
/// the picture, where the floor is, where they stand. Every later judgement
/// is relative to it, which is what makes the thresholds independent of
/// body proportions and of how far away the phone is.
struct Calibration {
    /// The exercise's length unit (standing thigh, torso…), frame heights.
    var scale: Double = 1
    /// Image height of the feet (the floor line under the user).
    var floorY: Double = 0
    /// Reference height above `floorY` of the tracked point while standing.
    var height: Double = 1
    /// Where the user is (hip or ankle midpoint).
    var anchor = Vec(x: 0, y: 0)
    /// Shoulder width.
    var width: Double = 1
    /// Shoulder-to-hip length.
    var torso: Double = 1
    /// The user faces the camera (as opposed to standing side-on).
    var frontal = true
    /// The feet were really in the picture when the user was measured, so
    /// `floorY` is where they stood. False when it had to be worked out
    /// from the knees (feet below the bottom of the frame): the floor line
    /// is then an estimate, and nothing may be judged against it.
    var feet = true
    /// Exercise-specific resting value (jumping jacks: the foot spread the
    /// user naturally stands with).
    var restValue: Double = 0
    /// How straight the legs were (thigh ÷ shin, by height in the picture;
    /// about 1 standing tall, less with the knees bent). Unlike everything
    /// above it does not change with distance, so two calibrations can be
    /// compared by it. 0 = not measured.
    var straight: Double = 0
    /// Thigh ÷ torso, by image length. Like `straight` it is independent
    /// of distance, and unlike it the feet need not be in view — so it can
    /// still tell a crouch from standing when the ankles are cut off.
    /// 0 = not measured.
    var upright: Double = 0
    /// Image height of the shoulders at setup (standing moves).
    var top: Double = 0
}

enum StartCheck {
    case ready(Calibration)
    case adjust(TrackerCue)
}

// MARK: - Keypoint stabilizer

/// Cleans the raw keypoint stream before a tracker reads it:
///
///   • a joint is only believed once two sightings agree. With three recent
///     sightings the median is used (so a single hallucinated frame — the
///     model occasionally teleports a joint with a confident score — is
///     simply outvoted); with two, they must be near each other; a lone
///     sighting after a gap waits one frame for company. The cost is one
///     frame of lag; the gain is that no single frame can ever move a rep;
///   • a joint that was solidly seen a moment ago coasts through a brief
///     low-confidence flicker instead of making the whole frame unreadable.
///
/// The memory is short (`coast`): long enough to bridge flicker, far too
/// short to invent a position for a limb that has really moved.
struct PoseStabilizer {
    private let coast: TimeInterval
    /// Scores below this are "not seen" for stabilizing purposes; trackers
    /// apply their own (higher) gates afterwards.
    private let seen = 0.15
    /// Two sightings further apart than this (normalized) don't corroborate
    /// each other. Generous: a hand in a fast jumping jack covers about
    /// half of this between two frames.
    private let agree: Double
    private var history: [[(x: Double, y: Double, score: Double, t: TimeInterval)]] =
        Array(repeating: [], count: Joint.allCases.count)

    /// - Parameter agree: 0.14 is the field-tuned pushup value. The other
    ///   exercises pass a looser one: up close, or when the phone drops
    ///   frames, a hand in a jumping jack covers more than 0.14 between two
    ///   sightings and would be discarded exactly when it matters.
    /// - Parameter coast: how long a joint that drops out keeps its last
    ///   position. 0.2 s is the pushup value; the other exercises pass
    ///   more — mid-rep a hand or a foot blurs out for a few frames, and
    ///   that must not interrupt someone who is plainly still exercising.
    init(agree: Double = 0.14, coast: TimeInterval = 0.2) {
        self.agree = agree
        self.coast = coast
    }

    mutating func reset() {
        history = Array(repeating: [], count: Joint.allCases.count)
    }

    mutating func apply(_ frame: PoseFrame) -> PoseFrame {
        var out = frame
        let t = frame.time
        for i in frame.points.indices {
            let k = frame.points[i]
            history[i].removeAll { t - $0.t > coast || $0.t > t }
            if k.score >= seen {
                history[i].append((k.x, k.y, k.score, t))
                if history[i].count > 3 { history[i].removeFirst() }
            }
            let recent = history[i]
            let score = k.score >= seen ? k.score : (recent.last?.score ?? k.score)
            if k.score < seen, recent.count >= 2, let joint = Joint(rawValue: i) { out.coasting.insert(joint) }
            switch recent.count {
            case 3:
                // Three sightings no two of which corroborate each other
                // are not a sighting: the middle x of one and the middle y
                // of another is a place the joint was never seen at. (Two
                // wild guesses in a row would otherwise hold a knee "up"
                // for exactly the two frames a rep needs.)
                func near(_ a: Int, _ b: Int) -> Bool {
                    abs(recent[a].x - recent[b].x) <= agree && abs(recent[a].y - recent[b].y) <= agree
                }
                if near(0, 1) || near(1, 2) || near(0, 2) {
                    let xs = recent.map(\.x).sorted(), ys = recent.map(\.y).sorted()
                    out.points[i] = Keypoint(x: xs[1], y: ys[1], score: score)
                } else {
                    out.points[i] = .missing
                }
            case 2:
                let a = recent[0], b = recent[1]
                if abs(a.x - b.x) <= agree, abs(a.y - b.y) <= agree {
                    out.points[i] = Keypoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2, score: score)
                } else {
                    out.points[i] = .missing
                }
            default:
                out.points[i] = .missing
            }
        }
        return out
    }
}

// MARK: - Presence

/// "Is anybody there?", judged on the RAW frames (the stabilizer lets a
/// joint coast on an old score, which is exactly what must not be trusted
/// here). A person has to be seen on two frames running; after that a
/// frame or two of motion blur doesn't make them vanish.
struct PresenceGate {
    private var run = 0
    private var lastSeen: TimeInterval?

    mutating func reset() {
        run = 0
        lastSeen = nil
    }

    /// - Parameter exercising: counting is under way. Getting started
    ///   needs a body that is clearly there; once someone IS exercising,
    ///   parts of them dropping out for a moment is normal and they are
    ///   given a full second before they count as gone.
    mutating func check(_ raw: PoseFrame, exercising: Bool) -> Bool {
        run = raw.hasPerson ? run + 1 : 0
        if run >= 2 { lastSeen = raw.time }
        guard let lastSeen, raw.time >= lastSeen else { return false }
        return raw.time - lastSeen <= (exercising ? 1.0 : 0.35)
    }
}

// MARK: - Rep exercises

/// What one frame says about one moving "channel" (the whole body for most
/// exercises; one leg each for high knees).
struct Reading {
    /// How far into the move, in the exercise's own absolute units
    /// (0 = rest; what 1 means is documented per spec).
    var progress: Double
    /// This frame is at (or past) the far end the tier demands.
    var atPeak: Bool
    /// This frame is back at the start.
    var atRest: Bool
    /// Optional exercise-specific form number (sampled at the peak).
    var extra: Double? = nil
    /// The user is not where they were measured (walked toward or away
    /// from the phone, stepped aside). Such frames can't be the far end of
    /// a rep — and they are the one reason to measure the user again.
    var displaced = false
}

/// One rep exercise's geometry. Stateless apart from the tier it was built
/// with: `RepTracker` owns all timing, debouncing and bookkeeping.
protocol RepSpec {
    /// Consecutive frames the far end must hold to register.
    var confirmFrames: Int { get }
    /// Consecutive frames the START position must hold to register (the
    /// rep counts on this one). Usually one more than the far end: the
    /// far end is where leniency belongs, and the extra frame here is what
    /// stops a reading hovering around the far end from flickering down
    /// into "back at rest" on the model's noise alone.
    var restFrames: Int { get }
    /// Minimum time between one end of the move and the other.
    var minPhase: TimeInterval { get }
    /// True when the rep counts at the PEAK (high knees: each knee drive);
    /// false when it counts on the return to rest (everything else).
    var countsAtPeak: Bool { get }
    /// The fastest a real body can change `progress`, in units per second.
    /// A reading that jumps faster than this is the pose model glitching
    /// (a joint mislabelled for a few frames), not the user moving.
    var maxRate: Double { get }
    /// How long the start pose must be seen before counting begins.
    var alignHold: TimeInterval { get }
    /// The start pose must also be held STILL before counting begins
    /// (everything measured against it would be wrong otherwise). False
    /// only for moves whose rules barely lean on the setup measurements.
    var steadyStart: Bool { get }
    /// Measure the user again whenever they stand still between reps.
    /// False for the fast moves: there is no standing still in them, and
    /// their rules are relative to the body as it is in each frame anyway.
    var remeasures: Bool { get }
    /// Is the user in the start position, fully in view?
    func start(_ frame: PoseFrame) -> StartCheck
    /// Readings for this frame, one per channel; nil when the frame cannot
    /// be judged (needed joints missing).
    func read(_ frame: PoseFrame, _ cal: Calibration) -> [Reading]?
}

extension RepSpec {
    var countsAtPeak: Bool { false }
    var restFrames: Int { confirmFrames + 1 }
    var alignHold: TimeInterval { 0.4 }
    var steadyStart: Bool { true }
    var remeasures: Bool { true }
}

/// The generic rep counter: setup lock-in → alternate peak / rest, with
/// per-position debounce, a minimum phase time and "walked away" handling.
/// Only the two ENDPOINTS are ever judged; frames in between that cannot be
/// read are ignored and can never void a rep.
final class RepTracker: ExerciseTracking {
    #if DEBUG
    /// Test hook: every setup lock-in, re-measurement and rep, with the
    /// calibration in force. Nil in the app.
    nonisolated(unsafe) static var trace: ((String) -> Void)?
    private func trace(_ what: String, _ t: TimeInterval) {
        guard let hook = Self.trace else { return }
        hook(String(format: "%8.2f %@  scale %.4f floor %.4f height %.4f anchor (%.3f, %.3f) top %.4f straight %.2f upright %.2f",
                    t, what, cal.scale, cal.floorY, cal.height, cal.anchor.x, cal.anchor.y, cal.top, cal.straight, cal.upright))
    }
    #else
    private func trace(_ what: String, _ t: TimeInterval) {}
    #endif
    private(set) var state = TrackerState()
    private(set) var repForms: [RepForm] = []
    var holdForm: HoldForm? { nil }

    private let spec: RepSpec
    /// While counting, the body may go unseen this long before setup restarts.
    private let abandonedAfter: TimeInterval = 4.0

    /// A start pose interrupted for less than this is still the same hold.
    private let alignGap: TimeInterval = 0.45
    /// Frames an "impossible" jump must persist before it is believed.
    private let jumpPatience = 4

    private var stabilizer = PoseStabilizer(agree: 0.24, coast: 0.4)
    private var presence = PresenceGate()
    private var cal = Calibration()
    private var alignStart: TimeInterval?
    private var lastReady: TimeInterval?
    private var lostSince: TimeInterval?
    /// Since when every channel has read at rest (or displaced); see the
    /// re-measurement below.
    private var calmSince: TimeInterval?

    /// Recent sightings of the start pose, for `settled`.
    private var sightings: [(t: TimeInterval, c: Calibration)] = []
    private let settleFor: TimeInterval = 0.4

    private struct Channel {
        var waitingPeak = true
        var frames = 0
        var phaseStart: TimeInterval = 0
        var lastRest: TimeInterval = 0
        var peakTime: TimeInterval?
        /// Every reading since the last rest: the rep's depth, tempo and
        /// extras are all measured from this at the end of the rep.
        var samples: [(t: TimeInterval, p: Double, extra: Double?)] = []
        /// Last believed reading, for the impossible-jump check.
        var lastProgress: Double?
        var lastTime: TimeInterval = 0
        var jumps = 0
        /// Index into `repForms` of the rep this channel is still refining
        /// (peak-counted reps keep measuring until the limb comes down).
        var openForm: Int?
    }
    private var channels: [Channel] = []

    init(spec: RepSpec) {
        self.spec = spec
    }

    func reset() {
        state = TrackerState()
        repForms.removeAll()
        stabilizer.reset()
        presence.reset()
        toSetup()
    }

    private func toSetup() {
        state.isTracking = false
        state.aligning = false
        state.target = .rest
        alignStart = nil
        lastReady = nil
        lostSince = nil
        sightings.removeAll()
        channels.removeAll()
        bestStraight = 0
        bestUpright = 0
        calmSince = nil
    }

    /// The user's measurements, once they have stood STILL in the start
    /// pose for a moment — averaged over that moment, so no single frame
    /// decides them.
    ///
    /// Field report: "squats are completely broken, it's not counting".
    /// The measurements used to be taken from one frame, 0.4 s after the
    /// body first came into view — which is while the user is still
    /// stepping back from the phone they just propped up. Everything after
    /// that was judged against a body a different size in a different
    /// place: the screen said it was tracking, and no rep could ever count.
    /// - Parameters:
    ///   - window: how long the user must have been still. Locking in
    ///     uses a short one (people don't stand to attention for long);
    ///     re-measuring mid-session uses a longer, stricter one, so that
    ///     a slow rep passing through the standing pose on its way up or
    ///     down is never mistaken for standing still.
    ///   - tolerance: how far (in standing heights) the first half of the
    ///     window may differ from the second.
    private func settled(_ c: Calibration, at t: TimeInterval,
                         window: TimeInterval = 0.4, tolerance: Double = 0.04) -> Calibration? {
        sightings.removeAll { t - $0.t > settleKeep || $0.t > t }
        sightings.append((t, c))
        let recent = sightings.filter { t - $0.t <= window + 0.15 }
        guard let first = recent.first, t - first.t >= window, recent.count >= 6 else { return nil }
        func mean<S: Sequence>(_ s: S, _ value: (Calibration) -> Double) -> Double
            where S.Element == (t: TimeInterval, c: Calibration) {
            var sum = 0.0, n = 0.0
            for e in s { sum += value(e.c); n += 1 }
            return n > 0 ? sum / n : 0
        }
        let height = mean(recent) { $0.height }
        guard height > 0.01 else { return nil }
        // Still = the first half of the moment looks like the second half.
        let half = recent.count / 2
        let before = recent[..<half], after = recent[half...]
        let slack = tolerance * height
        for (value, factor) in [({ $0.height }, 1.0), ({ $0.floorY }, 1.0), ({ $0.scale }, 1.0),
                                ({ $0.anchor.x }, 2.0), ({ $0.anchor.y }, 1.0)]
            as [((Calibration) -> Double, Double)] {
            guard abs(mean(before, value) - mean(after, value)) <= slack * factor else { return nil }
        }
        var out = c
        out.scale = mean(recent) { $0.scale }
        out.floorY = mean(recent) { $0.floorY }
        out.height = height
        out.anchor = Vec(x: mean(recent) { $0.anchor.x }, y: mean(recent) { $0.anchor.y })
        out.width = mean(recent) { $0.width }
        out.torso = mean(recent) { $0.torso }
        out.top = mean(recent) { $0.top }
        out.feet = recent.allSatisfy { $0.c.feet }
        out.straight = recent.contains { $0.c.straight <= 0 } ? 0 : mean(recent) { $0.straight }
        out.upright = recent.contains { $0.c.upright <= 0 } ? 0 : mean(recent) { $0.upright }
        return out
    }

    /// How long sightings are kept: the longest `settled` window plus slack.
    private let settleKeep: TimeInterval = 1.0
    /// Re-measuring: still for most of a second, to within 2% of standing
    /// height — a six-second squat still moves twice that in the time.
    private let remeasureWindow: TimeInterval = 0.8
    private let remeasureTolerance = 0.02

    /// The straightest the legs have been seen this session — the reference
    /// a fresh measurement must match, so re-measuring can never ratchet
    /// the "standing" pose down into a crouch one small bend at a time.
    private var bestStraight = 0.0
    private var bestUpright = 0.0

    /// Is this fresh standing measurement as upright as the user has been?
    /// A stance with the knees clearly more bent than that is a pause part
    /// way into a rep, not a new standing position.
    private func asUpright(_ fresh: Calibration) -> Bool {
        if fresh.straight > 0, bestStraight > 0, fresh.straight < 0.93 * bestStraight { return false }
        if fresh.upright > 0, bestUpright > 0, fresh.upright < 0.9 * bestUpright { return false }
        return true
    }

    private func noteUpright(_ c: Calibration) {
        bestStraight = max(bestStraight, c.straight)
        bestUpright = max(bestUpright, c.upright)
    }

    /// The picture itself changed shape (an iPad re-levelling its camera
    /// as it is moved): every keypoint jumps, so nothing seen before can be
    /// trusted. Setup starts over; earned reps are kept.
    private var lastSize: (w: Double, h: Double)?

    private func pictureTurned(_ raw: PoseFrame) -> Bool {
        defer { lastSize = (raw.width, raw.height) }
        guard let last = lastSize else { return false }
        return last.w != raw.width || last.h != raw.height
    }

    func ingest(_ raw: PoseFrame, phoneSteady: Bool, voidRep: Bool) -> [TrackerEvent] {
        var events: [TrackerEvent] = []
        if pictureTurned(raw) {
            stabilizer.reset()
            presence.reset()
            if state.isTracking {
                toSetup()
                events.append(.lost)
            } else {
                alignStart = nil
                lastReady = nil
                sightings.removeAll()
            }
        }
        let frame = stabilizer.apply(raw)
        let t = frame.time

        guard phoneSteady else {
            state.cue = .phoneMoving
            state.aligning = false
            alignStart = nil
            lastReady = nil
            for i in channels.indices { channels[i].frames = 0 }
            if voidRep, state.isTracking {
                toSetup()
                events.append(.lost)
            }
            return events
        }

        // Nothing is judged — not the start pose, not a rep — unless the
        // frame as a whole looks like a person.
        let present = presence.check(raw, exercising: state.isTracking)

        guard state.isTracking else {
            switch present ? spec.start(frame) : .adjust(.showWholeBody) {
            case .ready(let c):
                state.bodyVisible = true
                state.aligning = true
                state.cue = .holdStart
                if alignStart == nil { alignStart = t }
                lastReady = t
                let still = settled(c, at: t)
                if let s = alignStart, t - s >= spec.alignHold,
                   let measured = spec.steadyStart ? still : c {
                    cal = measured
                    noteUpright(measured)
                    begin(at: t, frame: frame)
                    trace("started", t)
                    events.append(.started)
                }
            case .adjust(let cue):
                // A one- or two-frame flicker doesn't restart the hold.
                if let ready = lastReady, t - ready <= alignGap { return events }
                state.bodyVisible = [.getInStart, .roomOverhead, .sideOn, .comeCloser].contains(cue)
                state.aligning = false
                state.cue = cue
                alignStart = nil
                lastReady = nil
                sightings.removeAll()
            }
            return events
        }

        // People shuffle about between reps — a step back, a step toward
        // the phone. Whenever they are standing still in the start pose
        // again, measure them again, so the next rep is judged against
        // where they are NOW. Never mid-rep (no channel at its far end),
        // and never against a stance with the knees clearly more bent than
        // the straightest seen so far (pausing part way down a slow squat
        // is not "standing" — and judged against the LAST measurement
        // instead of the best, each small bend would pass and the standing
        // pose would ratchet down into a crouch, so that no rep could ever
        // reach the far end again).
        //
        // The rep's own samples are kept across a re-measurement: the
        // change is small by construction (the user is standing still in
        // both), and wiping them here used to leave every rep's record
        // starting part way into its descent, so the coach read "never
        // quite stood up" on people who had.
        let current = present ? spec.read(frame, cal) : nil
        // "Calm" = no channel is at the far end of its move, for the whole
        // settle window. One noisy frame reading "not quite at the far
        // end" used to be enough to re-measure a hover as the new standing
        // pose — and since a re-measurement moves the start position to
        // where the user is NOW, that made the hover "back at rest", and
        // the half rep already confirmed on the way down was counted.
        if let current, current.allSatisfy({ !$0.atPeak }) {
            if calmSince == nil { calmSince = t }
        } else {
            calmSince = nil
        }
        if spec.remeasures, present, case .ready(let c) = spec.start(frame) {
            // Between reps the usual short stillness will do. While a half
            // rep is pending, re-measuring voids it (below), so the user
            // must be unmistakably standing still — not slowly rising.
            let pending = channels.contains { !$0.waitingPeak }
            let window = pending ? remeasureWindow : settleFor
            if let fresh = settled(c, at: t, window: window, tolerance: pending ? remeasureTolerance : 0.04),
               channels.allSatisfy({ $0.waitingPeak || t - $0.phaseStart > 2 }),
               let calm = calmSince, t - calm >= window,
               asUpright(fresh) {
                cal = fresh
                noteUpright(fresh)
                trace("remeasured", t)
                for i in channels.indices {
                    channels[i].lastProgress = nil
                    // A half rep still waiting for its return is void: the
                    // user has moved and stood still somewhere that is not
                    // the start of that rep. (They either walked off mid-rep
                    // or are hovering; either way the rep did not happen.)
                    if !channels[i].waitingPeak {
                        channels[i].waitingPeak = true
                        channels[i].frames = 0
                        channels[i].phaseStart = t
                        channels[i].peakTime = nil
                        channels[i].openForm = nil
                        channels[i].samples.removeAll(keepingCapacity: true)
                    }
                }
            }
        } else {
            sightings.removeAll()
        }

        guard present, let readings = current, readings.count == channels.count else {
            state.bodyVisible = false
            state.cue = .showWholeBody
            for i in channels.indices { channels[i].frames = 0 }
            if lostSince == nil { lostSince = t }
            if let lost = lostSince, t - lost > abandonedAfter {
                toSetup()
                events.append(.lost)
            }
            return events
        }
        lostSince = nil
        state.bodyVisible = true
        state.cue = .go

        for i in channels.indices {
            let r = readings[i]
            var ch = channels[i]
            // A jump no body could make is skipped — unless it persists, in
            // which case it is the truth (tracking re-acquired after a gap).
            if let last = ch.lastProgress,
               abs(r.progress - last) > spec.maxRate * max(t - ch.lastTime, 1.0 / 60),
               ch.jumps < jumpPatience {
                ch.jumps += 1
                channels[i] = ch
                continue
            }
            ch.jumps = 0
            ch.lastProgress = r.progress
            ch.lastTime = t
            // A long rest between reps must not fill the record and freeze
            // it: the oldest readings go, the rep that follows is kept.
            if ch.samples.count >= 900 { ch.samples.removeFirst(ch.samples.count - 600) }
            ch.samples.append((t, r.progress, r.extra))

            if ch.waitingPeak {
                ch.frames = r.atPeak ? ch.frames + 1 : 0
                if ch.frames >= spec.confirmFrames, t - ch.phaseStart >= spec.minPhase {
                    ch.frames = 0
                    ch.phaseStart = t
                    ch.waitingPeak = false
                    ch.peakTime = t
                    if spec.countsAtPeak {
                        state.count += 1
                        let m = Self.measure(ch.samples)
                        repForms.append(RepForm(index: repForms.count + 1,
                                                descent: 0, ascent: 0,
                                                depth: m?.depth, rest: m?.rest, extra: m?.extra))
                        ch.openForm = repForms.count - 1
                        events.append(.rep(state.count))
                    } else {
                        events.append(.half)
                    }
                }
            } else {
                ch.frames = r.atRest ? ch.frames + 1 : 0
                if ch.frames >= spec.restFrames, t - ch.phaseStart >= spec.minPhase {
                    ch.frames = 0
                    ch.phaseStart = t
                    ch.waitingPeak = true
                    let peak = ch.peakTime ?? t
                    let m = Self.measure(ch.samples)
                    let out = m?.out ?? max(0, peak - ch.lastRest)
                    let back = m?.back ?? max(0, t - peak)
                    if spec.countsAtPeak {
                        // The count registered on the way up; now that the
                        // limb is down again the whole rep can be measured.
                        if let open = ch.openForm, repForms.indices.contains(open) {
                            repForms[open].descent = out
                            repForms[open].ascent = back
                            repForms[open].depth = m?.depth ?? repForms[open].depth
                        }
                    } else {
                        state.count += 1
                        repForms.append(RepForm(index: repForms.count + 1,
                                                descent: out, ascent: back,
                                                depth: m?.depth, rest: m?.rest, extra: m?.extra))
                        trace("rep \(state.count) (depth \(m.map { String(format: "%.2f", $0.depth) } ?? "?"))", t)
                        events.append(.rep(state.count))
                    }
                    ch.openForm = nil
                    ch.lastRest = t
                    ch.peakTime = nil
                    ch.samples.removeAll(keepingCapacity: true)
                }
            }
            channels[i] = ch
        }

        // The figure shows the peak while ANY channel is still heading
        // there; for single-channel moves that is simply the next endpoint.
        state.target = channels.contains(where: { !$0.waitingPeak }) && !spec.countsAtPeak
            ? .rest : .peak
        return events
    }

    /// Everything the coach wants to know about one rep, measured from its
    /// readings once it is over:
    ///
    ///   • `depth` / `rest` — the far and near extremes, taken from a
    ///     3-reading running median so one wild frame can't set them;
    ///   • `out` / `back` — time spent travelling between 15% and 85% of
    ///     the rep's own range. Pauses at either end and the tier's
    ///     threshold don't enter into it, so "you're dropping into each
    ///     rep" means exactly that;
    ///   • `extra` — the exercise's extra form number at the deepest point.
    private static func measure(_ samples: [(t: TimeInterval, p: Double, extra: Double?)])
        -> (depth: Double, rest: Double, out: Double, back: Double, extra: Double?)? {
        guard samples.count >= 3 else { return nil }
        var smooth: [Double] = []
        smooth.reserveCapacity(samples.count)
        for i in samples.indices {
            let a = samples[max(0, i - 1)].p, b = samples[i].p, c = samples[min(samples.count - 1, i + 1)].p
            smooth.append(max(min(a, b), min(max(a, b), c)))
        }
        guard let lo = smooth.min(), let hi = smooth.max(), let top = smooth.firstIndex(of: hi) else { return nil }
        // The extra nearest the deepest point that has a value.
        var extra: Double?
        for offset in 0..<samples.count {
            if top - offset >= 0, let e = samples[top - offset].extra { extra = e; break }
            if top + offset < samples.count, let e = samples[top + offset].extra { extra = e; break }
        }
        guard hi - lo > 1e-6 else { return (hi, lo, 0, 0, extra) }
        let near = lo + 0.15 * (hi - lo), far = lo + 0.85 * (hi - lo)
        guard let firstFar = smooth.firstIndex(where: { $0 >= far }),
              let lastFar = smooth.lastIndex(where: { $0 >= far }) else { return (hi, lo, 0, 0, extra) }
        let start = smooth[..<firstFar].lastIndex(where: { $0 <= near }) ?? 0
        let end = smooth[lastFar...].firstIndex(where: { $0 <= near }) ?? samples.count - 1
        return (hi, lo,
                max(0, samples[firstFar].t - samples[start].t),
                max(0, samples[end].t - samples[lastFar].t),
                extra)
    }

    private func begin(at t: TimeInterval, frame: PoseFrame) {
        let n = spec.read(frame, cal)?.count ?? 1
        channels = (0..<n).map { _ in
            var c = Channel()
            c.phaseStart = t
            c.lastRest = t
            return c
        }
        state.isTracking = true
        state.aligning = false
        state.target = .peak
        state.cue = .go
        alignStart = nil
        lostSince = nil
    }
}

// MARK: - Hold exercises

/// What one frame says about a held position.
struct HoldReading {
    /// The position is good enough for the clock to run.
    var inPose: Bool
    /// Signed form deviation (plank: hip offset from the shoulder–heel line,
    /// positive = hips high), when measurable.
    var deviation: Double?
    /// What to tell the user (a correction while in pose, or how to get in).
    var cue: TrackerCue
}

protocol HoldSpec {
    /// Deviation below this (while in pose) is "sagging" / above is "piked".
    var sagBelow: Double { get }
    var pikeAbove: Double { get }
    func read(_ frame: PoseFrame) -> HoldReading?
}

/// The hold clock. Time ACCUMULATES: dropping out of position pauses the
/// clock and getting back in resumes it — nothing is ever reset, so a
/// 60-second plank can be done as 25 + 20 + 15 with rests.
final class HoldTracker: ExerciseTracking {
    private(set) var state = TrackerState()
    var repForms: [RepForm] { [] }

    private let spec: HoldSpec
    /// The pose must be held this long before the clock (re)starts — a
    /// stumble through the position on the way down must not tick.
    private let enterAfter: TimeInterval = 0.4
    /// A dropout shorter than this is a tracking flicker, not a break.
    private let grace: TimeInterval = 1.0
    /// Frame gaps longer than this are not credited (camera hiccup).
    private let maxStep: TimeInterval = 0.25

    private var lastTime: TimeInterval?
    private var poseSince: TimeInterval?
    private var dropSince: TimeInterval?
    /// Consecutive in-pose frames since the last one that was not.
    private var backFrames = 0
    private var segment: Double = 0
    private var segments: [Double] = []
    private var sagSeconds: Double = 0
    private var pikeSeconds: Double = 0
    private var smoothedDeviation: Double?
    private var stabilizer = PoseStabilizer(agree: 0.24, coast: 0.4)
    private var presence = PresenceGate()

    init(spec: HoldSpec) {
        self.spec = spec
        state.target = .peak
    }

    var holdForm: HoldForm? {
        var all = segments
        if segment > 0 { all.append(segment) }
        guard state.heldSeconds > 0 else { return nil }
        return HoldForm(total: state.heldSeconds, segments: all,
                        sagSeconds: sagSeconds, pikeSeconds: pikeSeconds)
    }

    func reset() {
        state = TrackerState()
        state.target = .peak
        lastTime = nil
        poseSince = nil
        dropSince = nil
        backFrames = 0
        segment = 0
        segments.removeAll()
        sagSeconds = 0
        pikeSeconds = 0
        smoothedDeviation = nil
        stabilizer.reset()
        presence.reset()
    }

    /// See `RepTracker.pictureTurned`.
    private var lastSize: (w: Double, h: Double)?

    func ingest(_ raw: PoseFrame, phoneSteady: Bool, voidRep: Bool) -> [TrackerEvent] {
        if let last = lastSize, last.w != raw.width || last.h != raw.height {
            // The picture changed shape: nothing seen before can be trusted.
            stabilizer.reset()
            presence.reset()
            poseSince = nil
        }
        lastSize = (raw.width, raw.height)
        let frame = stabilizer.apply(raw)
        let t = frame.time
        let dt = lastTime.map { min(max(0, t - $0), maxStep) } ?? 0
        lastTime = t
        var events: [TrackerEvent] = []

        let present = presence.check(raw, exercising: state.holding)
        let reading: HoldReading? = phoneSteady && present ? spec.read(frame) : nil
        let inPose = reading?.inPose ?? false
        state.bodyVisible = reading != nil

        if state.holding {
            // Credit the time, including a possible flicker; if the drop
            // turns out to be real the credited grace is taken back below.
            state.heldSeconds += dt
            segment += dt
            if inPose, let reading {
                // One frame that reads "in position" in the middle of a
                // rest is the model's noise, not the user getting back up:
                // it takes two running to call the drop off. (Otherwise a
                // single flicker restarted the grace period, and a short
                // rest on the floor was credited in full.)
                backFrames += 1
                if backFrames >= 2 { dropSince = nil }
                state.cue = track(deviation: reading.deviation, dt: dt)
            } else {
                backFrames = 0
                if dropSince == nil { dropSince = t }
                if let d = dropSince, t - d >= grace || (voidRep && !phoneSteady) {
                    let refund = min(segment, t - d)
                    state.heldSeconds = max(0, state.heldSeconds - refund)
                    segment -= refund
                    if segment > 0.05 { segments.append(segment) }
                    segment = 0
                    state.holding = false
                    dropSince = nil
                    poseSince = nil
                    smoothedDeviation = nil
                    events.append(.holdPaused)
                }
            }
        } else {
            if inPose {
                if poseSince == nil { poseSince = t }
                state.aligning = true
                state.cue = .holdStart
                if let s = poseSince, t - s >= enterAfter {
                    state.holding = true
                    state.aligning = false
                    state.cue = .go
                    let first = !state.isTracking
                    state.isTracking = true
                    events.append(first ? .started : .holdBegan)
                }
            } else {
                poseSince = nil
                state.aligning = false
            }
        }

        if !state.holding, !state.aligning {
            if !phoneSteady {
                state.cue = .phoneMoving
            } else if let reading {
                // Once the clock has run, "out of position" reads as a rest
                // unless the spec has something more specific to say.
                state.cue = (state.isTracking && reading.cue == .getInStart) ? .resting : reading.cue
            } else {
                state.cue = .showWholeBody
            }
        }
        return events
    }

    /// Log the form deviation for the coach and return the live correction
    /// (the clock keeps running — these are nudges, not penalties). The
    /// deviation is smoothed, so a cue needs about half a second of real
    /// sag or pike to appear and cannot flicker frame to frame.
    private func track(deviation: Double?, dt: Double) -> TrackerCue {
        guard let deviation else { return .go }
        let s = smoothedDeviation.map { 0.85 * $0 + 0.15 * deviation } ?? deviation
        smoothedDeviation = s
        if s < spec.sagBelow {
            sagSeconds += dt
            return .raiseHips
        }
        if s > spec.pikeAbove {
            pikeSeconds += dt
            return .lowerHips
        }
        return .go
    }
}
