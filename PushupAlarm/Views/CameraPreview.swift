import SwiftUI
import AVFoundation

/// Every camera session in the app is built, started and stopped here: one
/// at a time, in the order asked.
///
/// Starting a camera takes a moment, and screens come and go faster than
/// that (an alarm opening the app sends it to the front, sometimes to the
/// back and to the front again, within a second; practice hands the camera
/// to a ringing alarm). On separate threads the old session's stop and the
/// new one's start ran in whatever order they happened to: a session that
/// was already given up could finish starting AFTER its replacement and take
/// the camera away from it, and then be stopped — leaving the screen with a
/// session that shows nothing, for good. In one line, a stop asked for
/// before a start always happens before it.
enum CameraQueue {
    static let queue = DispatchQueue(label: "wakeout.camera", qos: .userInitiated)

    static func run<T>(_ work: @escaping () -> T) async -> T {
        await withCheckedContinuation { done in
            queue.async { done.resume(returning: work()) }
        }
    }

    static func stop(_ session: AVCaptureSession) {
        queue.async { session.stopRunning() }
    }
}

extension AVCaptureSession {
    /// iPad: the camera stays on while another app's window is on screen
    /// too. Without this the system takes the camera away whenever the app
    /// is not alone in front, and the picture is black. Call while
    /// configuring.
    nonisolated func keepCameraWhenNotAlone() {
        if isMultitaskingCameraAccessSupported { isMultitaskingCameraAccessEnabled = true }
    }
}

/// A SwiftUI wrapper around an `AVCaptureVideoPreviewLayer` that shows the live
/// camera feed for the given session.
struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.videoPreviewLayer.session = session
        view.videoPreviewLayer.videoGravity = .resizeAspectFill
        view.followHorizonIfNeeded()
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {
        // A restarted camera (background → foreground) is a NEW session;
        // point the reused layer at it instead of the dead one.
        if uiView.videoPreviewLayer.session !== session {
            uiView.videoPreviewLayer.session = session
        }
        uiView.followHorizonIfNeeded()
    }

    /// The preview is leaving the screen (the challenge just finished).
    /// Releasing a preview layer whose session is still shutting down makes
    /// the MAIN thread wait for the camera to stop — a visible freeze right
    /// as the success screen appears. So the view is kept alive until the
    /// session has stopped on a background queue, and only then let go.
    static func dismantleUIView(_ uiView: PreviewView, coordinator: ()) {
        guard let session = uiView.videoPreviewLayer.session else { return }
        CameraQueue.queue.async {
            session.stopRunning()   // no-op if the detector already stopped it
            DispatchQueue.main.async {
                uiView.videoPreviewLayer.session = nil
            }
        }
    }
}

/// A UIView whose backing layer is an AVCaptureVideoPreviewLayer.
final class PreviewView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

    var videoPreviewLayer: AVCaptureVideoPreviewLayer {
        // Safe: layerClass guarantees this type.
        layer as! AVCaptureVideoPreviewLayer
    }

    private var horizon: HorizonLevelRotation?
    private weak var horizonSession: AVCaptureSession?

    /// iPad only: the interface rotates there, so the picture has to be
    /// turned to stay upright. (The iPhone app is portrait-locked and the
    /// layer's default is already right.)
    func followHorizonIfNeeded() {
        guard Layout.isPad, let session = videoPreviewLayer.session,
              session !== horizonSession,
              let device = (session.inputs.first as? AVCaptureDeviceInput)?.device else { return }
        horizonSession = session
        let layer = videoPreviewLayer
        horizon = HorizonLevelRotation(device: device, previewLayer: layer) { [weak layer] angle in
            guard let connection = layer?.connection,
                  connection.isVideoRotationAngleSupported(angle) else { return }
            connection.videoRotationAngle = angle
        }
    }
}

/// Keeps a camera connection upright as the device turns, using the system's
/// rotation coordinator. With a preview layer it reports the angle for that
/// layer (which follows the interface orientation); without one, the angle
/// that makes captured frames level with the horizon (which follows gravity
/// — what the pose model needs, however the iPad is propped).
final class HorizonLevelRotation {
    private let coordinator: AVCaptureDevice.RotationCoordinator
    private var observation: NSKeyValueObservation?

