import Foundation

/// Persistent, cross-process diagnostic log for the alarm system.
///
/// Every scheduling decision, daemon write, ring, and enforcement event is
/// appended here (as well as printed to the Xcode console), so "why didn't my
/// alarm ring?" can be answered from the device itself, after the fact:
/// Settings → Diagnostics → Alarm Diagnostics.
///
/// Storage: a capped array of lines in `UserDefaults`, mirrored in memory.
/// The stored array is read ONCE (lazily, on the first log or read in this
/// process) so events logged by an App Intent's separate background launch
/// of the app are picked up; every `log` appends to the in-memory copy and
/// the write to defaults is debounced (~1 s after the last log) instead of a
/// full read+write per call.
@MainActor
enum AlarmDiagnostics {
    private static let key = "alarmDiagnostics.v1"
    private static let cap = 400

    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMM d, HH:mm:ss"
        return f
    }()

    /// In-memory log, oldest → newest. Loaded from defaults on first access.
    private static var lines: [String] = {
        UserDefaults.standard.stringArray(forKey: key) ?? []
    }()

    /// Pending debounced write, if any.
    private static var pendingFlush: DispatchWorkItem?

    /// Append one event (and echo it to the console in debug builds).
    static func log(_ message: String) {
        let line = "\(stamp.string(from: Date()))  \(message)"
#if DEBUG
        print("[AlarmLog] \(line)")
#endif
        lines.append(line)
        if lines.count > cap { lines.removeFirst(lines.count - cap) }
        scheduleFlush()
    }

    /// Coalesce bursts of log calls into one defaults write, ~1 s after the
    /// last one.
    private static func scheduleFlush() {
        pendingFlush?.cancel()
        let work = DispatchWorkItem {
            MainActor.assumeIsolated {
                flush()
            }
        }
        pendingFlush = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }

    /// Write the in-memory log to defaults now. Called on a debounce after
    /// `log`, and explicitly when the app leaves the foreground so nothing
    /// is lost if the process is killed shortly after.
    static func flush() {
        pendingFlush?.cancel()
        pendingFlush = nil
        UserDefaults.standard.set(lines, forKey: key)
    }

    /// All recorded events, newest first.
    static func entries() -> [String] {
        lines.reversed()
    }

    static func clear() {
        pendingFlush?.cancel()
        pendingFlush = nil
        lines = []
        UserDefaults.standard.removeObject(forKey: key)
    }
}
