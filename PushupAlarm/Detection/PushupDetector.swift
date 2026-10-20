import Foundation
import AVFoundation
import Combine
import CoreMedia
import CoreImage
import CoreML
import CoreMotion
import Vision

/// The body position the on-screen dotted silhouette is currently asking the
/// user to reach.
enum SilhouettePose: Equatable {
    /// Plank with arms extended — the start (and end) of every rep.
    case top
    /// Chest lowered, elbows bent — the bottom of the rep.
    case bottom
}

/// Detection v4.2 — silhouette-guided, endpoint-only, elbow-angle driven.
///
/// The camera faces the user head-on, opened at its **widest possible field
/// of view** (widest front-camera format + minimum zoom) so both elbows fit
/// in frame from a pushup distance. Reps are counted by a deterministic
/// position state machine driven by MoveNet Thunder (Core ML, run through
/// Vision's `VNCoreMLRequest` — see `FrameProcessor`):
///
/// 1. **Align** — a dotted silhouette of the TOP position is shown. The user
///    fits into it: BOTH elbows in view, arms relatively straight, centered,
///    hands low. Holding that for `alignHold` seconds arms the counter — no
///    GO button.
/// 2. **Count** — the silhouette immediately switches to the BOTTOM
///    position. Reaching it flips the silhouette back to TOP; returning to
///    the top counts exactly one rep and flips it to BOTTOM again.
///    top → bottom → top, always in that order.
///
/// ## The position metric: elbow angle
///
/// Position is judged by the mean **elbow angle** (shoulder–elbow–wrist,
/// averaged over both arms, computed in pixel space so the image's aspect
/// ratio doesn't distort it):
///
///   • TOP    = angle ≥ `topAngle` — "relatively straight" (a true lockout
///              is ~170–180°).
///   • BOTTOM = angle ≤ `bottomAngle` — part of the way from straight to a
///              true 90° pushup bottom.
///
/// Both thresholds come from the alarm's `Difficulty` (see
/// `Difficulty.thresholds`): Beginner is the most lenient, Advanced demands
/// a near-lockout top and a deeper bottom. Everything else — the silhouette
/// positions, debounce, and timing — is identical across tiers.
///
/// ## Only the two ENDPOINTS are judged
///
/// Nothing between the top and the bottom is ever evaluated. While counting,
/// the detector is simply *waiting* for the next endpoint (bottom, then top,
/// alternating). Frames where the arms can't be tracked — routine when the
/// head drops and the face disappears mid-rep — are ignored: they can
/// never void a rep,
/// because tracking the motion in between is not a requirement. The user is
/// sent back to the alignment step only after a long continuous absence
/// (`abandonedAfter`), i.e. when they have clearly walked away.
///
/// Robustness layers: per-joint confidence gating, a 5-frame median
/// prefilter + EMA on the angle, per-boundary frame debounce, and a minimum
/// phase duration.
///
/// ## Anti-cheat (v4.3)
///
/// The elbow angle alone can be faked: waving/curling the arms, or holding
/// the phone and shaking it until the pose model hallucinates bent and
/// straight arms. v4.3 adds three independent checks, all of which must
/// pass for a frame to count toward an endpoint:
///
/// 1. **Phone must be still** (`CMMotionManager`). The phone is supposed to
///    be propped on the floor; any real rotation or acceleration makes every
///    frame unjudgeable until it settles, and shaking mid-count voids the
///    half-finished rep (back to alignment; earned reps are kept).
/// 2. **Hands stay planted.** The wrist midpoint may not wander more than
///    `maxWristDrift` shoulder-widths from where it was at the last top.
///    Curls, waving, and air-pushups all move the hands.
/// 3. **Shoulders actually travel.** At the bottom, the vertical
///    shoulder-to-wrist distance must have shrunk to ≤ `bottomDropRatio` of
///    the last top's; back at the top it must have grown by ≥
///    `topRiseRatio` from the bottom's. Bending only the elbows (without the
///    body dropping) can't satisfy this. Head-on with the phone on the
///    floor, a real half-depth rep shrinks this distance to roughly 30–60%,
///    so the bars are lenient for honest reps.
///
/// MoveNet is also now fed an aspect-correct (letterboxed) square, as
/// Google's reference pipeline does, instead of a frame stretched to 1:1.
///
/// ## Robustness (v4.4)
///
/// Field testing on other people's phones found reps going uncounted even
/// with both arms plainly in view, in two distinct ways, both fixed here:
///
/// 1. **Distance.** The full frame was letterboxed into MoveNet's 256×256
///    input, so a user a couple of metres back was a few dozen pixels tall
///    and the arm joints fell below the confidence gate. `FrameProcessor`
///    now runs Google's reference **person crop**: once the arms are found,
///    every following frame is cropped to a square around them (with
///    margin) before inference, so the user fills the model's input at any
///    distance. The crop re-centres each frame and falls back to the full
///    frame after a short run of misses.
/// 2. **The top with the phone close.** Near the phone, pushing back up to
///    straight arms lifts the shoulders (and head) OUT of the top of the
///    frame — and a frame without both shoulders was unjudgeable, so the
///    bottom registered and the top never did. The rule is now the one the
///    user actually cares about: **the BOTTOM needs the body in view; the
///    TOP needs only straight arms.** Shoulders that MoveNet places just
///    outside the frame (it extrapolates — and the crop is padded so there
///    is room to) are accepted for the angle; and when the shoulders are not
///    available at all, a shoulder-free top signal takes over: both forearms
///    standing near-vertical (elbow straight above the wrist, no flare).
///
/// The anti-cheat geometry is kept but loosened so it can no longer eat
/// honest reps: the hand-drift allowance is wider, the shoulder-travel
/// ratios are gentler and are skipped when the shoulders were extrapolated
/// or when the arm swing on this rep is plainly a pushup, and a brief phone
/// bump only pauses judging — only sustained or violent movement voids the
/// half-finished rep.
@MainActor
final class PushupDetector: ObservableObject {
    // MARK: - Published state

