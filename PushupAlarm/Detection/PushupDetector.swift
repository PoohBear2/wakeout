import Foundation
import AVFoundation
import Combine
import CoreMedia
import CoreML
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
    /// in Vision's y-up coordinates.
    private let alignWristMaxY: CGFloat = 0.55
    /// A boundary condition must hold this many consecutive frames.
    private let confirmFrames = 3
    /// Minimum time between reaching one position and the next.
    private let minPhaseDuration: TimeInterval = 0.30
    /// While counting, the arms may go untracked for this long before we
    /// assume the user walked away and return to alignment. Deliberately far
    /// longer than any mid-rep dropout — those are expected and ignored.
    private let abandonedAfter: TimeInterval = 4.0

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

    // MARK: - Diagnostics — filter console by "PUSHUP" (debug builds only)
    private func plog(_ msg: String) {
        #if DEBUG
        print("[PUSHUP] \(msg)")
        #endif
    }

    // MARK: - Control

    /// `difficulty` sets the two endpoint thresholds; `exercise` currently
    /// has a single case (pushup) and is accepted so the call site is ready
    /// for more.
    func configure(targetReps: Int, difficulty: Difficulty, exercise: Exercise = .pushup) {
        self.targetReps = targetReps
        let t = difficulty.thresholds
        topAngle = t.top
        bottomAngle = t.bottom
        plog("configured: \(targetReps) reps, \(difficulty.rawValue) (top ≥ \(Int(t.top))°, bottom ≤ \(Int(t.bottom))°)")
    }

    func start() {
        guard session == nil, !isStarting else { return }
        isStarting = true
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
                plog("camera permission denied")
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
                plog("failed to build capture session")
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
            plog("camera running")
        }
    }

    func stop() {
        startTask?.cancel()
        startTask = nil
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
                let dims = CMVideoFormatDescriptionGetDimensions(widest.formatDescription)
                #if DEBUG
                print("[PUSHUP] widest format: \(dims.width)x\(dims.height), \(widest.videoFieldOfView)° FOV, zoom \(device.videoZoomFactor)")
                #endif
            } catch {
                #if DEBUG
                print("[PUSHUP] could not set widest format — \(error)")
                #endif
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

        if sample.elbowsVisible != elbowsVisible { elbowsVisible = sample.elbowsVisible }

        // A judgeable frame needs BOTH elbows fully tracked (shoulder + elbow
        // + wrist per arm). Anything less is simply IGNORED — only the two
        // endpoint positions matter, and this frame can't judge one.
        guard sample.elbowsVisible, let rawAngle = sample.elbowAngle,
              let shoulderMidX = sample.shoulderMidX,
              let wristMidY = sample.wristMidY else {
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
                    plog("arms untracked \(String(format: "%.1f", t - lost))s — user gone, back to alignment")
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
            if matched != isAligned { isAligned = matched }
            if matched {
                if alignStart == nil { alignStart = t }
                if let start = alignStart, t - start >= alignHold {
                    beginCounting(at: t)
                }
            } else {
                alignStart = nil
            }

        case .counting:
            trackForm(angle: angle, left: sample.leftElbowAngle, right: sample.rightElbowAngle)
            let atTarget = (silhouette == .bottom) ? angle <= bottomAngle : angle >= topAngle
            framesAtTarget = atTarget ? framesAtTarget + 1 : 0
            guard framesAtTarget >= confirmFrames,
                  t - phaseStart >= minPhaseDuration else { return }
            framesAtTarget = 0
            phaseStart = t
            if silhouette == .bottom {
                // Bottom reached — the silhouette immediately becomes the top.
                silhouette = .top
                RepSounds.shared.bottom()   // ding! that bottom counted
                bottomTime = t
                plog("bottom reached (elbow \(Int(angle))°)")
            } else {
                // Back at the top: one full top → bottom → top cycle with the
                // elbows in view throughout.
                repCount = min(repCount + 1, targetReps)
                recordRep(angle: angle, at: t)
                RepSounds.shared.rep()      // check-off! one pushup done
                plog("rep \(repCount)/\(targetReps) (elbow \(Int(angle))°)")
                if repCount >= targetReps {
                    isFinished = true
                    stop()
                } else {
                    silhouette = .bottom
                }
            }
        }
    }

    private func beginCounting(at t: TimeInterval) {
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
        plog("aligned — counting armed")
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
        plog(String(format: "form rep %d: bottom %.0f° asym %+.0f° down %.2fs up %.2fs",
                    sample.index, sample.bottomAngle, sample.bottomAsymmetry,
                    sample.descent, sample.ascent))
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
    struct PoseSample: Sendable {
        /// BOTH arms fully tracked: shoulder, elbow, and wrist on each side.
        var elbowsVisible = false
        /// Mean shoulder–elbow–wrist angle over both arms, in degrees,
        /// computed in pixel space. Non-nil only when `elbowsVisible`.
        var elbowAngle: CGFloat?
        /// Per-arm angles (same frames as `elbowAngle`), for symmetry feedback.
        var leftElbowAngle: CGFloat?
        var rightElbowAngle: CGFloat?
        var shoulderMidX: CGFloat?
        var wristMidY: CGFloat?
        var time: TimeInterval = 0
    }

    private let onSample: (PoseSample) -> Void

    /// MoveNet, loaded once for the process. nil → broken build; detection
    /// reports nothing (no fallback).
    private static let movenetModel: VNCoreMLModel? = {
        guard let url = Bundle.main.url(forResource: "MoveNetThunder", withExtension: "mlmodelc") else {
            Task { @MainActor in
                AlarmDiagnostics.log("🛑 Pose backend: MoveNet model MISSING from bundle — pose detection disabled (broken build)")
            }
            return nil
        }
        do {
            let config = MLModelConfiguration()
            config.computeUnits = .all
            let model = try VNCoreMLModel(for: try MLModel(contentsOf: url, configuration: config))
            Task { @MainActor in
                AlarmDiagnostics.log("Pose backend: MoveNet Thunder loaded (on-device Core ML)")
            }
            return model
        } catch {
            Task { @MainActor in
                AlarmDiagnostics.log("🛑 Pose backend: MoveNet load FAILED (\(error)) — pose detection disabled (broken build)")
            }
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
    private let movenetMinConfidence: Float = 0.15

    /// ONE reusable MoveNet request. Building a new VNCoreMLRequest per
    /// frame leaked request state at 30 fps until jetsam killed the app.
    /// The video queue is serial, so reuse is safe.
    private let movenetRequest: VNCoreMLRequest? = {
        guard let model = FrameProcessor.movenetModel else { return nil }
        let r = VNCoreMLRequest(model: model)
        // Stretch the frame to the model's square input: normalized outputs
        // then map 1:1 back onto the original frame.
        r.imageCropAndScaleOption = .scaleFill
        return r
    }()

    /// A joint that was solidly tracked (in frame) this recently keeps its
    /// last known position through a momentary dropout, so a few bad frames
    /// at the bottom of a rep can't kill the angle stream.
    private let jointCoast: TimeInterval = 0.75
    /// Last accepted (in-frame) position and timestamp per joint.
    private var lastSeen: [VNHumanBodyPoseObservation.JointName: (loc: CGPoint, t: TimeInterval)] = [:]
    /// Throttle for the per-frame diagnostic log line.
    private var lastDiagLog: TimeInterval = 0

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

        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up)

        // Raw joints in Vision's normalized convention (origin bottom-left,
        // y UP). Empty = nothing detected (or no model — broken build).
        var raw: [VNHumanBodyPoseObservation.JointName: (loc: CGPoint, conf: Float)] = [:]
        let minConfidence = movenetMinConfidence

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
                    // Flip y: MoveNet is top-left y-down, Vision is y-up.
                    raw[name] = (CGPoint(x: x, y: 1 - y), Float(kp(k, 2)))
                }
            }
        }

        func joint(_ name: VNHumanBodyPoseObservation.JointName) -> CGPoint? {
            if let r = raw[name], r.conf > minConfidence {
                // A joint placed OUTSIDE the image is not "in view" — this
                // in-frame check, not the confidence gate, is what keeps the
                // elbows-in-frame rule strict.
                if (0.005...0.995).contains(r.loc.x),
                   (0.005...0.995).contains(r.loc.y) {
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

        let ls = joint(.leftShoulder), rs = joint(.rightShoulder)
        let le = joint(.leftElbow),    re = joint(.rightElbow)
        let lw = joint(.leftWrist),    rw = joint(.rightWrist)

        // "Elbows in view" is the whole arm chain on BOTH sides — an elbow
        // whose angle can't be measured isn't usably in view.
        if let ls, let rs, let le, let re, let lw, let rw,
           let leftAngle = elbowAngle(shoulder: ls, elbow: le, wrist: lw),
           let rightAngle = elbowAngle(shoulder: rs, elbow: re, wrist: rw) {
            sample.elbowsVisible = true
            sample.elbowAngle = (leftAngle + rightAngle) / 2
            sample.leftElbowAngle = leftAngle
            sample.rightElbowAngle = rightAngle
            sample.shoulderMidX = (ls.x + rs.x) / 2
            sample.wristMidY = (lw.y + rw.y) / 2
        }

        // ── DIAGNOSTICS (debug builds only) ─────────────────────────────
        // ~2 lines/sec of exactly what the pose backend reports. Filter the
        // Xcode console by "PUSHUP". Per joint: raw confidence, "!out" when
        // the joint was placed outside the frame bounds.
        #if DEBUG
        if now - lastDiagLog >= 0.5 {
            lastDiagLog = now
            var parts: [String] = [Self.movenetModel != nil ? "movenet" : "NO-MODEL"]
            if raw.isEmpty {
                parts.append("NO-OUTPUT")
            } else {
                let labels: [(String, VNHumanBodyPoseObservation.JointName)] = [
                    ("LS", .leftShoulder), ("RS", .rightShoulder),
                    ("LE", .leftElbow),    ("RE", .rightElbow),
                    ("LW", .leftWrist),    ("RW", .rightWrist)]
                for (label, name) in labels {
                    if let r = raw[name] {
                        let inFrame = (0.005...0.995).contains(r.loc.x)
                            && (0.005...0.995).contains(r.loc.y)
                        parts.append(String(format: "%@:%.2f%@", label, r.conf, inFrame ? "" : "!out"))
                    } else {
                        parts.append("\(label):none")
                    }
                }
            }
            parts.append(sample.elbowsVisible ? "judgeable" : "NOT-judgeable")
            if let a = sample.elbowAngle { parts.append(String(format: "angle:%.0f", a)) }
            print("[PUSHUP] DIAG " + parts.joined(separator: " "))
        }
        #endif

        onSample(sample)
    }
}
