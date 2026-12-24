import Foundation

/// The music for dance mode: four original loops made for Wakeout
/// (`Scripts/make_dance_tracks.py` — written and synthesized from scratch,
/// so there is nothing to license), or any song the user has imported.
struct DanceTrack: Identifiable, Hashable {
    let id: String
    let fileName: String
    /// Beats per minute, for the lights and for Wakey's moves.
    let bpm: Double
    /// An imported song's own name; nil for ours (see `title`).
    var importedName: String?

    var title: String {
        if let importedName { return importedName }
        switch id {
        case "disco_sunrise": return L("Disco Sunrise")
        case "neon_bounce":   return L("Neon Bounce")
        case "island_shake":  return L("Island Shake")
        default:              return L("Arcade Party")
        }
    }

    static let all: [DanceTrack] = [
        DanceTrack(id: "disco_sunrise", fileName: "disco_sunrise.caf", bpm: 118),
        DanceTrack(id: "neon_bounce", fileName: "neon_bounce.caf", bpm: 126),
        DanceTrack(id: "island_shake", fileName: "island_shake.caf", bpm: 104),
        DanceTrack(id: "arcade_party", fileName: "arcade_party.caf", bpm: 138),
    ]

    /// Stored on an alarm that wants a different track each time.
    static let mixID = ""

    static func imported(_ sound: AlarmSound) -> DanceTrack {
        DanceTrack(id: sound.id, fileName: sound.fileName, bpm: 120, importedName: sound.name)
    }

    /// The track to play for a stored choice. A song that has since been
    /// deleted, and "mix it up", give one of ours.
    static func pick(_ stored: String) -> DanceTrack {
        if let own = all.first(where: { $0.id == stored }) { return own }
        if stored.hasPrefix(AlarmSound.customPrefix),
           let sound = AlarmSound.custom.first(where: { $0.id == stored }) { return imported(sound) }
        return all.randomElement()!
    }

    /// What to call a stored choice in the alarm editor.
    static func title(of stored: String) -> String {
        if let own = all.first(where: { $0.id == stored }) { return own.title }
        if stored.hasPrefix(AlarmSound.customPrefix),
           let sound = AlarmSound.custom.first(where: { $0.id == stored }) { return sound.name }
        return L("Mix it up")
    }
}
