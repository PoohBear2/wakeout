import SwiftUI
import AVFoundation

/// The "how it works" demo (Milestone 15): a real recording of a real
/// alarm being beaten — 12 pushups on the floor, landscape, the app's own
/// rep counter visible in frame — looping silently, with the step caption
/// and the app's clean rep sounds fired at the exact moments each rep
/// bottoms out and tops out in the footage. Replaces the silhouette
/// animation; the captions it taught with are unchanged.
///
/// `Media/onboarding-demo.mp4` is 6.0 s → 35.0 s of the source recording
/// (the clip ends where the last rep is done, before the "Finish" tap and
/// the celebration screen), 1024×498, H.264, no audio track.
struct OnboardingDemoPage: View {
    /// True while this page is the one on screen; the loop runs only then.
    let active: Bool

    @State private var caption = ""
    @State private var reps = 0

    var body: some View {
        VStack(spacing: 22) {
            Spacer()
            Text(L("Your alarm stops when you move"))
                .font(.largeTitle.weight(.bold))
                .tracking(-0.5)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 12)

            LoopingVideoView(active: active, onTick: handle)
                .aspectRatio(1024.0 / 498.0, contentMode: .fit)
                // The recording has half a back arrow at its left edge: a touch
                // of zoom leaves it out.
                .scaleEffect(1.05, anchor: .bottomTrailing)
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(Theme.edge, lineWidth: 1))
                .shadow(color: Theme.indigo.opacity(0.20), radius: 18, y: 8)
                .padding(.horizontal, 4)
                .frame(maxWidth: 640)

            // A FIXED-height slot for the step caption: the text swaps, the
            // layout never moves (a one-line vs two-line caption used to
            // shove the video and title up and down on every step).
            Text(caption.isEmpty ? " " : caption)
                .font(.body.weight(.semibold))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 32)
                .frame(maxWidth: .infinity)
                .frame(height: 56)
                .contentTransition(.opacity)
                .animation(.easeInOut(duration: 0.2), value: caption)
            Spacer()
            Spacer()
        }
        .padding()
        .onChange(of: active) { _, on in
            if on { _ = RepSounds.shared } else { caption = "" }
        }
    }

    // MARK: - Rep timeline (seconds into the clip)

    /// When each rep bottoms out (the ding) and tops out (the check-off),
    /// measured from the recording's own audio and offset by the 6.0 s trim.
    private static let bottoms: [Double] = [1.3, 3.6, 5.7, 7.85, 10.2, 12.45, 14.9, 17.3, 19.7, 22.15, 24.55, 27.05]
    private static let tops:    [Double] = [2.45, 4.6, 6.7, 8.85, 11.2, 13.55, 15.85, 18.3, 20.7, 23.15, 25.7, 28.05]

    /// Called ~10× per second with the playhead position. Fires a sound
    /// and swaps the caption the first time the playhead crosses each mark.
    @State private var firedBottom = 0
    @State private var firedTop = 0

    private func handle(_ t: Double) {
        // The loop wrapped: reset and show the intro caption.
        if t < 0.3 {
            firedBottom = 0; firedTop = 0; reps = 0
            caption = "🤸 " + L("Fit the silhouette")
            return
        }
        if firedBottom < Self.bottoms.count, t >= Self.bottoms[firedBottom] {
            firedBottom += 1
            RepSounds.shared.bottom()          // ding! — bottom registered
            caption = "⬆️ " + L("Push back up — that’s one rep!")
        }
        if firedTop < Self.tops.count, t >= Self.tops[firedTop] {
            firedTop += 1
            reps += 1
            RepSounds.shared.rep()             // check-off! — rep counted
            caption = "⬇️ " + L("Go down until the ding")
        }
        // Before the first rep, the "go down" prompt leads in.
        if firedBottom == 0, t >= 0.3 { caption = "⬇️ " + L("Go down until the ding") }
    }
}

// MARK: - AVPlayerLayer wrapper

/// A silent, looping, gravity-fill video. Plays only while `active`; pauses
/// (and rewinds) otherwise so a background page never burns CPU.
private struct LoopingVideoView: UIViewRepresentable {
    let active: Bool
    let onTick: (Double) -> Void

    func makeUIView(context: Context) -> PlayerView {
        let v = PlayerView()
        v.configure(onTick: onTick)
        return v
    }

    func updateUIView(_ v: PlayerView, context: Context) {
        v.onTick = onTick
        active ? v.play() : v.stop()
    }

    static func dismantleUIView(_ v: PlayerView, coordinator: ()) { v.stop() }

    final class PlayerView: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        private var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
        private var player: AVQueuePlayer?
        private var looper: AVPlayerLooper?
        private var timeObserver: Any?
        var onTick: ((Double) -> Void)?

        func configure(onTick: @escaping (Double) -> Void) {
            self.onTick = onTick
            guard let url = Bundle.main.url(forResource: "onboarding-demo", withExtension: "mp4") else { return }
            let item = AVPlayerItem(url: url)
            let player = AVQueuePlayer()
            player.isMuted = true
            // Don't let a silent demo pause the user's music or claim the
            // audio session — the rep sounds go through RepSounds.
            player.audiovisualBackgroundPlaybackPolicy = .pauses
            looper = AVPlayerLooper(player: player, templateItem: item)
            playerLayer.player = player
            playerLayer.videoGravity = .resizeAspectFill
            self.player = player
            timeObserver = player.addPeriodicTimeObserver(
                forInterval: CMTime(value: 1, timescale: 10), queue: .main) { [weak self] t in
                self?.onTick?(t.seconds)
            }
        }

        func play() {
            guard let player, player.rate == 0 else { return }
            player.play()
        }

        func stop() {
            guard let player else { return }
            player.pause()
            player.seek(to: .zero)
        }

        deinit {
            if let timeObserver { player?.removeTimeObserver(timeObserver) }
        }
    }
}
