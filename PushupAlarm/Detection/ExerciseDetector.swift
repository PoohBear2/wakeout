import Foundation
import AVFoundation
import Combine
import QuartzCore
import CoreMedia
import CoreMotion
import UIKit
import os

/// The camera side of exercise detection.
///
/// Owns the capture session, runs the pose model on each frame
/// (`PoseEstimator`), watches the phone's own motion, and feeds the result to
/// the camera-free tracker for the alarm's exercise (`ExerciseTracking` —
/// see `ExerciseSpecs.swift` and `PushupTracker.swift`, where every rule
/// about what counts lives). The challenge screen observes `state`.
///
/// The front camera is opened at its **widest field of view** so the body
/// fits from as close as possible. Floor exercises prop the phone on its
/// side (the detection frames are turned so the user is upright in
/// landscape); standing exercises lean it upright (portrait frames).
///
/// ## Phone must be still
/// The phone is supposed to be propped. While it moves, no frame is judged
/// (a shaken phone makes any pose model hallucinate), and sustained handling
/// mid-rep voids the half-finished rep. Pushups keep the strict, field-tuned
/// bars (the phone is on the floor an arm's length away); jumping moves get
/// looser ones, because landing next to a propped phone really does shake it.
@MainActor
final class ExerciseDetector: ObservableObject {
    // MARK: - Published state

    /// What the tracker says, lightly conditioned for display (the cue is
    /// debounced so the status pill can't flicker; the hold clock is
    /// published in tenths so the HUD doesn't redraw at camera rate).
    @Published private(set) var state = TrackerState()
    /// Reps, or seconds for a hold.
    @Published private(set) var targetAmount = 10
    @Published private(set) var isFinished = false
    /// False while the phone itself is moving.
    @Published private(set) var phoneSteady = true
    /// The live capture session driving the preview; nil until the camera
    /// starts (and after stop).
    @Published private(set) var session: AVCaptureSession?
    /// The camera picture's short side over its long one.
    var pictureShape: CGFloat {
        guard let format = (session?.inputs.first as? AVCaptureDeviceInput)?.device.activeFormat else { return 0.75 }
        let d = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
        return d.width > 0 && d.height > 0 ? CGFloat(min(d.width, d.height)) / CGFloat(max(d.width, d.height)) : 0.75
    }
    /// Camera access is denied or restricted.
    @Published private(set) var cameraDenied = false

    /// The raw keypoints of the latest frame, for the skeleton drawn over
    /// the camera picture. A separate object so its 24 updates a second
    /// redraw only the overlay, not the whole challenge screen.
    let skeleton = SkeletonFeed()
    /// The flying game as it is right now, 60 times a second, and the
    /// energy on the dance floor. Separate objects for the same reason.
    let flight = FlightFeed()
    let floor = DanceFeed()

    private(set) var exercise: Exercise = .pushup
    private var tracker: ExerciseTracking = PushupTracker(difficulty: .standard)

    /// Per-rep / hold measurements for the coach. Read once, at the end.
    var repForms: [RepForm] { tracker.repForms }
    var holdForm: HoldForm? { tracker.holdForm }

    /// Reps done, or whole seconds held.
    var amountDone: Int {
        exercise.kind == .hold ? Int(tracker.state.heldSeconds) : tracker.state.count
    }

    // MARK: - Motion tuning

    private struct MotionBars {
        var rotation: Double            // rad/s
        var acceleration: Double        // g
        var settle: TimeInterval
        var sustained: TimeInterval
        var violentRotation: Double
        var violentAcceleration: Double
    }

    /// A propped phone reads ~0; a floor knock from a heavy rep reads a
    /// short blip; deliberate shaking is well above both for a while.
    private var bars: MotionBars {
        switch exercise {
        case .pushup:
            return MotionBars(rotation: 0.9, acceleration: 0.35, settle: 0.4, sustained: 0.8,
                              violentRotation: 3.0, violentAcceleration: 1.0)
        case .flight:
            // Only the head may move here: tilting the phone moves the
            // head in the picture just as well, and that is not waking up.
            // The phone is propped and nobody is jumping, so the bar can
            // be low.
            return MotionBars(rotation: 0.6, acceleration: 0.35, settle: 0.35, sustained: 1.0,
                              violentRotation: 3.0, violentAcceleration: 1.0)
        case .jumpingJack, .highKnees, .burpee, .dance:
            // Landings travel through the floor into a leaning phone.
            // Both ends of a jack ARE a landing, and a phone leaning on
            // the floor feels every one. Only really picking the phone up
            // and carrying it about pauses these.
            return MotionBars(rotation: 4.0, acceleration: 2.5, settle: 0.1, sustained: 2.0,
                              violentRotation: 9.0, violentAcceleration: 5.0)
        default:
            return MotionBars(rotation: 1.5, acceleration: 0.7, settle: 0.3, sustained: 1.0,
                              violentRotation: 4.0, violentAcceleration: 1.6)
        }
    }

