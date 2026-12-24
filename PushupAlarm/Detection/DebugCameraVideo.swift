#if DEBUG
import AVFoundation
import SwiftUI
import UIKit

/// A film standing in for the camera (`-debugCameraVideo <path>`): plays on
/// a loop, shows behind the game and feeds its frames to the real pose
/// model on a background queue. DEBUG only.
final class DebugCameraVideo: NSObject, @unchecked Sendable {
    let player: AVQueuePlayer
    private let looper: AVPlayerLooper
    private let estimator = PoseEstimator(focus: .body)
    private let queue = DispatchQueue(label: "debug.camera.video", qos: .userInitiated)
    private var timer: DispatchSourceTimer?
    private var observation: NSKeyValueObservation?
    private var output: AVPlayerItemVideoOutput?

    init(url: URL, onFrame: @escaping (PoseFrame) -> Void) {
        let item = AVPlayerItem(url: url)
        player = AVQueuePlayer()
        looper = AVPlayerLooper(player: player, templateItem: item)
        super.init()
        player.isMuted = true
        observation = player.observe(\.currentItem, options: [.initial, .new]) { [weak self] player, _ in
            guard let self, let item = player.currentItem else { return }
            let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
            item.add(output)
            self.queue.async { self.output = output }
        }
        player.play()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: 1.0 / 24)
        timer.setEventHandler { [weak self] in
            guard let self, let output = self.output else { return }
            let now = CACurrentMediaTime()
            let time = output.itemTime(forHostTime: now)
            guard output.hasNewPixelBuffer(forItemTime: time),
                  let buffer = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil) else { return }
            autoreleasepool { onFrame(self.estimator.estimate(buffer, time: now)) }
        }
        timer.resume()
        self.timer = timer
    }

    func stop() {
        timer?.cancel()
        timer = nil
        player.pause()
    }
}

/// What is behind a camera game when there is no camera.
struct DebugCameraBackground: View {
    @ObservedObject var detector: ExerciseDetector
    let season: Season

    var body: some View {
        if let video = detector.debugVideo {
            DebugVideoLayer(player: video.player).ignoresSafeArea()
        } else {
            CameraGamePlaceholder(season: season)
        }
    }
}

private struct DebugVideoLayer: UIViewRepresentable {
    let player: AVPlayer

    final class LayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
    }

    func makeUIView(context: Context) -> LayerView {
        let view = LayerView()
        let layer = view.layer as! AVPlayerLayer
        layer.player = player
        layer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: LayerView, context: Context) {}
}
#endif
