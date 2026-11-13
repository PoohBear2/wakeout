import SwiftUI
import AVFoundation

/// A SwiftUI wrapper around an `AVCaptureVideoPreviewLayer` that shows the live
/// camera feed for the given session.
struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.videoPreviewLayer.session = session
        view.videoPreviewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {
        // A restarted camera (background → foreground) is a NEW session;
        // point the reused layer at it instead of the dead one.
        if uiView.videoPreviewLayer.session !== session {
            uiView.videoPreviewLayer.session = session
        }
    }

    /// The preview is leaving the screen (the challenge just finished).
    /// Releasing a preview layer whose session is still shutting down makes
    /// the MAIN thread wait for the camera to stop — a visible freeze right
    /// as the success screen appears. So the view is kept alive until the
    /// session has stopped on a background queue, and only then let go.
    static func dismantleUIView(_ uiView: PreviewView, coordinator: ()) {
        guard let session = uiView.videoPreviewLayer.session else { return }
        DispatchQueue.global(qos: .userInitiated).async {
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
}
