import AVFoundation

#if DEBUG && targetEnvironment(simulator)
/// Test builds in the Simulator make no noise: this player opens, loops,
/// fades and reports its volume like the real one, but what reaches the
/// Mac's speakers is silence. `-debugSound 1` lets it be heard.
final class AppAudioPlayer: AVAudioPlayer {
    private static let audible = UserDefaults.standard.bool(forKey: "debugSound")
    /// The volume it would have on a phone.
    private var asked: Float = 1

    override var volume: Float {
        get { Self.audible ? super.volume : asked }
        set { asked = newValue; super.volume = Self.audible ? newValue : 0 }
    }

    override func setVolume(_ volume: Float, fadeDuration duration: TimeInterval) {
        asked = volume
        if Self.audible { super.setVolume(volume, fadeDuration: duration) } else { super.volume = 0 }
    }

    override func play() -> Bool {
        if !Self.audible { super.volume = 0 }
        return super.play()
    }

    override func play(atTime time: TimeInterval) -> Bool {
        if !Self.audible { super.volume = 0 }
        return super.play(atTime: time)
    }
}
#else
typealias AppAudioPlayer = AVAudioPlayer
#endif
