import Foundation

/// What a tracker wants the user to do or fix right now. The challenge
/// screen turns it into one short line on the status pill.
enum TrackerCue: Equatable {
    /// Counting, nothing to fix.
    case go
    /// Not enough of the body is in the picture: step back.
    case showWholeBody
    /// Body found but the feet are cut off.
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
    /// Exercise-specific resting value (jumping jacks: the foot spread the
    /// user naturally stands with).
    var restValue: Double = 0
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
    private let coast: TimeInterval = 0.2
    /// Scores below this are "not seen" for stabilizing purposes; trackers
    /// apply their own (higher) gates afterwards.
    private let seen = 0.15
    /// Two sightings further apart than this (normalized) don't corroborate
    /// each other. Generous: a hand in a fast jumping jack covers about
    /// half of this between two frames.
    private let agree = 0.14
    private var history: [[(x: Double, y: Double, score: Double, t: TimeInterval)]] =
        Array(repeating: [], count: Joint.allCases.count)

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
            switch recent.count {
            case 3:
                let xs = recent.map(\.x).sorted(), ys = recent.map(\.y).sorted()
                out.points[i] = Keypoint(x: xs[1], y: ys[1], score: score)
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
}

/// One rep exercise's geometry. Stateless apart from the tier it was built
/// with: `RepTracker` owns all timing, debouncing and bookkeeping.
protocol RepSpec {
    /// Consecutive frames a position must hold to register.
    var confirmFrames: Int { get }
    /// Minimum time between one end of the move and the other.
    var minPhase: TimeInterval { get }
    /// True when the rep counts at the PEAK (high knees: each knee drive);
    /// false when it counts on the return to rest (everything else).
    var countsAtPeak: Bool { get }
    /// The fastest a real body can change `progress`, in units per second.
    /// A reading that jumps faster than this is the pose model glitching
    /// (a joint mislabelled for a few frames), not the user moving.
    var maxRate: Double { get }
    /// Is the user in the start position, fully in view?
    func start(_ frame: PoseFrame) -> StartCheck
    /// Readings for this frame, one per channel; nil when the frame cannot
    /// be judged (needed joints missing).
    func read(_ frame: PoseFrame, _ cal: Calibration) -> [Reading]?
}

extension RepSpec {
    var countsAtPeak: Bool { false }
}

/// The generic rep counter: setup lock-in → alternate peak / rest, with
/// per-position debounce, a minimum phase time and "walked away" handling.
/// Only the two ENDPOINTS are ever judged; frames in between that cannot be
/// read are ignored and can never void a rep.
final class RepTracker: ExerciseTracking {
    private(set) var state = TrackerState()
    private(set) var repForms: [RepForm] = []
    var holdForm: HoldForm? { nil }

    private let spec: RepSpec
    /// How long the start pose must be held to lock in.
    private let alignHold: TimeInterval = 0.7
    /// While counting, the body may go unseen this long before setup restarts.
    private let abandonedAfter: TimeInterval = 4.0

    /// A start pose interrupted for less than this is still the same hold.
    private let alignGap: TimeInterval = 0.3
    /// Frames an "impossible" jump must persist before it is believed.
    private let jumpPatience = 4

    private var stabilizer = PoseStabilizer()
    private var cal = Calibration()
    private var alignStart: TimeInterval?
    private var lastReady: TimeInterval?
    private var lostSince: TimeInterval?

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
        toSetup()
    }

    private func toSetup() {
        state.isTracking = false
        state.aligning = false
        state.target = .rest
        alignStart = nil
        lastReady = nil
        lostSince = nil
        channels.removeAll()
    }

    func ingest(_ raw: PoseFrame, phoneSteady: Bool, voidRep: Bool) -> [TrackerEvent] {
        let frame = stabilizer.apply(raw)
        let t = frame.time
        var events: [TrackerEvent] = []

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

        guard state.isTracking else {
            switch spec.start(frame) {
            case .ready(let c):
                state.bodyVisible = true
                state.aligning = true
                state.cue = .holdStart
                if alignStart == nil { alignStart = t }
                lastReady = t
                if let s = alignStart, t - s >= alignHold {
                    cal = c
                    begin(at: t, frame: frame)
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
            }
            return events
        }

        guard let readings = spec.read(frame, cal), readings.count == channels.count else {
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
            if ch.samples.count < 900 { ch.samples.append((t, r.progress, r.extra)) }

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
                if ch.frames >= spec.confirmFrames, t - ch.phaseStart >= spec.minPhase {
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
    private let grace: TimeInterval = 0.7
    /// Frame gaps longer than this are not credited (camera hiccup).
    private let maxStep: TimeInterval = 0.25

    private var lastTime: TimeInterval?
    private var poseSince: TimeInterval?
    private var dropSince: TimeInterval?
    private var segment: Double = 0
    private var segments: [Double] = []
    private var sagSeconds: Double = 0
    private var pikeSeconds: Double = 0
    private var smoothedDeviation: Double?
    private var stabilizer = PoseStabilizer()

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
        segment = 0
        segments.removeAll()
        sagSeconds = 0
        pikeSeconds = 0
        smoothedDeviation = nil
        stabilizer.reset()
    }

    func ingest(_ raw: PoseFrame, phoneSteady: Bool, voidRep: Bool) -> [TrackerEvent] {
        let frame = stabilizer.apply(raw)
        let t = frame.time
        let dt = lastTime.map { min(max(0, t - $0), maxStep) } ?? 0
        lastTime = t
        var events: [TrackerEvent] = []

        let reading: HoldReading? = phoneSteady ? spec.read(frame) : nil
        let inPose = reading?.inPose ?? false
        state.bodyVisible = reading != nil

        if state.holding {
            // Credit the time, including a possible flicker; if the drop
            // turns out to be real the credited grace is taken back below.
            state.heldSeconds += dt
            segment += dt
            if inPose, let reading {
                dropSince = nil
                state.cue = track(deviation: reading.deviation, dt: dt)
            } else {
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
