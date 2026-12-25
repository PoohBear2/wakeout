import SwiftUI

/// The music that belongs to a challenge. Dance and the flying game play
/// theirs INSTEAD of the alarm tone; every success screen plays the victory
/// tune. All of it is original (`Scripts/make_dance_tracks.py`,
/// `Scripts/make_game_music.py`), so there is nothing to license.
enum ChallengeMusic {
    static let flight = "sky_hop.caf"
    static let victory = "you_did_it.caf"

    /// What to play in the alarm tone's place, or nil: the exercises and the
    /// item hunt keep the alarm the user chose.
    static func file(for exercise: Exercise, song: String) -> String? {
        switch exercise {
        case .dance:  DanceTrack.pick(song).fileName
        case .flight: flight
        default:      nil
        }
    }
}

extension View {
    /// A game's music in practice and try-outs: starts with the screen,
    /// stops when the game is over or the app is left. During a real alarm
    /// it does nothing — there the ring itself plays the music (see
    /// `AlarmEngine.beginRinging`).
    func practiceMusic(_ fileName: String?, setup: ChallengeSetup, finished: Bool) -> some View {
        modifier(PracticeMusic(fileName: setup.showsClose || setup.isFreeWorkout ? fileName : nil, finished: finished))
    }
}

private struct PracticeMusic: ViewModifier {
    let fileName: String?
    let finished: Bool

    func body(content: Content) -> some View {
        content
            .onAppear(perform: start)
            .onChange(of: fileName) { _, _ in start() }
            .onChange(of: finished) { _, done in if done { stop() } }
            .onAppActivity { active in active ? start() : stop() }
            .onDisappear(perform: stop)
    }

    private func start() {
        guard let fileName, !finished, !RingtonePlayer.shared.isPlayingPracticeMusic else { return }
        RingtonePlayer.shared.startPracticeMusic(fileName)
    }
    private func stop() {
        guard fileName != nil, !RingtonePlayer.shared.isRinging else { return }
        RingtonePlayer.shared.stopPreview()
    }
}
