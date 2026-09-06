import Foundation

/// The alarm ringtone library (Milestone 5).
///
/// Each sound is a looping `.wav` bundled with the app. `id` is the stable value
/// stored on an `Alarm` (`alarm.sound`); `fileName` is the bundle resource used
/// both by `RingtonePlayer` (the loud in-app ringer) and as the notification
/// sound. `displayName` is what the picker shows.
struct AlarmSound: Identifiable, Hashable {
    let id: String
    let displayName: String
    let fileName: String
    /// Calm tones reserved for the bedtime alarm — never offered in the
    /// wake-up picker, never Pro-gated.
    var bedtimeOnly = false

    /// The full library, in picker order. "Classic" reuses the M4 alarm tone.
    static let all: [AlarmSound] = [
        AlarmSound(id: "default", displayName: "Classic", fileName: "alarm_loop.wav"),
        AlarmSound(id: "radar",   displayName: "Radar",   fileName: "radar.wav"),
        AlarmSound(id: "chimes",  displayName: "Chimes",  fileName: "chimes.wav"),
        AlarmSound(id: "beacon",  displayName: "Beacon",  fileName: "beacon.wav"),
        AlarmSound(id: "pulse",   displayName: "Pulse",   fileName: "pulse.wav"),
        AlarmSound(id: "sonar",   displayName: "Sonar",   fileName: "sonar.wav"),
        // Bedtime: a soft pentatonic bell phrase over a slow pad, mixed well
        // below full scale. Loops seamlessly (12 s, faded ends).
        AlarmSound(id: "dusk",    displayName: "Dusk",    fileName: "dusk.wav", bedtimeOnly: true),
    ]

    /// What the wake-up alarm's sound picker offers.
    static let pickable: [AlarmSound] = all.filter { !$0.bedtimeOnly }

    static let `default` = all[0]
    /// The bedtime alarm's tone.
    static let bedtime = all.first { $0.id == "dusk" }!

    /// Resolve a stored sound identifier to a sound. Falls back to Classic, and
    /// also accepts legacy display-name values (e.g. "Default", "Radar") that
    /// older alarms may have saved before the library existed.
    static func resolve(_ stored: String?) -> AlarmSound {
        guard let stored else { return .default }
        if let byID = all.first(where: { $0.id == stored }) { return byID }
        if let byName = all.first(where: { $0.displayName.caseInsensitiveCompare(stored) == .orderedSame }) { return byName }
        return .default
    }
}