    @Published var repCount = 0
    @Published var targetReps = 10
    @Published var isFinished = false
    /// The position the silhouette overlay should currently display.
    @Published private(set) var silhouette: SilhouettePose = .top
    /// True while the user is matching the top silhouette during alignment
    /// (drives the overlay's highlight so they can see the lock-in happening).
    @Published private(set) var isAligned = false
    /// True once alignment completed and reps are being counted.
    @Published private(set) var isTracking = false
    /// Both elbows (with their shoulders and wrists) are currently tracked.
    /// Drives the always-visible "elbows in view" indicator. Informational
    /// only — it does NOT gate reps: only the two endpoint positions are
    /// judged, and mid-rep dropouts are expected and harmless.
    @Published private(set) var elbowsVisible = false
    /// False while the phone itself is moving (it should be propped still).
    /// While false no frame is judged; shown on the status pill.
    @Published private(set) var phoneSteady = true
    /// The live capture session driving the camera preview; nil until the
    /// camera starts (and after stop).
    @Published private(set) var session: AVCaptureSession?
    /// Camera access is denied or restricted, so pushups can't be counted.
    /// The challenge view uses this to explain why the camera is needed and
    /// to offer a user-initiated route to Settings plus a no-camera fallback.
    @Published private(set) var cameraDenied = false
    /// Per-rep form measurements for this session (Milestone 12: form
    /// feedback). Appended as each rep is counted; `FormAnalyzer` turns them
    /// into the report shown on the alarm list. Never gates counting.
    /// Deliberately NOT `@Published`: it is mutated on every judgeable frame
    /// (lockout tracking) and only read once, when the report is delivered.
    private(set) var repForms: [RepForm] = []

    // MARK: - Tuning

    /// Mean elbow angle at or above this reads as the TOP position. Set per
    /// difficulty in `configure` (Standard = 140°).
    private var topAngle: CGFloat = Difficulty.standard.thresholds.top
    /// Mean elbow angle at or below this reads as the BOTTOM position. Set
    /// per difficulty in `configure` (Standard = 118°).
    private var bottomAngle: CGFloat = Difficulty.standard.thresholds.bottom
    /// How long the top position must be held to finish alignment.
    private let alignHold: TimeInterval = 0.6
    /// Horizontal band (normalized) the shoulder midpoint must sit in to
    /// count as "inside the silhouette".
    private let alignXBand: ClosedRange<CGFloat> = 0.28...0.72
    /// Wrists must sit in the lower half of the frame (hands planted low),
    /// in Vision's y-up coordinates. Checked at alignment AND on every
    /// endpoint frame of every rep (v4.5): hands that leave the floor band
    /// mid-rep — "air pushups" with the hands lifted off the floor — never
    /// reach a position.
    private let alignWristMaxY: CGFloat = 0.55
    /// A boundary condition must hold this many consecutive frames.
    private let confirmFrames = 3
    /// Minimum time between reaching one position and the next.
    private let minPhaseDuration: TimeInterval = 0.30
    /// While counting, the arms may go untracked for this long before we
    /// assume the user walked away and return to alignment. Deliberately far
    /// longer than any mid-rep dropout — those are expected and ignored.
    private let abandonedAfter: TimeInterval = 4.0
    /// Phone motion above either bar means "the phone is being moved".
    /// A propped phone reads ~0; a floor knock from a heavy rep reads a
    /// short blip; deliberate shaking is well above both for a while.
    private let maxRotationRate: Double = 0.9      // rad/s
    private let maxUserAcceleration: Double = 0.35 // g
    /// After the last motion spike, frames stay unjudgeable this long.
    private let motionSettle: TimeInterval = 0.4
    /// Movement that lasts longer than this mid-count (the phone is being
    /// handled, not nudged) voids the half-finished rep. A knock or a slip
    /// of the prop is far shorter and only pauses judging.
    private let sustainedMotion: TimeInterval = 0.8
    /// Movement this violent is never an accident: voids immediately.
    private let violentRotationRate: Double = 3.0   // rad/s
    private let violentAcceleration: Double = 1.0   // g
    /// Wrist midpoint may move at most this many shoulder-widths from its
    /// position at the last confirmed top (hands are planted on the floor).
    /// Wide: wrists on a floor they blend into jitter by a lot, and a real
    /// pushup moves the hands by nothing — curls and waving move them by
    /// several widths.
    private let maxWristDrift: CGFloat = 1.0
    /// Bottom: shoulder-to-wrist height must be ≤ this × the last top's.
    /// Near the phone, perspective shrinks this travel to almost nothing
    /// (the shoulders come closer as they drop), so only a token drop is
    /// demanded; the elbow angle carries the real decision.
    private let bottomDropRatio: CGFloat = 0.93
    /// Top: shoulder-to-wrist height must be ≥ this × the last bottom's.
    private let topRiseRatio: CGFloat = 1.05
    /// An elbow-angle swing this large within one rep (top → bottom → top,
    /// hands planted) is a pushup on its own; the travel checks are waived.
    private let decisiveSwing: CGFloat = 45
    /// Shoulder-free TOP (shoulders out of frame): both forearms must stand
    /// within this many degrees of vertical — elbow straight above the
    /// wrist, no outward flare.
    private let topForearmTilt: CGFloat = 22
    /// …and the elbows must have risen back above the wrists by at least
    /// this factor relative to the bottom (a flared bottom lowers them).
    private let topElbowRise: CGFloat = 1.25

    // MARK: - Internal state

    private enum Phase { case aligning, counting }
    private var phase: Phase = .aligning

    private var processor: FrameProcessor?
    private var isStarting = false
    /// The in-flight `start()` task, so `stop()` can cancel a camera start
    /// that hasn't finished yet (e.g. a quick appear → disappear).
    private var startTask: Task<Void, Never>?
    private let videoQueue = DispatchQueue(label: "pushup.camera", qos: .userInitiated)

    private var alignStart: TimeInterval?
    private var medianWindow: [CGFloat] = []
    private var smoothedAngle: CGFloat?
    private var framesAtTarget = 0
    private var phaseStart: TimeInterval = 0
    /// When the arms dropped out of tracking mid-count; nil while tracked.
    private var armsLostSince: TimeInterval?

    // Anti-cheat state (v4.3).
    private let motion = CMMotionManager()
    /// Uptime until which the phone counts as moving.
    private var unsteadyUntil: TimeInterval = 0
    /// When the current run of movement began; nil while steady.
    private var motionSince: TimeInterval?
    /// Set when the current run of movement is long or violent enough to
    /// void the half-finished rep; consumed on the next frame.
    private var motionVoidsRep = false
    /// Body geometry at the last confirmed top (or at alignment).
    private var topRef: (lift: CGFloat, wrist: CGPoint, shoulderWidth: CGFloat)?
    /// Shoulder-to-wrist height at the last confirmed bottom.
    private var bottomLift: CGFloat?
    /// Elbow-above-wrist height at the last confirmed bottom (for the
    /// shoulder-free top).
    private var bottomElbowLift: CGFloat?
    /// Highest smoothed angle seen since the last top (for `decisiveSwing`).
    private var repMaxAngle: CGFloat = -.infinity

    // Form capture (M12). All relative measurements — see `RepForm`.
    /// When the current descent began (the previous top, or counting start).
    private var descentStart: TimeInterval = 0
    /// When the current rep's bottom was confirmed; nil while descending.
    private var bottomTime: TimeInterval?
    /// Deepest smoothed angle seen on the current rep.
    private var repMinAngle: CGFloat = .infinity
    /// Running left−right difference over frames near the bottom.
    private var asymSum: CGFloat = 0
    private var asymCount = 0
    /// True while the just-counted rep's top lockout is still being measured.
    private var lockoutOpen = false

