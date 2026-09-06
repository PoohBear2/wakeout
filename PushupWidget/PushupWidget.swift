import WidgetKit
import SwiftUI

// MARK: - Widget EXTENSION target file
//
// This file belongs to the SEPARATE "PushupWidget" extension target — NOT the
// app target (it declares its own @main and would collide with the app).
// See WIDGET_SETUP.md at the repo root for the exact Xcode steps: create the
// target, replace its template files with this one, and enable the shared
// App Group `group.com.jerryzhou.PushupAlarm` on BOTH targets.
//
// Families:
//   • accessoryInline      — one line under/above the lock-screen clock:
//                            "Pushups 7:00 AM" — the third-party equivalent of
//                            Clock's "Alarm set" text (which has no public API).
//   • accessoryCircular    — small round lock-screen slot.
//   • accessoryRectangular — larger lock-screen slot with time + streak.
//   • systemSmall/Medium   — home-screen widget (next alarm + streak).

private let appGroup = "group.com.jerryzhou.PushupAlarm"
private let keyNextAlarm = "widget.nextAlarm"
private let keyStreak = "widget.streak"
private let keyTotal = "widget.totalPushups"
private let keySchedule = "widget.schedule"   // JSON [[hour, minute, [weekdays]]] of ENABLED alarms
private let keyLanguage = "appLanguage.v1"   // written by the app's L10n

// MARK: - Widget-side localization
//
// The widget extension can't share the app's Localization.swift without
// target surgery, so its handful of strings live here. The language code is
// read from the shared App Group (the app writes it on every change).

private func widgetLanguage(_ defaults: UserDefaults?) -> String {
    // An explicit in-app choice (written by the app's L10n) wins; otherwise
    // follow the iPhone's language setting, like the app does.
    if let stored = defaults?.string(forKey: keyLanguage) {
        return stored
    }
    let supported = ["en", "es", "fr", "de", "pt", "zh", "ja", "hi"]
    // Only the iPhone's primary language counts — anything the app doesn't
    // support falls back to English, matching the app's behavior.
    if let id = Locale.preferredLanguages.first?.lowercased(),
       let match = supported.first(where: { id.hasPrefix($0) }) {
        return match
    }
    return "en"
}

private func widgetLocale(_ language: String) -> Locale {
    switch language {
    case "es": return Locale(identifier: "es_ES")
    case "fr": return Locale(identifier: "fr_FR")
    case "de": return Locale(identifier: "de_DE")
    case "pt": return Locale(identifier: "pt_BR")
    case "zh": return Locale(identifier: "zh_Hans_CN")
    case "ja": return Locale(identifier: "ja_JP")
    case "hi": return Locale(identifier: "hi_IN")
    default:
        // English follows the DEVICE's region / 24-hour preference (same
        // rule as `AppLanguage.englishLocale` in the app).
        let device = Locale.autoupdatingCurrent
        if device.language.languageCode?.identifier == "en" { return device }
        return Locale(identifier: "en_\(device.region?.identifier ?? "US")")
    }
}

/// Translate one of the widget's strings into the app's selected language.
private func PushupWidget_WL(_ key: String, _ language: String) -> String {
    widgetTable[language]?[key] ?? key
}