    init(device: AVCaptureDevice, previewLayer: AVCaptureVideoPreviewLayer?,
         apply: @escaping (CGFloat) -> Void) {
        coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: previewLayer)
        if previewLayer != nil {
            observation = coordinator.observe(\.videoRotationAngleForHorizonLevelPreview,
                                              options: [.initial, .new]) { c, _ in
                apply(c.videoRotationAngleForHorizonLevelPreview)
            }
        } else {
            observation = coordinator.observe(\.videoRotationAngleForHorizonLevelCapture,
                                              options: [.initial, .new]) { c, _ in
                apply(c.videoRotationAngleForHorizonLevelCapture)
            }
        }
    }
}

// MARK: - Skeleton overlay

/// The pose model's view of the user, drawn over the camera picture: the
/// joints it can see and the bones between them. It is the most direct
/// answer to "can it see me?" — a limb with no line on it is a limb the
/// tracker can't judge.
///
/// Laid over the full-screen preview (same frame, safe area ignored) and
/// mapped the same way the preview maps the camera: aspect-fill, mirrored.
struct SkeletonOverlay: View {
    @ObservedObject var feed: SkeletonFeed
    /// The phone is lying on its side (floor moves on an iPhone): the user
    /// is upright in the detection frames but turned 90° on the
    /// portrait-locked screen, top of the phone to their left.
    let sideways: Bool
    var color: Color = .white
    /// Dance mode: head and shoulders are enough to be a person (the hips
    /// may be below the picture), so only points the model is sure of are
    /// drawn.
    var upperBody = false

    private static let bones: [(Joint, Joint)] = [
        (.leftShoulder, .rightShoulder), (.leftHip, .rightHip),
        (.leftShoulder, .leftHip), (.rightShoulder, .rightHip),
        (.leftShoulder, .leftElbow), (.leftElbow, .leftWrist),
        (.rightShoulder, .rightElbow), (.rightElbow, .rightWrist),
        (.leftHip, .leftKnee), (.leftKnee, .leftAnkle),
        (.rightHip, .rightKnee), (.rightKnee, .rightAnkle),
    ]
    private static let joints: [Joint] = [
        .nose, .leftShoulder, .rightShoulder, .leftElbow, .rightElbow, .leftWrist, .rightWrist,
        .leftHip, .rightHip, .leftKnee, .rightKnee, .leftAnkle, .rightAnkle,
    ]
    /// Same floor the trackers use for the legs.
    private static let minScore = 0.15

    var body: some View {
        let frame = feed.frame, flipped = feed.flipped, sideways = sideways, color = color, upperBody = upperBody
        return Canvas { context, size in
            // No ghost limbs: with nobody in the picture the model still
            // returns points, and they must not be drawn as a body.
            guard let frame, frame.width > 0, frame.height > 0,
                  upperBody ? frame.hasUpperBody : frame.hasPerson else { return }
            let minScore = upperBody ? 0.32 : Self.minScore
            // The picture as the user sees themselves (upright): on its
            // side, that space is the screen turned a quarter.
            let viewW = sideways ? size.height : size.width
            let viewH = sideways ? size.width : size.height
            let scale = max(viewW / frame.width, viewH / frame.height)
            let drawnW = frame.width * scale, drawnH = frame.height * scale

            func point(_ joint: Joint) -> CGPoint? {
                let k = frame[joint]
                guard k.score >= minScore else { return nil }
                let x = flipped ? 1 - k.x : k.x
                let right = (viewW - drawnW) / 2 + x * drawnW          // from the user's left
                let down = (viewH - drawnH) / 2 + (1 - k.y) * drawnH   // from the top
                // On its side: the user's "up" is the screen's right edge
                // and their "right" is the bottom of the screen.
                return sideways ? CGPoint(x: viewH - down, y: right) : CGPoint(x: right, y: down)
            }

            var lines = Path()
            for (a, b) in Self.bones {
                guard let p = point(a), let q = point(b) else { continue }
                lines.move(to: p)
                lines.addLine(to: q)
            }
            context.stroke(lines, with: .color(.black.opacity(0.35)),
                           style: StrokeStyle(lineWidth: 7, lineCap: .round))
            context.stroke(lines, with: .color(color),
                           style: StrokeStyle(lineWidth: 4, lineCap: .round))
            for joint in Self.joints {
                guard let p = point(joint) else { continue }
                let r: CGFloat = joint == .nose ? 7 : 5.5
                let dot = Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
                context.fill(dot, with: .color(.white))
                context.stroke(dot, with: .color(color), lineWidth: 2)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