    // MARK: - Control

    /// `difficulty` sets the two endpoint thresholds; `exercise` currently
    /// has a single case (pushup) and is accepted so the call site is ready
    /// for more.
    func configure(targetReps: Int, difficulty: Difficulty, exercise: Exercise = .pushup) {
        self.targetReps = targetReps
        let t = difficulty.thresholds
        topAngle = t.top
        bottomAngle = t.bottom
    }

    func start() {
        guard session == nil, !isStarting else { return }
        isStarting = true
        startMotion()
        startTask = Task {
            // Shows the system prompt only if it hasn't been asked yet;
            // otherwise this just reports the standing status. A denial is
            // respected — we surface `cameraDenied` for the UI to explain
            // in context, and never route to Settings ourselves.
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            guard !Task.isCancelled else { return }
            cameraDenied = !granted
            guard granted else {
                isStarting = false
                return
            }
            let processor = FrameProcessor { [weak self] sample in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        self.ingest(sample)
                    }
                }
            }
            self.processor = processor
            let queue = videoQueue
            let built = await Task.detached(priority: .userInitiated) {
                Self.makeSession(processor: processor, queue: queue)
            }.value
            guard !Task.isCancelled, self.processor === processor else { return }
            guard let built else {
                isStarting = false
                return
            }
            await Task.detached(priority: .userInitiated) {
                built.startRunning()
            }.value
            guard !Task.isCancelled, self.processor === processor else {
                // stop() ran while the camera was starting: tear down the
                // session we just built instead of leaking a running camera.
                Task.detached { built.stopRunning() }
                return
            }
            session = built
            isStarting = false
        }
    }

    func stop() {
        startTask?.cancel()
        startTask = nil
        motion.stopDeviceMotionUpdates()
        if let session {
            Task.detached { session.stopRunning() }
        }
        session = nil
        processor = nil
        isStarting = false
    }

    /// Forget all progress (e.g. when the app is backgrounded mid-challenge).
    func reset() {
        repCount = 0
        isFinished = false
        repForms.removeAll()
        returnToAlignment()
    }

    // MARK: - Phone motion (anti-cheat)

    private func startMotion() {
        guard motion.isDeviceMotionAvailable, !motion.isDeviceMotionActive else { return }
        motion.deviceMotionUpdateInterval = 1.0 / 30
        motion.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
            guard let data else { return }
            let r = data.rotationRate, a = data.userAcceleration
            let rot = (r.x * r.x + r.y * r.y + r.z * r.z).squareRoot()
            let acc = (a.x * a.x + a.y * a.y + a.z * a.z).squareRoot()
            MainActor.assumeIsolated {
                self?.noteMotion(rotation: rot, acceleration: acc)
            }
        }
    }

    private func noteMotion(rotation: Double, acceleration: Double) {
        let now = ProcessInfo.processInfo.systemUptime
        if rotation > maxRotationRate || acceleration > maxUserAcceleration {
            unsteadyUntil = now + motionSettle
            if motionSince == nil { motionSince = now }
            // A brief bump — the prop slipping, a heavy rep knocking the
            // floor — merely pauses judging. Only HANDLING the phone (a
            // sustained run of movement) or an outright shake voids the rep.
            let sustained = now - (motionSince ?? now) >= sustainedMotion
            let violent = rotation > violentRotationRate || acceleration > violentAcceleration
            if sustained || violent { motionVoidsRep = true }
        } else if now >= unsteadyUntil {
            motionSince = nil
        }
        let steady = now >= unsteadyUntil
        if steady != phoneSteady { phoneSteady = steady }
    }

    // MARK: - Session construction (off-main)

    private nonisolated static func makeSession(processor: FrameProcessor,
                                                queue: DispatchQueue) -> AVCaptureSession? {
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera,
                                                   for: .video, position: .front),
              let input = try? AVCaptureDeviceInput(device: device) else { return nil }

        let session = AVCaptureSession()
        session.beginConfiguration()

        guard session.canAddInput(input) else { return nil }
        session.addInput(input)

        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings =
            [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        output.setSampleBufferDelegate(processor, queue: queue)
        guard session.canAddOutput(output) else { return nil }
        session.addOutput(output)

        // Widest possible view: find the largest field of view the front
        // camera offers (≤ 1080p, 30 fps capable), then — crucially — the
        // HIGHEST-resolution format that has it. Many formats share the same
        // widest FOV, including tiny ones (e.g. 352×288) that look blurry
        // blown up to full screen; picking by FOV alone can land on those.
        let candidates = device.formats.filter { format in
            let dims = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            return max(dims.width, dims.height) <= 1920
                && format.videoSupportedFrameRateRanges.contains { $0.maxFrameRate >= 30 }
        }
        let maxFOV = candidates.map(\.videoFieldOfView).max() ?? 0
        let widest = candidates
            .filter { $0.videoFieldOfView >= maxFOV - 0.1 }
            .max { a, b in
                let da = CMVideoFormatDescriptionGetDimensions(a.formatDescription)
                let db = CMVideoFormatDescriptionGetDimensions(b.formatDescription)
                return Int(da.width) * Int(da.height) < Int(db.width) * Int(db.height)
            }
        if let widest {
            session.sessionPreset = .inputPriority
            do {
                try device.lockForConfiguration()
                device.activeFormat = widest
                // 24 fps is plenty: the debounce is 3 frames against a
                // 0.30 s minimum phase, and every frame runs a Core ML pass.
                device.activeVideoMinFrameDuration = CMTime(value: 1, timescale: 24)
                device.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: 24)
                device.videoZoomFactor = device.minAvailableVideoZoomFactor
                device.unlockForConfiguration()
            } catch {
                session.sessionPreset = .hd1280x720
            }
        } else {
            session.sessionPreset = .hd1280x720
        }

        // The challenge UI is drawn landscape and the phone is propped on its
        // side (top of the phone to the LEFT), so rotate the DETECTION buffers
        // to match: Vision then sees the user upright — the same orientation
        // as the silhouette — and its normalized coordinates stay y-up
        // relative to the user, which the alignment gates below rely on.
        // ONLY this video-data connection is rotated; the on-screen preview
        // is a separate connection and is left completely alone.
        //
        // 180°, NOT 0°: the FRONT camera needs the opposite landscape
        // rotation from the back camera (the classic "selfie video comes out
        // upside down in landscape" gotcha). 90° was the portrait value that
        // worked when the phone stood vertically; rotating the phone a
        // quarter turn top-to-the-left moves the front camera to 180°.
        if let connection = output.connection(with: .video),
           connection.isVideoRotationAngleSupported(180) {
            connection.videoRotationAngle = 180
        }

        session.commitConfiguration()
        return session
    }

    // MARK: - Per-frame state machine (main actor)

    private func ingest(_ sample: FrameProcessor.PoseSample) {
        let t = sample.time

        // The status pill: green whenever this frame can judge the endpoint
        // we're waiting for. Waiting for the TOP, the forearms alone do.
        let armsUsable = sample.elbowsVisible
            || (phase == .counting && silhouette == .top && sample.forearmsVisible)
        if armsUsable != elbowsVisible { elbowsVisible = armsUsable }

        // Phone moving → nothing this frame says anything about the user.
        // A brief bump just pauses; sustained handling or a shake mid-count
        // voids the half-finished rep (earned reps stay).
        if ProcessInfo.processInfo.systemUptime < unsteadyUntil {
            if phase == .counting && !isFinished && motionVoidsRep {
                motionVoidsRep = false
                returnToAlignment()
            } else {
                if isAligned { isAligned = false }
                alignStart = nil
                framesAtTarget = 0
                medianWindow.removeAll()
                smoothedAngle = nil
            }
            return
        }
        motionVoidsRep = false

        // A judgeable frame needs both ARMS tracked: elbow + wrist in frame
        // on each side, and the shoulders either in frame or extrapolated by
        // the model just outside it. Anything less is simply IGNORED — only
        // the two endpoint positions matter, and this frame can't judge one.
        // (While waiting for the TOP, a frame with the elbows and wrists but
        // NO shoulders is still judged — see `topWithoutShoulders`.)
        if phase == .counting, !isFinished, silhouette == .top,
           !sample.elbowsVisible, sample.forearmsVisible,
           let tilt = sample.forearmTilt, let elbowLift = sample.elbowLift,
           let wristMid = sample.wristMidPx, let wristMidY = sample.wristMidY {
            armsLostSince = nil
            // No angle this frame: don't let pre-dropout angles blend into
            // the next shouldered frame.
            medianWindow.removeAll()
            smoothedAngle = nil
            topWithoutShoulders(tilt: tilt, elbowLift: elbowLift, wristMid: wristMid,
                                wristMidY: wristMidY, at: t)
            return
        }

        guard sample.elbowsVisible, let rawAngle = sample.elbowAngle,
              let shoulderMidX = sample.shoulderMidX,
              let wristMidY = sample.wristMidY,
              let geo = sample.geometry else {
            if isAligned { isAligned = false }
            alignStart = nil
            framesAtTarget = 0
            // Drop stale smoothing state so that when tracking resumes (at
            // the next endpoint) the fresh frames are judged on their own,
            // not blended with pre-dropout angles.
            medianWindow.removeAll()
            smoothedAngle = nil
            if phase == .counting {
                // Mid-rep dropouts (head down, face hidden) cost nothing: we
                // just keep waiting for the next endpoint. Only a LONG
                // continuous absence means the user actually left.
                if armsLostSince == nil { armsLostSince = t }
                if let lost = armsLostSince, t - lost > abandonedAfter {
                    returnToAlignment()
                }
            }
            return
        }
        armsLostSince = nil
        guard !isFinished else { return }

        // 5-frame median kills 1–2 frame joint hallucinations before they can
        // reach the state machine; the EMA then smooths what's left.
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
            if matched != isAligned { isAligned = matched }
            if matched {
                if alignStart == nil { alignStart = t }
                if let start = alignStart, t - start >= alignHold {
                    beginCounting(at: t, geometry: geo)
                }
            } else {
                alignStart = nil
            }

        case .counting:
            trackForm(angle: angle, left: sample.leftElbowAngle, right: sample.rightElbowAngle)
            if angle > repMaxAngle { repMaxAngle = angle }
            let angleAtTarget = (silhouette == .bottom) ? angle <= bottomAngle : angle >= topAngle
            var atTarget = angleAtTarget
                && bodyMatches(geo, for: silhouette, angle: angle, wristMidY: wristMidY)
            // Shoulders only guessed (cut off above the frame) while waiting
            // for the TOP: the angle is a guess too, so the forearms may
            // decide instead — exactly as they would with no shoulders.
            if !atTarget, silhouette == .top, geo.shouldersExtrapolated,
               let tilt = sample.forearmTilt, let elbowLift = sample.elbowLift {
                atTarget = forearmsSayTop(tilt: tilt, elbowLift: elbowLift,
                                          wristMid: geo.wristMid, wristMidY: wristMidY)
            }
            framesAtTarget = atTarget ? framesAtTarget + 1 : 0
            guard framesAtTarget >= confirmFrames,
                  t - phaseStart >= minPhaseDuration else { return }
            framesAtTarget = 0
            phaseStart = t
            if silhouette == .bottom {
                reachedBottom(at: t, angle: angle, lift: geo.lift, elbowLift: geo.elbowLift)
            } else {
                reachedTop(at: t, angle: angle,
                           topRef: (geo.lift, geo.wristMid, geo.shoulderWidth))
            }
        }
    }

    /// Shoulder-free TOP judgement (v4.4): the shoulders (and head) have left
    /// the frame — routine with the phone close — but both forearms are in
    /// view. Straight arms head-on put each elbow directly above its wrist;
    /// a flared bottom tilts the forearms outward and lowers the elbows. So:
    /// both forearms near-vertical, elbows risen back relative to the bottom,
    /// hands still planted.
    private func topWithoutShoulders(tilt: CGFloat, elbowLift: CGFloat, wristMid: CGPoint,
                                     wristMidY: CGFloat, at t: TimeInterval) {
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
        // bar (we know the arms are at least that straight) and keep the
        // previous top's shoulder geometry as the reference.
        reachedTop(at: t, angle: topAngle, topRef: (ref.lift, wristMid, ref.shoulderWidth))
    }

    /// The forearm-only TOP test: both forearms within `topForearmTilt` of
    /// vertical (|tilt| — a wide hand stance tucks the elbows slightly
    /// inward at the top, which is just as straight), the elbows risen back
    /// above the wrists by `topElbowRise` relative to the confirmed bottom,
    /// and the hands still planted on the floor (still in the floor band,
    /// still below the elbows). Needs a confirmed bottom to compare to.
    private func forearmsSayTop(tilt: CGFloat, elbowLift: CGFloat, wristMid: CGPoint,
                                wristMidY: CGFloat) -> Bool {
        guard let ref = topRef, let bottomElbowLift, bottomElbowLift > 0 else { return false }
        guard wristMidY <= alignWristMaxY, elbowLift > 0 else { return false }
        let dx = wristMid.x - ref.wrist.x, dy = wristMid.y - ref.wrist.y
        let drift = (dx * dx + dy * dy).squareRoot() / max(ref.shoulderWidth, 1)
        let ok = abs(tilt) <= topForearmTilt
            && elbowLift >= bottomElbowLift * topElbowRise
            && drift <= maxWristDrift
        return ok
    }

    private func reachedBottom(at t: TimeInterval, angle: CGFloat, lift: CGFloat, elbowLift: CGFloat) {
        // Bottom reached — the silhouette immediately becomes the top.
        silhouette = .top
        RepSounds.shared.bottom()   // ding! that bottom counted
        bottomTime = t
        bottomLift = lift
        bottomElbowLift = elbowLift
    }

    private func reachedTop(at t: TimeInterval, angle: CGFloat,
                            topRef newRef: (lift: CGFloat, wrist: CGPoint, shoulderWidth: CGFloat)) {
        // Back at the top: one full top → bottom → top cycle.
        repCount = min(repCount + 1, targetReps)
        recordRep(angle: angle, at: t)
        topRef = newRef
        bottomLift = nil
        bottomElbowLift = nil
        repMaxAngle = -.infinity
        RepSounds.shared.rep()      // check-off! one pushup done
        if repCount >= targetReps {
            isFinished = true
            stop()
        } else {
            silhouette = .bottom
        }
    }

    /// Anti-cheat geometry for an endpoint frame (see "Anti-cheat" above).
    /// The angle says the arms are bent/straight; this says the BODY did a
    /// pushup: hands stayed planted on the floor and the shoulders
    /// dropped/rose.
    ///
    /// v4.5 — hands ON THE FLOOR, on every endpoint frame: the wrists must
    /// still be in the floor band of the frame (`alignWristMaxY`) and below
    /// the elbows. Hands held up in the air with the arms bending — the
    /// "air pushup" — fail here even if the elbow angle swings perfectly.
    ///
    /// v4.4: the shoulder-travel ratios are skipped when the shoulders were
    /// extrapolated (their height is then a guess) and when the elbow swing
    /// on this rep is already decisive. The hand-drift and on-the-floor
    /// checks always apply.
    private func bodyMatches(_ g: FrameProcessor.Geometry, for target: SilhouettePose,
                             angle: CGFloat, wristMidY: CGFloat) -> Bool {
        guard let ref = topRef, ref.shoulderWidth > 1 else { return false }
        guard wristMidY <= alignWristMaxY, g.elbowLift > 0 else { return false }
        let dx = g.wristMid.x - ref.wrist.x, dy = g.wristMid.y - ref.wrist.y
        let drift = (dx * dx + dy * dy).squareRoot() / ref.shoulderWidth
        guard drift <= maxWristDrift else { return false }
        if g.shouldersExtrapolated { return true }
        switch target {
        case .bottom:
            if repMaxAngle - angle >= decisiveSwing { return true }
            return g.lift > 0 && g.lift <= ref.lift * bottomDropRatio
        case .top:
            if angle - repMinAngle >= decisiveSwing { return true }
            guard let bottomLift else { return false }
            return g.lift >= bottomLift * topRiseRatio
        }
    }

    private func beginCounting(at t: TimeInterval, geometry geo: FrameProcessor.Geometry) {
        topRef = (geo.lift, geo.wristMid, geo.shoulderWidth)
        bottomLift = nil
        bottomElbowLift = nil
        repMaxAngle = -.infinity
        phase = .counting
        isTracking = true
        isAligned = false
        alignStart = nil
        framesAtTarget = 0
        phaseStart = t
        armsLostSince = nil
        silhouette = .bottom
        descentStart = t
        bottomTime = nil
        repMinAngle = .infinity
        asymSum = 0
        asymCount = 0
        lockoutOpen = false
    }

    // MARK: - Form capture (M12)

    /// Called on every judgeable frame while counting. Tracks the deepest
    /// point of the current rep, the left/right split near the bottom, and
    /// the lockout of the rep that was just counted.
    private func trackForm(angle: CGFloat, left: CGFloat?, right: CGFloat?) {
        if lockoutOpen {
            if angle >= topAngle, let i = repForms.indices.last {
                repForms[i].lockoutAngle = max(repForms[i].lockoutAngle, Double(angle))
            } else {
                lockoutOpen = false   // the next descent has begun
            }
        }
        // Depth is tracked through the WHOLE rep (down and up): the deepest
        // point usually comes after the bottom is confirmed, not before.
        if angle < repMinAngle { repMinAngle = angle }
        if angle <= bottomAngle + 8, let left, let right {
            asymSum += left - right
            asymCount += 1
        }
    }

    /// The top was just confirmed: close out this rep's sample.
    private func recordRep(angle: CGFloat, at t: TimeInterval) {
        let bottom = bottomTime ?? t
        let sample = RepForm(
            index: repForms.count + 1,
            bottomAngle: Double(repMinAngle.isFinite ? repMinAngle : bottomAngle),
            bottomAsymmetry: asymCount > 0 ? Double(asymSum / CGFloat(asymCount)) : 0,
            lockoutAngle: Double(angle),
            descent: max(0, bottom - descentStart),
            ascent: max(0, t - bottom))
        repForms.append(sample)
        // Next rep starts now; keep measuring this rep's lockout meanwhile.
        descentStart = t
        bottomTime = nil
        repMinAngle = .infinity
        asymSum = 0
        asymCount = 0
        lockoutOpen = true
    }

    private func returnToAlignment() {
        phase = .aligning
        isTracking = false
        isAligned = false
        silhouette = .top
        alignStart = nil
        framesAtTarget = 0
        medianWindow.removeAll()
        smoothedAngle = nil
        armsLostSince = nil
        topRef = nil
        bottomLift = nil
        bottomElbowLift = nil
        repMaxAngle = -.infinity
    }
}