private let widgetTable: [String: [String: String]] = [
    "es": ["Your next alarm and current streak.": "Tu próxima alarma y tu racha actual.", "d": "d", "Pushups": "Flexiones", "No pushup alarm": "Sin alarma de flexiones",
           "No alarm set": "Sin alarma", "Next alarm": "Próxima alarma",
           "total": "total", "day streak": "días de racha",
           "pushups all-time": "flexiones en total",
           "Today": "Hoy", "Tomorrow": "Mañana", "Tmrw": "Mañana"],
    "fr": ["Your next alarm and current streak.": "Votre prochaine alarme et votre série en cours.", "d": "j", "Pushups": "Pompes", "No pushup alarm": "Pas d'alarme pompes",
           "No alarm set": "Aucune alarme", "Next alarm": "Prochaine alarme",
           "total": "total", "day streak": "jours de série",
           "pushups all-time": "pompes au total",
           "Today": "Auj.", "Tomorrow": "Demain", "Tmrw": "Demain"],
    "de": ["Your next alarm and current streak.": "Dein nächster Wecker und deine aktuelle Serie.", "d": "T", "Pushups": "Liegestütze", "No pushup alarm": "Kein Liegestütz-Wecker",
           "No alarm set": "Kein Wecker", "Next alarm": "Nächster Wecker",
           "total": "gesamt", "day streak": "Tage-Serie",
           "pushups all-time": "Liegestütze insgesamt",
           "Today": "Heute", "Tomorrow": "Morgen", "Tmrw": "Morgen"],
    "pt": ["Your next alarm and current streak.": "Seu próximo alarme e sua sequência atual.", "d": "d", "Pushups": "Flexões", "No pushup alarm": "Sem alarme de flexões",
           "No alarm set": "Sem alarme", "Next alarm": "Próximo alarme",
           "total": "total", "day streak": "dias seguidos",
           "pushups all-time": "flexões no total",
           "Today": "Hoje", "Tomorrow": "Amanhã", "Tmrw": "Amanhã"],
    "zh": ["Your next alarm and current streak.": "下一个闹钟和当前连续天数。", "d": "天", "Pushups": "俯卧撑", "No pushup alarm": "没有俯卧撑闹钟",
           "No alarm set": "未设闹钟", "Next alarm": "下一个闹钟",
           "total": "总计", "day streak": "天连续",
           "pushups all-time": "个俯卧撑(累计)",
           "Today": "今天", "Tomorrow": "明天", "Tmrw": "明天"],
    "ja": ["Your next alarm and current streak.": "次のアラームと現在の連続記録。", "d": "日", "Pushups": "腕立て", "No pushup alarm": "腕立てアラームなし",
           "No alarm set": "アラームなし", "Next alarm": "次のアラーム",
           "total": "合計", "day streak": "日連続",
           "pushups all-time": "回(累計)",
           "Today": "今日", "Tomorrow": "明日", "Tmrw": "明日"],
    "hi": ["Your next alarm and current streak.": "आपका अगला अलार्म और वर्तमान स्ट्रीक।", "d": "दिन", "Pushups": "पुशअप", "No pushup alarm": "कोई पुशअप अलार्म नहीं",
           "No alarm set": "कोई अलार्म नहीं", "Next alarm": "अगला अलार्म",
           "total": "कुल", "day streak": "दिन की स्ट्रीक",
           "pushups all-time": "पुशअप (कुल)",
           "Today": "आज", "Tomorrow": "कल", "Tmrw": "कल"],
]

struct PushupEntry: TimelineEntry {
    let date: Date
    let nextAlarm: Date?
    let streak: Int
    let total: Int          // all-time cumulative pushups
    /// Resolved once per timeline build so the views don't re-open the App
    /// Group and re-resolve the language a dozen times per render.
    var language: String = "en"
    var locale: Locale { widgetLocale(language) }
}

/// One enabled alarm's schedule, mirrored from the app (`WidgetBridge`), so
/// the widget can work out the NEXT occurrence on its own — a repeating
/// alarm no longer goes blank after it fires until the app next runs.
private struct AlarmSlot {
    let hour: Int
    let minute: Int
    let weekdays: [Int]     // Calendar weekday numbers; empty = one-off

    /// Next fire strictly after `reference`, same rule as `Alarm.nextFireDate`.
    func next(after reference: Date) -> Date? {
        let cal = Calendar.current
        if weekdays.isEmpty {
            return cal.nextDate(after: reference,
                                matching: DateComponents(hour: hour, minute: minute),
                                matchingPolicy: .nextTime)
        }
        return weekdays.compactMap { day in
            cal.nextDate(after: reference,
                         matching: DateComponents(hour: hour, minute: minute, weekday: day),
                         matchingPolicy: .nextTime)
        }.min()
    }

