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
}

/// A UIView whose backing layer is an AVCaptureVideoPreviewLayer.
final class PreviewView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

    var videoPreviewLayer: AVCaptureVideoPreviewLayer {
        // Safe: layerClass guarantees this type.
        layer as! AVCaptureVideoPreviewLayer
    }
}