    // MARK: - Internal state

    private var processor: FrameProcessor?
    private var isStarting = false
    /// The in-flight `start()` task, so `stop()` can cancel a camera start
    /// that hasn't finished yet (e.g. a quick appear → disappear).
    private var startTask: Task<Void, Never>?
    /// iPad: keeps the detection frames upright (see `followHorizon`).
    private var horizon: HorizonLevelRotation?
    private let videoQueue = DispatchQueue(label: "exercise.camera", qos: .userInitiated)

    private let motion = CMMotionManager()
    /// Uptime until which the phone counts as moving.
    private var unsteadyUntil: TimeInterval = 0
    /// When the current run of movement began; nil while steady.
    private var motionSince: TimeInterval?
    /// The current run of movement is long or violent enough to void the
    /// half-finished rep; consumed by the tracker.
    private var motionVoidsRep = false

    /// Cue debouncing: a correction must persist before it is shown.
    private var pendingCue: TrackerCue?
    private var pendingCueSince: TimeInterval = 0
    private let cuePatience: TimeInterval = 0.35
    /// Last whole 10-second mark announced during a hold.
    private var lastHoldTick = 0

    // MARK: - Control

    /// `amount` is reps, or seconds for a hold.
    func configure(exercise: Exercise, amount: Int, difficulty: Difficulty) {
        self.exercise = exercise
        targetAmount = amount
        tracker = ExerciseTrackerFactory.make(exercise, difficulty: difficulty)
        (tracker as? FlightTracker)?.layout(aspect: screenAspect)
        flight.clear()
        isFinished = false
        lastHoldTick = 0
        state = tracker.state
    }

    /// The flying game's playing field is the screen: its width ÷ height.
    var screenAspect = 0.46 {
        didSet { (tracker as? FlightTracker)?.layout(aspect: screenAspect) }
    }

