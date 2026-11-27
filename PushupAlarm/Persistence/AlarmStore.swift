import Foundation
import Combine

/// Owns the list of alarms and persists them.
///
/// Milestone 0 uses `UserDefaults` + `Codable`: zero setup, no schema, and more
/// than enough for this app's size. The storage detail is deliberately hidden
/// behind this type so it can be swapped for SwiftData or a file later without
/// touching any UI code.
@MainActor
final class AlarmStore: ObservableObject {
    /// The app's one store. Owned by the process, not by a view: the alarm
    /// engine must be able to read the alarms in a launch that never builds
    /// any UI (the lock-screen alert's intent runs in the background).
    static let shared = AlarmStore()

    /// The current alarms, kept sorted by time. Read-only to the outside.
    @Published private(set) var alarms: [Alarm] = []

    /// Called after any change to the alarms (add / edit / delete / toggle).
    /// The engine wires this up to re-sync the scheduled notifications.
    var onAlarmsChanged: (([Alarm]) -> Void)?

    /// The wake-up alarms — what the alarm list shows. (The bedtime alarm
    /// lives in Settings.)

    var wakeAlarms: [Alarm] { alarms.filter { !$0.isBedtime } }

    /// The single bedtime alarm, if bedtime pushups are on.
    var bedtimeAlarm: Alarm? { alarms.first { $0.isBedtime } }

    private let defaults: UserDefaults
    private let storageKey = "alarms.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        load()
    }

    // MARK: - Mutations

    func add(_ alarm: Alarm) {
        alarms.append(alarm)
        sortAndSave()
    }

    func update(_ alarm: Alarm) {
        guard let index = alarms.firstIndex(where: { $0.id == alarm.id }) else { return }
        alarms[index] = alarm
        sortAndSave()
    }

    func delete(_ alarm: Alarm) {
        alarms.removeAll { $0.id == alarm.id }
        save()
    }

    func toggle(_ alarm: Alarm) {
        guard let index = alarms.firstIndex(where: { $0.id == alarm.id }) else { return }
        alarms[index].isEnabled.toggle()
        save()
    }

    // MARK: - Persistence

    private func sortAndSave() {
        alarms.sort { ($0.hour, $0.minute) < ($1.hour, $1.minute) }
        save()
    }

    private func save() {
        do {
            let data = try JSONEncoder().encode(alarms)
            defaults.set(data, forKey: storageKey)
        } catch {
        }
        onAlarmsChanged?(alarms)
    }

    private func load() {
        guard let data = defaults.data(forKey: storageKey) else { return }
        do {
            alarms = try JSONDecoder().decode([Alarm].self, from: data)
        } catch {
        }
    }
}