// MARK: - Frame processor (video queue)

/// Runs pose detection on each camera frame and reduces the pose to the few
/// numbers the state machine needs. Lives on the video queue; the detector
/// hops results back to the main actor.
///
/// ## Pose backend: MoveNet Thunder (Core ML) — the ONLY backend
///
/// MoveNet SinglePose Thunder (Google, Apache-2.0) is a fitness-focused pose
/// model with no face reliance, bundled as `MoveNetThunder.mlpackage`
/// (fp16 Core ML, runs on the Neural Engine through `VNCoreMLRequest`).
/// Output is 17 COCO keypoints as (y, x, score), y measured DOWNWARD from
/// the top-left, normalized to the model input; with `.scaleFill` cropping
/// the coordinates stay proportional to the original frame, so a simple
/// y-flip converts them to Vision's bottom-left convention (which the
/// downstream state machine uses).
///
/// There is deliberately NO fallback to Apple's
/// `VNDetectHumanBodyPoseRequest`: it anchors person detection on the FACE,
/// so with the head down (the normal way to do a pushup) it loses the body
/// or misplaces the arm joints — field logs showed the bottom position never
/// registering until the user looked up. Worse than no detection, because it
/// silently miscounts. The model ships inside the app bundle and runs fully
/// on-device (no network, no service), so the only possible failure is a
/// broken build: the model file missing or failing to compile/load. That is
/// deterministic per build, caught in QA, logged loudly here — and detection
/// simply reports nothing rather than degrading to Vision.
private final class FrameProcessor: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate,
                                    @unchecked Sendable {
    /// Body geometry in PIXELS (y up), for the anti-cheat checks.
    struct Geometry: Sendable {
        /// Shoulder midpoint height above the wrist midpoint.
        var lift: CGFloat
        var wristMid: CGPoint
        var shoulderWidth: CGFloat
        /// Elbow midpoint height above the wrist midpoint.
        var elbowLift: CGFloat
        /// One or both shoulders were placed by the model OUTSIDE the camera
        /// frame (head/shoulders cut off at the top). The angle is still
        /// usable; `lift` is a guess and must not gate anything.
        var shouldersExtrapolated: Bool
    }

    struct PoseSample: Sendable {
        /// BOTH arms fully tracked: elbow + wrist in frame on each side and
        /// the shoulders available (in frame or extrapolated just outside).
        var elbowsVisible = false
        /// Both elbows and both wrists in frame — the shoulders may be gone
        /// entirely. Enough to judge the TOP (straight arms) on its own.
        var forearmsVisible = false
        /// Mean shoulder–elbow–wrist angle over both arms, in degrees,
        /// computed in pixel space. Non-nil only when `elbowsVisible`.
        var elbowAngle: CGFloat?
        /// Per-arm angles (same frames as `elbowAngle`), for symmetry feedback.
        var leftElbowAngle: CGFloat?
        var rightElbowAngle: CGFloat?
        var shoulderMidX: CGFloat?
        var wristMidY: CGFloat?
        /// Non-nil only when `elbowsVisible`.
        var geometry: Geometry?
        /// Mean OUTWARD tilt of the two forearms from vertical, in degrees
        /// (0 = elbow straight above its wrist). Non-nil when `forearmsVisible`.
        var forearmTilt: CGFloat?
        /// Elbow midpoint height above the wrist midpoint, pixels; non-nil
        /// when `forearmsVisible`.
        var elbowLift: CGFloat?
        /// Wrist midpoint in pixels; non-nil when `forearmsVisible`.
        var wristMidPx: CGPoint?
        var time: TimeInterval = 0
    }

    private let onSample: (PoseSample) -> Void

    /// MoveNet, loaded once for the process. nil → broken build; detection
    /// reports nothing (no fallback).
    private static let movenetModel: VNCoreMLModel? = {
        guard let url = Bundle.main.url(forResource: "MoveNetThunder", withExtension: "mlmodelc") else {
            return nil
        }
        do {
            let config = MLModelConfiguration()
            config.computeUnits = .all
            return try VNCoreMLModel(for: try MLModel(contentsOf: url, configuration: config))
        } catch {
            return nil
        }
    }()

    /// COCO keypoint index for each joint the state machine tracks. (The
    /// `JointName` constants are reused purely as dictionary keys so the
    /// rest of the pipeline is backend-agnostic.)
    private static let cocoIndex: [(VNHumanBodyPoseObservation.JointName, Int)] = [
        (.leftShoulder, 5), (.rightShoulder, 6),
        (.leftElbow, 7),    (.rightElbow, 8),
        (.leftWrist, 9),    (.rightWrist, 10),
    ]

    /// MoveNet outputs a position for every joint on every frame, scored;
    /// below this the position is noise, not a detection. (MoveNet's scores
    /// stay meaningful with the face hidden, so a real gate is safe here.)
    /// 0.3 matches Google's MoveNet samples and is kept for the ELBOWS — the
    /// joints the whole design hangs on. Brief dips are bridged by
    /// `jointCoast`.
    private let movenetMinConfidence: Float = 0.3
    /// Wrists sit on a floor they often blend into (same colour, in
    /// shadow, half-covered by the fingers), so the model is less sure of
    /// them even when they are plainly there; with the person crop giving
    /// them real pixels, a slightly lower bar is safe.
    private let wristMinConfidence: Float = 0.22
    /// Shoulders the model has to EXTRAPOLATE (placed outside the camera
    /// frame — head and shoulders cut off at the top of a close setup)
    /// score lower by nature. Accepted at this bar as long as they are not
    /// wildly far out (`shoulderOutMargin`).
    private let extrapolatedShoulderMinConfidence: Float = 0.18
    /// How far outside the frame (normalized, per axis) an extrapolated
    /// shoulder may be placed and still be used for the angle.
    private let shoulderOutMargin: CGFloat = 0.45
    /// Wrists may sit a hair outside the frame (hands at the very bottom
    /// edge, which is exactly where planted hands end up).
    private let wristOutMargin: CGFloat = 0.04

    // ── Person crop (v4.4) ─────────────────────────────────────────────
    // Google's MoveNet reference pipeline doesn't feed the whole frame: it
    // crops to the person found on the previous frame so they fill the
    // model's 256×256 input, which is what makes the keypoints accurate at
    // ANY distance from the camera. Without it, a user two metres back is a
    // few dozen pixels tall after letterboxing and the arm joints fall
    // below the confidence gate — reps simply never register.
    //
    /// Square crop in ORIGINAL-FRAME pixels (origin bottom-left, y up). May
    /// extend past the frame; the overhang is padded black so the model has
    /// room to place shoulders that are cut off. nil → full-frame letterbox.
    private var cropRect: CGRect?
    /// Consecutive frames in which the arms were not found inside the crop.
    private var cropMisses = 0
    /// After this many misses the crop is dropped for the full frame (the
    /// user moved a lot, or walked off), so a stale crop can't lock us out.
    private let cropMaxMisses = 8
    /// The crop square's side is the arm bounding box's longer side × this,
    /// so the whole upper body (and a margin for the next move) fits.
    private let cropScale: CGFloat = 2.2
    /// Never crop tighter than this fraction of the frame's short edge:
    /// small crops amplify jitter and can clip the shoulders.
    private let cropMinFraction: CGFloat = 0.5
    /// The crop centre is eased toward each new target to stop it jumping.
    private let cropEase: CGFloat = 0.5

    /// ONE reusable MoveNet request. Building a new VNCoreMLRequest per
    /// frame leaked request state at 30 fps until jetsam killed the app.
    /// The video queue is serial, so reuse is safe.
    private let movenetRequest: VNCoreMLRequest? = {
        guard let model = FrameProcessor.movenetModel else { return nil }
        let r = VNCoreMLRequest(model: model)
        // The input handed to Vision is already a letterboxed SQUARE (see
        // `process`), so scaling it to the model's square input is
        // distortion-free — the aspect-correct input MoveNet was trained on.
        r.imageCropAndScaleOption = .scaleFill
        return r
    }()

    /// A joint that was solidly tracked (in frame) this recently keeps its
    /// last known position through a momentary dropout, so a few bad frames
    /// at the bottom of a rep can't kill the angle stream.
    private let jointCoast: TimeInterval = 0.75
    /// Last accepted (in-frame) position and timestamp per joint.
    private var lastSeen: [VNHumanBodyPoseObservation.JointName: (loc: CGPoint, t: TimeInterval)] = [:]
    init(onSample: @escaping (PoseSample) -> Void) {
        self.onSample = onSample
    }

    func captureOutput(_ output: AVCaptureOutput,
                       didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        // Core ML + Vision autorelease buffers on EVERY frame; this
        // background video queue never drains them on its own, so at 30 fps
        // they pile up until iOS kills the app ("Terminated due to memory
        // issue"). Drain them per frame.
        autoreleasepool { process(sampleBuffer) }
    }

    private func process(_ sampleBuffer: CMSampleBuffer) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        var sample = PoseSample()
        sample.time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        let width = CGFloat(CVPixelBufferGetWidth(pixelBuffer))
        let height = CGFloat(CVPixelBufferGetHeight(pixelBuffer))
        let now = sample.time

        // ── Model input: the person crop, or the letterboxed full frame ──
        // Either way MoveNet gets a black-padded SQUARE (undistorted), whose
        // origin in original-frame pixels (bottom-left, y up) is `origin`
        // and whose side is `side`; its normalized outputs are mapped back
        // through those two numbers below.
        let frameSquare = max(width, height)
        let fullFrame = CGRect(x: -(frameSquare - width) / 2,
                               y: -(frameSquare - height) / 2,
                               width: frameSquare, height: frameSquare)
        let input = cropRect ?? fullFrame
        let origin = input.origin, side = input.width
        let square = CIImage(cvPixelBuffer: pixelBuffer)
            .cropped(to: input)
            .transformed(by: CGAffineTransform(translationX: -origin.x, y: -origin.y))
            .composited(over: CIImage(color: .black))
            .cropped(to: CGRect(x: 0, y: 0, width: side, height: side))
        let handler = VNImageRequestHandler(ciImage: square, orientation: .up)

        // Raw joints in Vision's normalized convention (origin bottom-left,
        // y UP). Empty = nothing detected (or no model — broken build).
        var raw: [VNHumanBodyPoseObservation.JointName: (loc: CGPoint, conf: Float)] = [:]

        if let request = movenetRequest {
            try? handler.perform([request])
            // MoveNet's output is [1, 1, 17, 3]; refuse to index anything
            // else rather than trap on a mismatched model file.
            if let arr = (request.results?.first as? VNCoreMLFeatureValueObservation)?
                    .featureValue.multiArrayValue,
               arr.shape.count == 4 {
                func kp(_ k: Int, _ c: Int) -> Double {
                    arr[[0, 0, NSNumber(value: k), NSNumber(value: c)]].doubleValue
                }
                for (name, k) in Self.cocoIndex {
                    let y = kp(k, 0), x = kp(k, 1)
                    // Square coords (y-down) → original-frame pixels (y-up)
                    // → normalized to the frame.
                    let px = origin.x + CGFloat(x) * side
                    let pyUp = origin.y + (1 - CGFloat(y)) * side
                    raw[name] = (CGPoint(x: px / width, y: pyUp / height), Float(kp(k, 2)))
                }
            }
        }

        func inFrame(_ p: CGPoint, margin: CGFloat = -0.005) -> Bool {
            (-margin...(1 + margin)).contains(p.x) && (-margin...(1 + margin)).contains(p.y)
        }

        /// A joint that must be IN the frame to count (elbows; wrists with a
        /// hair of slack). Momentary dropouts coast on the last position.
        func joint(_ name: VNHumanBodyPoseObservation.JointName,
                   minConfidence: Float, margin: CGFloat = -0.005) -> CGPoint? {
            if let r = raw[name], r.conf > minConfidence {
                // A joint placed OUTSIDE the image is not "in view" — this
                // in-frame check, not the confidence gate, is what keeps the
                // elbows-in-frame rule strict.
                if inFrame(r.loc, margin: margin) {
                    lastSeen[name] = (r.loc, now)
                    return r.loc
                }
                return nil   // out of frame: no coasting, it is really gone
            }
            // Momentary dropout — reuse the last in-frame position, briefly.
            if let last = lastSeen[name], now - last.t <= jointCoast {
                return last.loc
            }
            return nil
        }

        /// A shoulder: in frame at the normal bar, or EXTRAPOLATED by the
        /// model just outside it (head and shoulders cut off at the top of a
        /// close setup). Returns whether it was extrapolated.
        func shoulder(_ name: VNHumanBodyPoseObservation.JointName) -> (loc: CGPoint, extrapolated: Bool)? {
            if let p = joint(name, minConfidence: movenetMinConfidence) { return (p, false) }
            if let r = raw[name], r.conf > extrapolatedShoulderMinConfidence,
               inFrame(r.loc, margin: shoulderOutMargin) {
                return (r.loc, true)
            }
            return nil
        }

        /// Interior angle at `elbow` between the shoulder and wrist rays,
        /// in degrees. Scaled to pixel space first so the frame's aspect
        /// ratio doesn't distort the geometry.
        func elbowAngle(shoulder: CGPoint, elbow: CGPoint, wrist: CGPoint) -> CGFloat? {
            let s = CGVector(dx: (shoulder.x - elbow.x) * width, dy: (shoulder.y - elbow.y) * height)
            let w = CGVector(dx: (wrist.x - elbow.x) * width, dy: (wrist.y - elbow.y) * height)
            let ms = sqrt(s.dx * s.dx + s.dy * s.dy)
            let mw = sqrt(w.dx * w.dx + w.dy * w.dy)
            guard ms > 1, mw > 1 else { return nil }
            let cosine = max(-1, min(1, (s.dx * w.dx + s.dy * w.dy) / (ms * mw)))
            return acos(cosine) * 180 / .pi
        }

        /// OUTWARD tilt of a forearm from vertical, in degrees: 0 with the
        /// elbow straight above the wrist, positive as the elbow flares
        /// away from the body's midline (`outward` = +1 for the arm on the
        /// image's right, −1 for the left), negative if it tucks inward.
        func forearmTilt(elbow: CGPoint, wrist: CGPoint, outward: CGFloat) -> CGFloat? {
            let dx = (elbow.x - wrist.x) * width * outward
            let dy = (elbow.y - wrist.y) * height
            guard dy > 1 else { return nil }   // elbow not above the wrist at all
            return atan2(dx, dy) * 180 / .pi
        }

        let ls = shoulder(.leftShoulder), rs = shoulder(.rightShoulder)
        let le = joint(.leftElbow, minConfidence: movenetMinConfidence)
        let re = joint(.rightElbow, minConfidence: movenetMinConfidence)
        let lw = joint(.leftWrist, minConfidence: wristMinConfidence, margin: wristOutMargin)
        let rw = joint(.rightWrist, minConfidence: wristMinConfidence, margin: wristOutMargin)

        // Forearms: elbows and wrists on both sides. Enough on their own to
        // tell a straight-armed TOP (see `PushupDetector.topWithoutShoulders`).
        if let le, let re, let lw, let rw {
            // The camera mirrors nothing here (the detection buffer is a
            // plain rotation), so which side is "outward" is read from the
            // image itself: the arm further right flares to the right.
            let leftIsRight: CGFloat = le.x > re.x ? 1 : -1
            if let lt = forearmTilt(elbow: le, wrist: lw, outward: leftIsRight),
               let rt = forearmTilt(elbow: re, wrist: rw, outward: -leftIsRight) {
                sample.forearmsVisible = true
                sample.forearmTilt = (lt + rt) / 2
                let elbowMid = CGPoint(x: (le.x + re.x) / 2 * width, y: (le.y + re.y) / 2 * height)
                let wristMid = CGPoint(x: (lw.x + rw.x) / 2 * width, y: (lw.y + rw.y) / 2 * height)
                sample.elbowLift = elbowMid.y - wristMid.y
                sample.wristMidPx = wristMid
                sample.wristMidY = (lw.y + rw.y) / 2
            }
        }

        // "Elbows in view" is the whole arm chain on BOTH sides — an elbow
        // whose angle can't be measured isn't usably in view.
        if let ls, let rs, let le, let re, let lw, let rw,
           let leftAngle = elbowAngle(shoulder: ls.loc, elbow: le, wrist: lw),
           let rightAngle = elbowAngle(shoulder: rs.loc, elbow: re, wrist: rw) {
            sample.elbowsVisible = true
            sample.elbowAngle = (leftAngle + rightAngle) / 2
            sample.leftElbowAngle = leftAngle
            sample.rightElbowAngle = rightAngle
            sample.shoulderMidX = (ls.loc.x + rs.loc.x) / 2
            sample.wristMidY = (lw.y + rw.y) / 2
            let shoulderMid = CGPoint(x: (ls.loc.x + rs.loc.x) / 2 * width, y: (ls.loc.y + rs.loc.y) / 2 * height)
            let elbowMid = CGPoint(x: (le.x + re.x) / 2 * width, y: (le.y + re.y) / 2 * height)
            let wristMid = CGPoint(x: (lw.x + rw.x) / 2 * width, y: (lw.y + rw.y) / 2 * height)
            let sw = CGVector(dx: (ls.loc.x - rs.loc.x) * width, dy: (ls.loc.y - rs.loc.y) * height)
            sample.geometry = Geometry(lift: shoulderMid.y - wristMid.y,
                                       wristMid: wristMid,
                                       shoulderWidth: (sw.dx * sw.dx + sw.dy * sw.dy).squareRoot(),
                                       elbowLift: elbowMid.y - wristMid.y,
                                       shouldersExtrapolated: ls.extrapolated || rs.extrapolated)
        }

        // ── Next frame's person crop ─────────────────────────────────────
        // Built from every arm joint the model is reasonably sure of (in or
        // out of frame — an extrapolated shoulder still says where the body
        // is), so the crop follows the user through the rep and keeps room
        // above the elbows for the shoulders. Lost for a while → full frame.
        updateCrop(raw: raw, width: width, height: height, fullFrame: fullFrame)

        onSample(sample)
    }

    /// Re-aim the person crop from this frame's keypoints (see the crop
    /// notes above). Called once per frame, after inference.
    private func updateCrop(raw: [VNHumanBodyPoseObservation.JointName: (loc: CGPoint, conf: Float)],
                            width: CGFloat, height: CGFloat, fullFrame: CGRect) {
        // Every arm joint the model is at least somewhat sure of, in pixels.
        // Anything placed absurdly far outside the frame is a hallucination
        // and would drag the crop off the user.
        var pts: [CGPoint] = []
        for (name, _) in Self.cocoIndex {
            guard let r = raw[name], r.conf > extrapolatedShoulderMinConfidence,
                  (-0.5...1.5).contains(r.loc.x), (-0.5...1.5).contains(r.loc.y) else { continue }
            pts.append(CGPoint(x: r.loc.x * width, y: r.loc.y * height))
        }
        // The crop only ever locks on with BOTH elbows seen; fewer joints
        // keep the previous crop for a few frames, then release it.
        let elbowsSeen = [VNHumanBodyPoseObservation.JointName.leftElbow, .rightElbow]
            .allSatisfy { (raw[$0]?.conf ?? 0) > movenetMinConfidence }
        guard elbowsSeen, pts.count >= 4 else {
            cropMisses += 1
            if cropMisses >= cropMaxMisses, cropRect != nil {
                cropRect = nil
            }
            return
        }
        cropMisses = 0

        let minX = pts.map(\.x).min()!, maxX = pts.map(\.x).max()!
        let minY = pts.map(\.y).min()!, maxY = pts.map(\.y).max()!
        let target = CGPoint(x: (minX + maxX) / 2, y: (minY + maxY) / 2)
        // Square around the arms with margin, never tighter than half the
        // short edge and never larger than the letterboxed full frame.
        let wanted = max(maxX - minX, maxY - minY) * cropScale
        let side = min(max(wanted, min(width, height) * cropMinFraction), fullFrame.width)
        // Ease toward the new centre so the crop doesn't jump frame to frame.
        let center: CGPoint
        if let c = cropRect {
            center = CGPoint(x: c.midX + (target.x - c.midX) * cropEase,
                             y: c.midY + (target.y - c.midY) * cropEase)
        } else {
            center = target
        }
        // Keep most of the square over real pixels: the overhang past the
        // frame is padding for cut-off shoulders, not a view of nothing.
        let maxOverhang = side * 0.35
        let x = min(max(center.x - side / 2, -maxOverhang), width - side + maxOverhang)
        let y = min(max(center.y - side / 2, -maxOverhang), height - side + maxOverhang)
        if side >= fullFrame.width - 1 {
            cropRect = nil   // no gain over the full frame
        } else {
            cropRect = CGRect(x: x, y: y, width: side, height: side)
        }
    }
}