    func start() {
        guard !isStarting, !isFinished else { return }
        if let session {
            // In front again with a camera from before. It is only kept if
            // it is really working: one that has stopped is replaced, and
            // one that has shown nothing yet is given a few seconds to.
            if session.isRunning { armWatchdog() } else { restartCamera("it was not running when the app came to the front") }
            return
        }
        // (The hunt has its own, back-facing camera: `HuntCamera`.)
        guard exercise != .hunt else { return }
        if exercise == .flight { startTicking() }
        #if DEBUG
        if startSimulationIfRequested() { return }
        #endif
        isStarting = true
        #if DEBUG
        let began = Date()
        #endif
        startMotion()
        let focus: PoseEstimator.Focus = exercise == .pushup ? .arms : .body
        let rotation: CGFloat = exercise.placement == .landscape ? 180 : 90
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
            let processor = FrameProcessor(focus: focus) { [weak self] frame in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self?.ingest(frame)
                    }
                }
            }
            self.processor = processor
            let queue = videoQueue
            let built = await CameraQueue.run {
                Self.makeSession(processor: processor, queue: queue, rotation: rotation)
            }
            guard !Task.isCancelled, self.processor === processor else { return }
            guard let built else {
                isStarting = false
                return
            }
            // The preview gets the session BEFORE the camera starts, so its
            // picture is there with the very first frame. (Handed over once
            // the camera is already running, the preview has to be wired in
            // afterwards and stays empty for a moment longer.) Until that
            // first frame it is see-through: the screen's own colours show.
            session = built
            watch(built)
            await CameraQueue.run {
                built.startRunning()
            }
            guard !Task.isCancelled, self.processor === processor else {
                // stop() ran while the camera was starting: tear down the
                // session we just built instead of leaking a running camera.
                CameraQueue.stop(built)
                return
            }
            isStarting = false
            armWatchdog()
            #if DEBUG
            DebugHooks.log(String(format: "📷 camera picture up %.2f s after the challenge opened", Date().timeIntervalSince(began)))
            #endif
            // The preview is a mirror; the detection frames are whatever
            // the data connection says they are.
            skeleton.flipped = built.outputs.first?.connection(with: .video)?.isVideoMirrored != true
            followHorizon(in: built)
        }
    }

    /// iPad only. The fixed angles above assume a portrait-locked phone in
    /// one of two known placements; an iPad may be propped any way up (and
    /// its camera sits on a different edge from model to model), so the
    /// detection frames are kept level with the horizon by the system.
    private func followHorizon(in session: AVCaptureSession) {
        guard Layout.isPad,
              let device = (session.inputs.first as? AVCaptureDeviceInput)?.device,
              let connection = session.outputs.first?.connection(with: .video) else { return }
        horizon = HorizonLevelRotation(device: device, previewLayer: nil) { [weak connection] angle in
            guard let connection, connection.isVideoRotationAngleSupported(angle) else { return }
            connection.videoRotationAngle = angle
        }
    }

    // MARK: - A camera that stays up

    /// The camera can fail without anyone having closed it: the system
    /// reports an error while it starts (very likely as the app is still on
    /// its way to the front, opened by a ringing alarm), or takes it away
    /// for a while and does not give it back. Nothing used to listen, and
    /// `start()` took any session at all as a working one, so the picture
    /// stayed black until the screen was closed. Now a session that fails is
    /// replaced, at most `maxRestarts` times in a row.
    private var sessionObservers: [NSObjectProtocol] = []
    private var watchdog: Task<Void, Never>?
    private var restarts = 0
    private static let maxRestarts = 3
    /// How long a running camera may show nothing before it is replaced.
    private static let firstPictureWithin: TimeInterval = 4

    private func watch(_ session: AVCaptureSession) {
        unwatch()
        let center = NotificationCenter.default
        sessionObservers = [
            center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: .main) { [weak self] note in
                let error = (note.userInfo?[AVCaptureSessionErrorKey] as? NSError)?.localizedDescription ?? "unknown"
                let failed = note.object as? AVCaptureSession
                MainActor.assumeIsolated { self?.cameraFailed(failed, "error: \(error)") }
            },
            center.addObserver(forName: AVCaptureSession.wasInterruptedNotification, object: session, queue: .main) { note in
                let reason = note.userInfo?[AVCaptureSessionInterruptionReasonKey] as? Int ?? 0
                Self.trace("camera interrupted (reason \(reason))")
            },
            center.addObserver(forName: AVCaptureSession.interruptionEndedNotification, object: session, queue: .main) { [weak self] note in
                let resumed = note.object as? AVCaptureSession
                Self.trace("camera interruption ended (running: \(resumed?.isRunning == true))")
                MainActor.assumeIsolated {
                    guard let self, let resumed, self.session === resumed else { return }
                    if resumed.isRunning { self.armWatchdog() } else { self.cameraFailed(resumed, "it did not come back after an interruption") }
                }
            },
        ]
    }

    private func unwatch() {
        sessionObservers.forEach(NotificationCenter.default.removeObserver)
        sessionObservers = []
        watchdog?.cancel()
        watchdog = nil
    }

    private func cameraFailed(_ failed: AVCaptureSession?, _ reason: String) {
        guard let failed, session === failed else { return }
        // Behind another app there is no camera to be had: `start()` runs
        // when the app is in front again, and replaces it then.
        guard UIApplication.shared.applicationState == .active else {
            Self.trace("camera failed in the background (\(reason)); waiting for the app to come to the front")
            return
        }
        restartCamera(reason)
    }

    /// A camera that is running but has not delivered a single picture is
    /// not a working camera. (While the system is holding it back, e.g.
    /// behind the lock screen, it is left alone: it resumes by itself.)
    private func armWatchdog() {
        guard let session, let processor, !processor.sawPicture else { return }
        watchdog?.cancel()
        watchdog = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.firstPictureWithin))
            guard !Task.isCancelled, let self, self.session === session, self.processor === processor,
                  !processor.sawPicture, !session.isInterrupted,
                  UIApplication.shared.applicationState == .active else { return }
            self.restartCamera(String(format: "no picture %.0f s after it started", Self.firstPictureWithin))
        }
    }

    private func restartCamera(_ reason: String) {
        guard restarts < Self.maxRestarts, !isFinished else {
            Self.trace("camera NOT restarted (\(reason)): gave up after \(restarts) tries")
            return
        }
        let attempt = restarts + 1
        Self.trace("camera restart \(attempt) — \(reason)")
        stop()
        restarts = attempt
        start()
    }

    private nonisolated static func trace(_ line: String) {
        #if DEBUG
        DebugHooks.log("📷 " + line)
        #endif
    }

    func stop() {
        startTask?.cancel()
        startTask = nil
        unwatch()
        restarts = 0
        ticker?.invalidate()
        ticker = nil
        motion.stopDeviceMotionUpdates()
        if let session {
            CameraQueue.stop(session)
        }
        session = nil
        processor = nil
        horizon = nil
        skeleton.frame = nil
        isStarting = false
        #if DEBUG
        simulationTimer?.invalidate()
        simulationTimer = nil
        debugVideo?.stop()
        debugVideo = nil
        #endif
    }

    /// Forget all progress (e.g. when the app is backgrounded mid-alarm).
    func reset() {
        tracker.reset()
        flight.clear()
        isFinished = false
        lastHoldTick = 0
        pendingCue = nil
        state = tracker.state
    }

    // MARK: - Phone motion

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
        let b = bars
        if rotation > b.rotation || acceleration > b.acceleration {
            unsteadyUntil = now + b.settle
            if motionSince == nil { motionSince = now }
            // A brief bump — the prop slipping, a heavy rep knocking the
            // floor — merely pauses judging. Only HANDLING the phone (a
            // sustained run of movement) or an outright shake voids the rep.
            let sustained = now - (motionSince ?? now) >= b.sustained
            let violent = rotation > b.violentRotation || acceleration > b.violentAcceleration
            if sustained || violent { motionVoidsRep = true }
        } else if now >= unsteadyUntil {
            motionSince = nil
        }
        let steady = now >= unsteadyUntil
        if steady != phoneSteady { phoneSteady = steady }
    }

    // MARK: - Session construction (off-main)

    /// The front camera and format that see the most of the room.
    ///
    /// Every front camera the device has is considered (an ultra-wide where
    /// there is one, not just "the" front camera), and among their formats
    /// (≤ 1920 px on the long side, 30 fps capable):
    ///   1. the largest field of view along the sensor's long side — the
    ///      user's height with the phone upright;
    ///   2. then the tallest picture along the short side: a 4:3 format
    ///      sees a third more across than the 16:9 cut of the same sensor,
    ///      which is where outstretched arms are (and, with the phone on
    ///      its side for floor moves, where the user's height is);
    ///   3. then the HIGHEST resolution. Many formats share the widest
    ///      view, including tiny ones (e.g. 352×288) that look blurry blown
    ///      up to full screen.
    private nonisolated static func widestFrontCamera() -> (AVCaptureDevice, AVCaptureDevice.Format?)? {
        let found = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInUltraWideCamera, .builtInWideAngleCamera, .builtInTrueDepthCamera],
            mediaType: .video, position: .front).devices
        var best: (device: AVCaptureDevice, format: AVCaptureDevice.Format, fov: Double, across: Double, pixels: Int)?
        for device in found {
            for format in device.formats {
                let dims = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
                let long = Double(max(dims.width, dims.height)), short = Double(min(dims.width, dims.height))
                guard long > 0, long <= 1920,
                      format.videoSupportedFrameRateRanges.contains(where: { $0.maxFrameRate >= 30 }) else { continue }
                let fov = Double(format.videoFieldOfView), across = short / long
                let pixels = Int(dims.width) * Int(dims.height)
                let better: Bool
                if let best {
                    if abs(fov - best.fov) > 0.1 { better = fov > best.fov }
                    else if abs(across - best.across) > 0.01 { better = across > best.across }
                    else { better = pixels > best.pixels }
                } else {
                    better = true
                }
                if better { best = (device, format, fov, across, pixels) }
            }
        }
        if let best { return (best.device, best.format) }
        // No format passed the filter: the plain front camera on a preset.
        guard let device = found.first
                ?? AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front) else { return nil }
        return (device, nil)
    }

    private nonisolated static func makeSession(processor: FrameProcessor, queue: DispatchQueue,
                                                rotation: CGFloat) -> AVCaptureSession? {
        guard let (device, widest) = widestFrontCamera(),
              let input = try? AVCaptureDeviceInput(device: device) else { return nil }

        // Center Stage (iPad, and iPhones with the square front sensor)
        // crops in on the user and re-frames as they move: a zoom nobody
        // asked for, which cuts off feet and hands mid-set and shifts every
        // measurement the tracker took at setup. The app takes the control
        // and switches it off, so the whole sensor is used. (Class-wide
        // settings; the mode has to be set before the switch.)
        AVCaptureDevice.centerStageControlMode = .app
        AVCaptureDevice.isCenterStageEnabled = false

        let session = AVCaptureSession()
        session.beginConfiguration()
        session.keepCameraWhenNotAlone()

        guard session.canAddInput(input) else { return nil }
        session.addInput(input)

        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings =
            [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        output.setSampleBufferDelegate(processor, queue: queue)
        guard session.canAddOutput(output) else { return nil }
        session.addOutput(output)

        if let widest {
            session.sessionPreset = .inputPriority
            do {
                try device.lockForConfiguration()
                device.activeFormat = widest
                // 24 fps is plenty: positions are debounced over 2–3 frames
                // and every frame runs a Core ML pass.
                device.activeVideoMinFrameDuration = CMTime(value: 1, timescale: 24)
                device.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: 24)
                device.unlockForConfiguration()
            } catch {
                session.sessionPreset = .hd1280x720
            }
        } else {
            session.sessionPreset = .hd1280x720
        }
        // Nothing else is touched: no zoom, no lens settings. The regular picture.
        #if DEBUG
        let dims = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
        print(String(format: "📷 camera: %@ (%@) %dx%d, field of view %.1f°, zoom %.2f (min %.2f), center stage %@",
                     device.localizedName, device.deviceType.rawValue, dims.width, dims.height,
                     device.activeFormat.videoFieldOfView, device.videoZoomFactor,
                     device.minAvailableVideoZoomFactor,
                     AVCaptureDevice.isCenterStageEnabled ? "ON" : "off"))
        #endif

        // Rotate the DETECTION buffers so the pose model sees the user
        // upright, with normalized coordinates y-up relative to the user.
        // ONLY this video-data connection is rotated; the on-screen preview
        // is a separate connection and is left completely alone.
        //
        // Landscape (phone on its side, top to the LEFT): 180°, NOT 0° —
        // the FRONT camera needs the opposite landscape rotation from the
        // back camera (the classic "selfie video comes out upside down in
        // landscape" gotcha). Portrait (phone upright): 90°.
        if let connection = output.connection(with: .video),
           connection.isVideoRotationAngleSupported(rotation) {
            connection.videoRotationAngle = rotation
        }

        session.commitConfiguration()
        return session
    }

    // MARK: - Per-frame (main actor)

    private func ingest(_ frame: PoseFrame) {
        guard !isFinished else { return }
        skeleton.frame = frame
        let steady = ProcessInfo.processInfo.systemUptime >= unsteadyUntil
        let events = tracker.ingest(frame, phoneSteady: steady, voidRep: motionVoidsRep)
        // The void is consumed once it has thrown the rep away, and expires
        // as soon as the phone is still again.
        if steady || events.contains(.lost) { motionVoidsRep = false }

        for event in events { react(to: event) }
        publish(tracker.state, at: frame.time)
        if let dance = tracker as? DanceTracker {
            floor.intensity = dance.state.bodyVisible ? dance.intensity : 0
        }
        finishIfDone()
    }

    /// The display moves the flying game on: the camera only says where the
    /// head is, 24 times a second, and the world has to glide at 60.
    private var ticker: DisplayTicker?

    private func startTicking() {
        guard ticker == nil else { return }
        ticker = DisplayTicker { [weak self] now in self?.tick(now) }
    }

    private func tick(_ now: TimeInterval) {
        guard !isFinished, let game = tracker as? FlightTracker else { return }
        let events = game.advance(to: now)
        for event in events { react(to: event) }
        // The score shows the instant it changes; cues follow the camera.
        if state.count != game.state.count { state.count = game.state.count }
        flight.update(game, events: events, at: now)
        finishIfDone()
    }

    private func finishIfDone() {
        guard !isFinished else { return }
        let done = exercise.kind == .hold
            ? tracker.state.heldSeconds >= Double(targetAmount)
            : tracker.state.count >= targetAmount
        if done {
            isFinished = true
            stop()
        }
    }

    /// The little sounds that tell a user two metres from the screen what
    /// just registered.
    private func react(to event: TrackerEvent) {
        switch event {
        case .started:
            // Locked in. (Pushups stay silent here, as they always have:
            // the silhouette flipping is the cue at arm's length.)
            if exercise != .pushup { RepSounds.shared.bottom() }
        case .half:
            // The far end of a slow rep: "that counted, now come back".
            switch exercise {
            case .pushup, .squat, .lunge, .situp, .burpee: RepSounds.shared.bottom()
            default: break
            }
        case .crashed:
            RepSounds.shared.crash()
        case .rep(let n):
            #if DEBUG
            if UserDefaults.standard.bool(forKey: "debugTraceVolume") { DebugHooks.log("✅ rep \(n) (ding)") }
            #endif
            if exercise == .flight { RepSounds.shared.point() } else { RepSounds.shared.rep() }
        case .holdBegan:
            RepSounds.shared.bottom()
        case .holdPaused, .lost:
            break
        }
    }

    private func publish(_ raw: TrackerState, at time: TimeInterval) {
        var shown = raw
        // The hold clock: tenths are plenty for the ring; a tick every 10 s.
        shown.heldSeconds = (raw.heldSeconds * 10).rounded(.down) / 10
        if exercise.kind == .hold {
            let mark = Int(raw.heldSeconds) / 10
            if mark > lastHoldTick, raw.heldSeconds < Double(targetAmount) {
                lastHoldTick = mark
                RepSounds.shared.rep()
            }
        }
        // Good news shows at once; a correction has to persist, so a single
        // unreadable frame can't flash "step back" at someone mid-rep.
        let good: Set<TrackerCue> = [.go, .holdStart]
        if raw.cue == state.cue || good.contains(raw.cue) {
            pendingCue = nil
        } else {
            if pendingCue != raw.cue {
                pendingCue = raw.cue
                pendingCueSince = time
            }
            if time - pendingCueSince < cuePatience, time >= pendingCueSince {
                // …and the skeleton's colour waits with it, so one
                // unreadable frame can't blink it white either.
                shown.cue = state.cue
                shown.bodyVisible = state.bodyVisible
            } else {
                pendingCue = nil
            }
        }
        if shown != state { state = shown }
    }

    // MARK: - Pose simulator (DEBUG)

    #if DEBUG
    private var simulationTimer: Timer?

    /// The iOS Simulator has no camera. In DEBUG builds the challenge can be
    /// driven by a synthetic person instead (`PoseSynth`), so the whole
    /// alarm → challenge → celebration → coach flow is testable there:
    ///
    ///     -simulatePose good     honest reps until the target is met
    ///     -simulatePose sloppy   reps with a flaw the coach should catch
    ///     -simulatePose idle     in position, never moving
    ///     -simulatePose fidget   in position, fidgeting, hovering part way
    ///                            into the move, turning — never a rep. The
    ///                            count must stay at 0 for the whole minute.
    ///
    /// `-simulateFraming noFeet | close | noHead` props the synthetic phone
    /// so that part of the person is really outside the picture (feet below
    /// the bottom edge; standing close, feet and raised hands out; head out
    /// of the top) — the reps must still count. Default: everything in view.
    ///
    /// On the Simulator `good` is the default; on a device this only runs
    /// when the launch argument is given.
    private func startSimulationIfRequested() -> Bool {
        var mode = UserDefaults.standard.string(forKey: "simulatePose")
        #if targetEnvironment(simulator)
        if mode == nil { mode = "good" }
        #endif
        if startVideoIfRequested() { return true }
        guard let mode, mode != "off", simulationTimer == nil else { return mode != nil && mode != "off" }
        if exercise.isGame { return startPlaySimulation(mode) }

        let framing = UserDefaults.standard.string(forKey: "simulateFraming") ?? "full"
        let (person, camera) = PoseSynth.framed(exercise, framing)
        let clip: SynthClip
        let sloppy = mode == "sloppy"
        if mode == "idle" {
            var c = SynthClip()
            c.hold(PoseSynth.rest(exercise, person), 600)
            clip = c
        } else if mode == "fidget" {
            clip = PoseSynth.fidgetSession(exercise, person: person, seconds: 60)
        } else if exercise.kind == .hold {
            let total = Double(min(targetAmount, 120))
            clip = PoseSynth.plankSession(person: person,
                                          holds: [total * 0.55, total * 0.35, total * 0.4],
                                          rest: 2.0, sag: sloppy ? -0.09 : 0)
        } else {
            let count = min(targetAmount, 30) + 2
            let fast = exercise == .jumpingJack || exercise == .highKnees
            let depth: Double
            switch (exercise, sloppy) {
            case (.pushup, false): depth = 0.8
            case (.pushup, true):  depth = 0.8
            case (.squat, true), (.lunge, true): depth = 0.62
            case (.highKnees, true): depth = 0.72
            case (.jumpingJack, true): depth = 0.74
            case (.situp, true): depth = 0.74
            default: depth = 1.0
            }
            let rep = fast
                ? SynthRep(depth: depth, down: 0.3, up: 0.3, pauseFar: 0.05, pauseNear: 0.08)
                : SynthRep(depth: depth, down: sloppy && exercise == .pushup ? 0.22 : 0.8,
                           up: 0.6, pauseFar: 0.15, pauseNear: 0.3)
            clip = PoseSynth.session(exercise, person: person, reps: Array(repeating: rep, count: count))
        }
        let frames = clip.frames(camera: camera, noise: .typical, fps: 24, seed: 42, startTime: 0)
        guard !frames.isEmpty else { return false }
        let began = ProcessInfo.processInfo.systemUptime
        var index = 0
        simulationTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 24, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, !self.isFinished else { timer.invalidate(); return }
                let elapsed = ProcessInfo.processInfo.systemUptime - began
                // Catch up if the timer fell behind, one frame at a time.
                while index < frames.count, frames[index].time <= elapsed {
                    self.ingest(frames[index])
                    index += 1
                    if self.isFinished { break }
                }
                // One line a script can read back (Simulator matrix): what
                // the challenge has counted so far, whichever screen hosts it.
                if index % 12 == 0 || self.isFinished {
                    let s = self.tracker.state
                    let line = "\(self.exercise.rawValue) framing=\(framing) pose=\(mode) target=\(self.targetAmount) "
                        + "count=\(s.count) held=\(Int(s.heldSeconds)) tracking=\(s.isTracking) cue=\(s.cue) finished=\(self.isFinished)\n"
                    try? line.write(toFile: NSTemporaryDirectory() + "simstatus.txt", atomically: true, encoding: .utf8)
                }
                if index >= frames.count { timer.invalidate() }
            }
        }
        return true
    }

    /// Where a finger is holding the synthetic head (`-simulatePose drag`),
    /// in shoulder widths from rest.
    var draggedHead = 0.0

    /// The camera games, played by a synthetic person through the same
    /// trackers:
    ///
    ///     -simulatePose good     plays well / dances
    ///     -simulatePose sloppy   a poor pilot / dances and stops, dances…
    ///     -simulatePose idle     sits perfectly still: must never win
    ///     -simulatePose wave     still body, one hand waving: must not count
    ///     -simulatePose away     nobody in the picture
    ///     -simulatePose leaving  plays well, but steps out for 3 s now and then
    ///     -simulatePose drag     the head follows a finger on the screen
    private func startPlaySimulation(_ mode: String) -> Bool {
        var synth = PlaySynth(seed: 42)
        var pilot = FlightPilot()
        if mode == "sloppy" { pilot.reaction = 0.75; pilot.quickness = 0.5; pilot.sloppiness = 0.10 }
        let began = ProcessInfo.processInfo.systemUptime
        var frames = 0
        simulationTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 24, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, !self.isFinished else { timer.invalidate(); return }
                let t = ProcessInfo.processInfo.systemUptime - began
                var pose = PlaySynth.Pose()
                if let game = self.tracker as? FlightTracker {
                    switch mode {
                    case "idle", "wave", "away": break
                    case "drag": pose.bounce = self.draggedHead
                    default: pose.bounce = pilot.move(game, travel: game.travel, at: t)
                    }
                } else {
                    let dance: PlaySynth.Dance
                    switch mode {
                    case "idle", "away": dance = .still
                    case "wave": dance = .wave
                    case "sloppy": dance = Int(t) % 8 < 4 ? .groove : .still
                    default: dance = .groove
                    }
                    pose = PlaySynth.pose(dance, at: t)
                }
                self.ingest(synth.frame(pose, at: t, visible: mode == "leaving" ? t.truncatingRemainder(dividingBy: 9) < 6 : mode != "away"))
                frames += 1
                if frames % 12 == 0 || self.isFinished { self.logPlay(mode) }
            }
        }
        return true
    }

    /// The same one-line status file the exercises write.
    private func logPlay(_ mode: String) {
        let s = tracker.state
        let crashes = (tracker as? FlightTracker)?.game.crashes ?? 0
        let line = "\(exercise.rawValue) pose=\(mode) target=\(targetAmount) count=\(s.count) held=\(Int(s.heldSeconds)) "
            + "crashes=\(crashes) tracking=\(s.isTracking) cue=\(s.cue) finished=\(isFinished)\n"
        try? line.write(toFile: NSTemporaryDirectory() + "simstatus.txt", atomically: true, encoding: .utf8)
    }

    /// `-debugCameraVideo <path>`: a film instead of a camera. Its frames go
    /// through the real pose model, and it shows behind the game, so the
    /// whole path from picture to score runs in the Simulator.
    @Published private(set) var debugVideo: DebugCameraVideo?

    private func startVideoIfRequested() -> Bool {
        if debugVideo != nil { return true }
        guard let path = UserDefaults.standard.string(forKey: "debugCameraVideo"),
              FileManager.default.fileExists(atPath: path) else { return false }
        let video = DebugCameraVideo(url: URL(fileURLWithPath: path)) { [weak self] frame in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.ingest(frame)
                    self.logPlay("video")
                }
            }
        }
        skeleton.flipped = false
        debugVideo = video
        return true
    }
    #endif
}