    static func load(from defaults: UserDefaults?) -> [AlarmSlot] {
        guard let data = defaults?.data(forKey: keySchedule),
              let raw = try? JSONSerialization.jsonObject(with: data) as? [[Any]] else { return [] }
        return raw.compactMap { item in
            guard item.count == 3, let h = item[0] as? Int, let m = item[1] as? Int,
                  let days = item[2] as? [Int] else { return nil }
            return AlarmSlot(hour: h, minute: m, weekdays: days)
        }
    }
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> PushupEntry {
        PushupEntry(date: .now, nextAlarm: .now.addingTimeInterval(8 * 3600), streak: 3, total: 1250)
    }

    func getSnapshot(in context: Context, completion: @escaping (PushupEntry) -> Void) {
        completion(entries(from: .now).first ?? placeholder(in: context))
    }

    /// Everything that changes on this widget is known in advance: the next
    /// alarm passing (show the one after it), and midnight (the
    /// "Today"/"Tomorrow" labels). So the timeline carries an entry for each
    /// of those moments over the next ~day and asks for ONE system reload
    /// afterwards — instead of one reload every 30 minutes, which blew
    /// through WidgetKit's daily budget and got the important post-alarm
    /// refresh throttled. The app still forces a reload on every alarm
    /// change via `WidgetCenter`.
    func getTimeline(in context: Context, completion: @escaping (Timeline<PushupEntry>) -> Void) {
        let now = Date()
        let list = entries(from: now)
        let last = list.last?.date ?? now
        completion(Timeline(entries: list, policy: .after(max(last, now.addingTimeInterval(3600)))))
    }

    private func entries(from now: Date) -> [PushupEntry] {
        let defaults = UserDefaults(suiteName: appGroup)
        let language = widgetLanguage(defaults)
        let streak = defaults?.integer(forKey: keyStreak) ?? 0
        let total = defaults?.integer(forKey: keyTotal) ?? 0
        let slots = AlarmSlot.load(from: defaults)
        let legacyNext: Date? = {
            let ts = defaults?.double(forKey: keyNextAlarm) ?? 0
            return ts > now.timeIntervalSince1970 ? Date(timeIntervalSince1970: ts) : nil
        }()

        func nextAlarm(after date: Date) -> Date? {
            // The schedule is authoritative when present; fall back to the
            // single mirrored timestamp written by older app builds.
            slots.isEmpty ? legacyNext.flatMap { $0 > date ? $0 : nil }
                          : slots.compactMap { $0.next(after: date) }.min()
        }

        var result = [PushupEntry(date: now, nextAlarm: nextAlarm(after: now),
                                  streak: streak, total: total, language: language)]
        let horizon = now.addingTimeInterval(36 * 3600)
        var cursor = now
        // One entry just past each upcoming fire, so the widget rolls to the
        // following occurrence on its own the moment an alarm goes off.
        for _ in 0..<8 {
            guard let fire = nextAlarm(after: cursor), fire < horizon else { break }
            cursor = fire.addingTimeInterval(2)
            result.append(PushupEntry(date: cursor, nextAlarm: nextAlarm(after: cursor),
                                      streak: streak, total: total, language: language))
        }
        // …and one just past midnight so the day labels roll over.
        if let midnight = Calendar.current.nextDate(after: now,
                                                    matching: DateComponents(hour: 0, minute: 0),
                                                    matchingPolicy: .nextTime),
           midnight < horizon {
            let at = midnight.addingTimeInterval(2)
            result.append(PushupEntry(date: at, nextAlarm: nextAlarm(after: at),
                                      streak: streak, total: total, language: language))
        }
        return result.sorted { $0.date < $1.date }
    }
}

