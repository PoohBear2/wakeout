import Foundation
import WidgetKit

/// Bridges data from the app to the PushupWidget extension.
///
/// The app writes the next-alarm time and current streak into the shared
/// **App Group** container; the widget extension reads the same keys and
/// renders them on the lock screen (accessory widgets) and home screen.
///
/// Requires the App Group `group.com.jerryzhou.PushupAlarm` to be enabled on
/// BOTH the app target and the widget target (see WIDGET_SETUP.md). Until it
/// is, `UserDefaults(suiteName:)` returns nil and this is a safe no-op.
///
/// NOTE: the lock screen's own "Alarm set for 7:00" line under the clock is
/// Apple's Clock-app integration — there is no API for third-party alarms to
/// appear there. The accessory widget is the supported equivalent: the user
/// adds it to their (Sleep-Focus-linked) lock screen once, and it always
/// shows the next Wakeout alarm.
enum WidgetBridge {
    static let appGroup = "group.com.jerryzhou.PushupAlarm"
    static let keyNextAlarm = "widget.nextAlarm"   // Double (timeIntervalSince1970)
    static let keyStreak    = "widget.streak"      // Int
    static let keyTotal     = "widget.totalPushups" // Int — all-time cumulative
    /// JSON `[[hour, minute, [weekday…]]]` for every ENABLED alarm, so the
    /// widget can roll to the next occurrence by itself after a fire
    /// instead of showing "No alarm set" until the app next runs.
    static let keySchedule  = "widget.schedule"

    /// Called from `AlarmEngine.rescheduleAll` — i.e. on launch, on every
    /// alarm change, and after every resolved challenge — so the widget can
    /// never drift far from the truth.
    static func save(alarms: [Alarm], streak: Int, totalPushups: Int) {
        guard let defaults = UserDefaults(suiteName: appGroup) else { return }

        let enabled = alarms.filter(\.isEnabled)
        let nextAlarm = enabled.compactMap { $0.nextFireDate() }.min()
        let schedule: [[Any]] = enabled
            .sorted { ($0.hour, $0.minute) < ($1.hour, $1.minute) }
            .map { alarm -> [Any] in [alarm.hour, alarm.minute, alarm.repeatDays.map(\.rawValue).sorted()] }
        let scheduleData = (try? JSONSerialization.data(withJSONObject: schedule)) ?? Data()

        // Only reload the widget when something actually changed — this runs
        // on every reschedule (launch, activation, every alarm edit), and a
        // reload storm burns the widget's daily refresh budget for nothing.
        let storedNext: Double? = defaults.object(forKey: keyNextAlarm) == nil
            ? nil : defaults.double(forKey: keyNextAlarm)
        let newNext = nextAlarm?.timeIntervalSince1970
        let unchanged = storedNext == newNext
            && defaults.integer(forKey: keyStreak) == streak
            && defaults.integer(forKey: keyTotal) == totalPushups
            && defaults.data(forKey: keySchedule) == scheduleData
        if unchanged { return }

        if let newNext {
            defaults.set(newNext, forKey: keyNextAlarm)
        } else {
            defaults.removeObject(forKey: keyNextAlarm)
        }
        defaults.set(streak, forKey: keyStreak)
        defaults.set(totalPushups, forKey: keyTotal)
        defaults.set(scheduleData, forKey: keySchedule)
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Force a widget re-render when something OTHER than the three stored
    /// values changed — today that's the in-app language, which the widget
    /// reads from the App Group but `save` doesn't compare.
    static func reload() {
        WidgetCenter.shared.reloadAllTimelines()
    }
}