/// Calls back once per displayed frame, at 60 a second.
@MainActor
private final class DisplayTicker: NSObject {
    private var link: CADisplayLink?
    private let onTick: (TimeInterval) -> Void

    init(_ onTick: @escaping (TimeInterval) -> Void) {
        self.onTick = onTick
        super.init()
        let link = CADisplayLink(target: self, selector: #selector(step(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func step(_ link: CADisplayLink) { onTick(link.targetTimestamp) }

    /// (A display link keeps its target alive until told to stop.)
    func invalidate() { link?.invalidate(); link = nil }
}

// MARK: - Skeleton feed

/// What the skeleton overlay draws: the latest pose frame, straight from
/// the model.
@MainActor
final class SkeletonFeed: ObservableObject {
    @Published var frame: PoseFrame?
    /// The detection frames are the mirror image of the on-screen preview
    /// (the front camera's preview is mirrored, its data output is not).
    var flipped = true
}

// MARK: - Frame processor (video queue)

/// Runs the pose model on each camera frame on the video queue and hands the
/// keypoints back; the detector hops them to the main actor.
private final class FrameProcessor: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate,
                                    @unchecked Sendable {
    /// Made on the video queue, with the first frame, and only ever used
    /// there. NOT in `init`: loading the pose model can take seconds the
    /// first time after an install (Core ML prepares it for the device),
    /// and the camera picture must not wait for that. The picture is on
    /// screen at once; the counting joins it when the model is ready.
    private var estimator: PoseEstimator?
    private let focus: PoseEstimator.Focus
    private let onFrame: (PoseFrame) -> Void
    /// The camera has delivered at least one picture (whether or not the
    /// pose model was ready for it).
    private let seen = OSAllocatedUnfairLock(initialState: false)
    var sawPicture: Bool { seen.withLock { $0 } }

    init(focus: PoseEstimator.Focus, onFrame: @escaping (PoseFrame) -> Void) {
        self.focus = focus
        self.onFrame = onFrame
    }

    func captureOutput(_ output: AVCaptureOutput,
                       didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        // Core ML + Vision autorelease buffers on EVERY frame; this
        // background video queue never drains them on its own, so at 24 fps
        // they pile up until iOS kills the app. Drain them per frame.
        seen.withLock { $0 = true }
        autoreleasepool {
            guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
            let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
            let estimator = self.estimator ?? {
                #if DEBUG
                let began = Date()
                #endif
                let made = PoseEstimator(focus: focus)
                self.estimator = made
                #if DEBUG
                DebugHooks.log(String(format: "📷 first frame; pose model ready after %.2f s", Date().timeIntervalSince(began)))
                #endif
                return made
            }()
            onFrame(estimator.estimate(pixelBuffer, time: time))
        }
    }
}