// MARK: - Views

struct PushupWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    var entry: PushupEntry

    private func WL(_ key: String) -> String { PushupWidget_WL(key, entry.language) }

    /// One formatter per (locale, template): formatters are expensive and a
    /// render calls these a handful of times.
    private static var formatters: [String: DateFormatter] = [:]
    private func formatter(_ template: String) -> DateFormatter {
        let key = entry.locale.identifier + "|" + template
        if let f = Self.formatters[key] { return f }
        let f = DateFormatter()
        f.locale = entry.locale
        f.setLocalizedDateFormatFromTemplate(template)
        Self.formatters[key] = f
        return f
    }

    /// Compact day label for the next alarm: "Today", "Tmrw", a weekday
    /// abbreviation within the week ("Sat"), or "Aug 30" beyond that.
    private func shortDay(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) { return WL("Today") }
        if cal.isDateInTomorrow(date) { return WL("Tmrw") }
        let days = cal.dateComponents([.day],
                                      from: cal.startOfDay(for: entry.date),
                                      to: cal.startOfDay(for: date)).day ?? 7
        return formatter(days < 7 ? "EEE" : "MMMd").string(from: date)
    }

    /// Full day label for roomier slots: "Today", "Tomorrow", "Saturday,
    /// Aug 29", or "Monday, Sep 7".
    private func longDay(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) { return WL("Today") }
        if cal.isDateInTomorrow(date) { return WL("Tomorrow") }
        return formatter("EEEEMMMd").string(from: date)
    }

    var body: some View {
        switch family {
        case .accessoryInline:      inline
        case .accessoryCircular:    circular
        case .accessoryRectangular: rectangular
        case .systemMedium:         medium
        default:                    home
        }
    }

    /// Localized, grouped number ("1,250" / "1.250" / "1 250").
    private func number(_ value: Int) -> String {
        value.formatted(.number.locale(entry.locale))
    }

    // One line on the lock screen — reads like Clock's own alarm text.
    private var inline: some View {
        Group {
            if let next = entry.nextAlarm {
                Label {
                    Text("\(WL("Pushups")) \(shortDay(next)) \(next, format: .dateTime.hour().minute().locale(entry.locale))")
                } icon: {
                    Image(systemName: "alarm.fill")
                }
            } else {
                Label(WL("No pushup alarm"), systemImage: "alarm")
            }
        }
        .containerBackground(for: .widget) { Color.clear }
    }

    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 0) {
                Image(systemName: "figure.strengthtraining.traditional")
                    .font(.system(size: 13, weight: .bold))
                if let next = entry.nextAlarm {
                    Text(next, format: .dateTime.hour().minute().locale(entry.locale))
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .minimumScaleFactor(0.6)
                    Text(shortDay(next))
                        .font(.system(size: 9, weight: .medium, design: .rounded))
                        .minimumScaleFactor(0.6)
                        .opacity(0.8)
                } else {
                    Text("—").font(.system(size: 12, weight: .semibold))
                }
            }
        }
        .containerBackground(for: .widget) { Color.clear }
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(WL("Pushups"), systemImage: "alarm.fill")
                .font(.caption2.weight(.semibold))
                .widgetAccentable()
            if let next = entry.nextAlarm {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(next, format: .dateTime.hour().minute().locale(entry.locale))
                        .font(.system(size: 24, weight: .heavy, design: .rounded))
                        .minimumScaleFactor(0.7)
                    Text(shortDay(next))
                        .font(.caption.weight(.semibold))
                        .opacity(0.8)
                        .minimumScaleFactor(0.7)
                }
                .lineLimit(1)
                Text(statsLine)
                    .font(.caption2)
                    .minimumScaleFactor(0.7)
                    .lineLimit(1)
            } else {
                Text(WL("No alarm set"))
                    .font(.headline)
                Text(statsLine)
                    .font(.caption2)
                    .minimumScaleFactor(0.7)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .containerBackground(for: .widget) { Color.clear }
    }

    /// "🔥 5d · 1,250 total" — compact stats for the rectangular slot. The
    /// day suffix and number grouping follow the app language.
    private var statsLine: String {
        var parts: [String] = []
        if entry.streak > 0 { parts.append("🔥 \(entry.streak)\(WL("d"))") }
        parts.append("\(number(entry.total)) \(WL("total"))")
        return parts.joined(separator: " · ")
    }

    /// Medium home-screen widget: the small layout's streak/total on the
    /// left, the next alarm large on the right — instead of the small
    /// layout stretched across twice the width.
    private var medium: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "flame.fill")
                    Text("\(entry.streak) \(WL("day streak"))")
                        .font(.headline.weight(.semibold))
                        .minimumScaleFactor(0.7)
                }
                Text("\(number(entry.total)) \(WL("pushups all-time"))")
                    .font(.subheadline)
                    .opacity(0.85)
                    .minimumScaleFactor(0.7)
                Spacer()
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .trailing, spacing: 2) {
                if let next = entry.nextAlarm {
                    Text(WL("Next alarm"))
                        .font(.caption2)
                        .opacity(0.8)
                    Text(next, format: .dateTime.hour().minute().locale(entry.locale))
                        .font(.system(size: 34, weight: .heavy, design: .rounded))
                        .minimumScaleFactor(0.6)
                    Text(longDay(next))
                        .font(.caption.weight(.semibold))
                        .opacity(0.9)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                } else {
                    Text(WL("No alarm set"))
                        .font(.headline)
                }
                Spacer()
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .containerBackground(for: .widget) {
            LinearGradient(colors: [Color(red: 0.46, green: 0.43, blue: 0.94),
                                    Color(red: 0.65, green: 0.50, blue: 0.97)],
                           startPoint: .top, endPoint: .bottom)
        }
    }

    // Home-screen widget (small).
    private var home: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "flame.fill")
                Text("\(entry.streak) \(WL("day streak"))")
                    .font(.caption.weight(.semibold))
                    .minimumScaleFactor(0.7)
            }
            .foregroundStyle(.white)

            Text("\(number(entry.total)) \(WL("pushups all-time"))")
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.85))
                .minimumScaleFactor(0.7)

            Spacer()

            if let next = entry.nextAlarm {
                Text(WL("Next alarm"))
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.8))
                Text(next, format: .dateTime.hour().minute().locale(entry.locale))
                    .font(.system(size: 30, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                    .minimumScaleFactor(0.6)
                Text(longDay(next))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.9))
                    .minimumScaleFactor(0.7)
                    .lineLimit(1)
            } else {
                Text(WL("No alarm set"))
                    .font(.headline)
                    .foregroundStyle(.white)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .containerBackground(for: .widget) {
            LinearGradient(colors: [Color(red: 0.46, green: 0.43, blue: 0.94),
                                    Color(red: 0.65, green: 0.50, blue: 0.97)],
                           startPoint: .top, endPoint: .bottom)
        }
    }
}

// MARK: - Widget

@main
struct PushupWidget: Widget {
    let kind = "PushupWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: Provider()) { entry in
            PushupWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("Wakeout")
        .description(PushupWidget_WL("Your next alarm and current streak.",
                                     widgetLanguage(UserDefaults(suiteName: appGroup))))
        .supportedFamilies([
            .accessoryInline, .accessoryCircular, .accessoryRectangular,
            .systemSmall, .systemMedium,
        ])
    }
}

#Preview(as: .accessoryRectangular) {
    PushupWidget()
} timeline: {
    PushupEntry(date: .now, nextAlarm: Date().addingTimeInterval(3600), streak: 5, total: 1250)
    PushupEntry(date: .now, nextAlarm: nil, streak: 0, total: 0)
}
