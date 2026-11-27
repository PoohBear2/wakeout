import SwiftUI

/// The app's seasonal "mood" — the wallpaper, accent colours, greeting and
/// which sound shelves are on display all follow the calendar.
///
/// `Season.current` resolves today's date to a season. Overlapping windows
/// are resolved by priority (a Lunar New Year that lands in a Valentine's
/// week wins, Easter wins over plain spring, and so on). The Settings screen
/// can pin a season for previewing (`Season.override`).
enum Season: String, CaseIterable, Identifiable {
    /// The plain look: a calm wash, the brand colours, nothing moving.
    /// Never chosen by the calendar: it is where new installs start (see
    /// `applyFirstLaunchDefault`) and a choice in Settings.
    case classic
    case lunarNewYear, newYear, valentines, easter, halloween, christmas
    case winter, spring, summer, autumn

    var id: String { rawValue }

    // MARK: - Resolution

    /// Persisted look ("" = follow the calendar).
    static let overrideKey = "season.override.v1"

    /// New installs start on the plain Classic look; the seasons are a
    /// choice in Settings → Look. Run once, at launch, before anything reads
    /// `current`. Anyone who already finished onboarding (an install from
    /// before Classic existed) or already picked a look is left alone — their
    /// app keeps following the calendar.
    static let defaultAppliedKey = "season.defaultApplied.v1"

    static func applyFirstLaunchDefault(_ defaults: UserDefaults = .standard) {
        guard !defaults.bool(forKey: defaultAppliedKey) else { return }
        defaults.set(true, forKey: defaultAppliedKey)
        guard !defaults.bool(forKey: AppSettings.onboarded),
              defaults.string(forKey: overrideKey) == nil else { return }
        defaults.set(Season.classic.rawValue, forKey: overrideKey)
    }

    /// The season in effect right now — the override if one is pinned,
    /// otherwise today's.
    static var current: Season {
        if let raw = UserDefaults.standard.string(forKey: overrideKey),
           let pinned = Season(rawValue: raw) {
            return pinned
        }
        return forDate(Date())
    }

    /// Resolve a date to its season.
    static func forDate(_ date: Date, calendar: Calendar = .current) -> Season {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        guard let year = c.year, let month = c.month, let day = c.day else { return .winter }
        let md = month * 100 + day   // e.g. 1225

        // Lunar New Year: a week of run-up, then the 15-day festival.
        for y in [year - 1, year, year + 1] {
            if let lny = lunarNewYear(in: y, calendar: calendar) {
                let start = calendar.date(byAdding: .day, value: -7, to: lny)!
                let end = calendar.date(byAdding: .day, value: 15, to: lny)!
                if date >= start && date < end { return .lunarNewYear }
            }
        }
        if (101...107).contains(md) { return .newYear }
        if (207...214).contains(md) { return .valentines }
        if let easter = easterSunday(year: year, calendar: calendar) {
            let start = calendar.date(byAdding: .day, value: -10, to: easter)!
            let end = calendar.date(byAdding: .day, value: 2, to: easter)!
            if date >= start && date < end { return .easter }
        }
        switch month {
        case 10: return .halloween
        case 11, 12: return .christmas
        case 1, 2: return .winter
        case 3, 4, 5: return .spring
        case 6, 7, 8: return .summer
        default: return .autumn
        }
    }

    /// The holiday and season sound shelves the calendar calls for on a date,
    /// whatever look is pinned (new installs start on Classic, which has
    /// none). Valentine's sounds are offered from the start of February, also
    /// when another festival owns the date.
    static func holidayShelves(on date: Date = Date(), calendar: Calendar = .current) -> [SoundCategory] {
        let today = forDate(date, calendar: calendar)
        var shelves = today.soundCategories
        let c = calendar.dateComponents([.month, .day], from: date)
        if c.month == 2, (c.day ?? 99) <= 14, !shelves.contains(.valentines) {
            shelves.insert(.valentines, at: today == .lunarNewYear ? 1 : 0)
        }
        return shelves
    }

    /// Lunar (Chinese) New Year dates. Table-driven: the astronomical
    /// calculation is overkill for a wallpaper.
    private static let lunarNewYearTable: [Int: (month: Int, day: Int)] = [
        2025: (1, 29), 2026: (2, 17), 2027: (2, 6),  2028: (1, 26), 2029: (2, 13),
        2030: (2, 3),  2031: (1, 23), 2032: (2, 11), 2033: (1, 31), 2034: (2, 19),
        2035: (2, 8),  2036: (1, 28), 2037: (2, 15), 2038: (2, 4),  2039: (1, 24),
        2040: (2, 12),
    ]

    static func lunarNewYear(in year: Int, calendar: Calendar) -> Date? {
        guard let entry = lunarNewYearTable[year] else { return nil }
        return calendar.date(from: DateComponents(year: year, month: entry.month, day: entry.day))
    }

    /// Western Easter (anonymous Gregorian algorithm).
    static func easterSunday(year: Int, calendar: Calendar) -> Date? {
        let a = year % 19
        let b = year / 100, c = year % 100
        let d = b / 4, e = b % 4
        let f = (b + 8) / 25
        let g = (b - f + 1) / 3
        let h = (19 * a + b - d - g + 15) % 30
        let i = c / 4, k = c % 4
        let l = (32 + 2 * e + 2 * i - h - k) % 7
        let m = (a + 11 * h + 22 * l) / 451
        let month = (h + l - 7 * m + 114) / 31
        let day = ((h + l - 7 * m + 114) % 31) + 1
        return calendar.date(from: DateComponents(year: year, month: month, day: day))
    }

    // MARK: - Identity

    var emoji: String {
        switch self {
        case .classic:      return "🤍"
        case .lunarNewYear: return "🧧"
        case .newYear:      return "🎆"
        case .valentines:   return "💝"
        case .easter:       return "🐣"
        case .halloween:    return "🎃"
        case .christmas:    return "🎄"
        case .winter:       return "❄️"
        case .spring:       return "🌸"
        case .summer:       return "🌞"
        case .autumn:       return "🍂"
        }
    }

    /// Localised display name.
    var title: String {
        switch self {
        case .classic:      return L("Classic")
        case .lunarNewYear: return L("Lunar New Year")
        case .newYear:      return L("New Year")
        case .valentines:   return L("Valentine's")
        case .easter:       return L("Easter")
        case .halloween:    return L("Halloween")
        case .christmas:    return L("Christmas")
        case .winter:       return L("Winter")
        case .spring:       return L("Spring")
        case .summer:       return L("Summer")
        case .autumn:       return L("Autumn")
        }
    }

    /// The little line under the greeting on the home screen.
    var tagline: String {
        switch self {
        case .classic:      return L("Your AI exercise alarm")
        case .lunarNewYear: return L("Wake up lucky. 🧧")
        case .newYear:      return L("New year, new mornings.")
        case .valentines:   return L("Love yourself: get up. 💘")
        case .easter:       return L("Hop out of bed!")
        case .halloween:    return L("Something spooky at sunrise…")
        case .christmas:    return L("It's the most wonderful time to wake up.")
        case .winter:       return L("Cozy mornings, strong starts.")
        case .spring:       return L("Fresh air, fresh you.")
        case .summer:       return L("Sun's up. You too.")
        case .autumn:       return L("Crisp mornings ahead.")
        }
    }

    // MARK: - Palette

    /// Two accent colours — the season's gradient (buttons, chips, toggles).
    var accentColors: [Color] {
        switch self {
        case .classic:      return [Color(hex: 0xFF4D8D), Color(hex: 0x8F6BFF)]
        case .lunarNewYear: return [Color(hex: 0xE63946), Color(hex: 0xFFB703)]
        case .newYear:      return [Color(hex: 0xFFD166), Color(hex: 0xEF476F)]
        case .valentines:   return [Color(hex: 0xFF5D8F), Color(hex: 0xFF8FAB)]
        case .easter:       return [Color(hex: 0xA8E6CF), Color(hex: 0xFFB7D5)]
        case .halloween:    return [Color(hex: 0xFF7A1A), Color(hex: 0x8F4BFF)]
        case .christmas:    return [Color(hex: 0xFF4D6D), Color(hex: 0x2EC4B6)]
        case .winter:       return [Color(hex: 0x6FB8FF), Color(hex: 0xB28DFF)]
        case .spring:       return [Color(hex: 0xFF9ECD), Color(hex: 0x8EE4AF)]
        case .summer:       return [Color(hex: 0xFFB703), Color(hex: 0x00B4D8)]
        case .autumn:       return [Color(hex: 0xF4A261), Color(hex: 0xE76F51)]
        }
    }

    var accent: Color { accentColors[0] }

    var gradient: LinearGradient {
        LinearGradient(colors: accentColors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// Soft background wash behind the particles. Two stops, top → bottom.
    func backdropColors(dark: Bool) -> [Color] {
        switch self {
        case .classic:      return dark ? [Color(hex: 0x1A1730), Color(hex: 0x08080F)] : [Color(hex: 0xF6F4FF), Color(hex: 0xFFFFFF)]
        case .lunarNewYear: return dark ? [Color(hex: 0x3A0A12), Color(hex: 0x120508)] : [Color(hex: 0xFFE3E0), Color(hex: 0xFFF6E5)]
        case .newYear:      return dark ? [Color(hex: 0x1A1033), Color(hex: 0x070512)] : [Color(hex: 0xEDE7FF), Color(hex: 0xFFF3D6)]
        case .valentines:   return dark ? [Color(hex: 0x3B0C22), Color(hex: 0x15060E)] : [Color(hex: 0xFFE4EE), Color(hex: 0xFFF5F8)]
        case .easter:       return dark ? [Color(hex: 0x14302A), Color(hex: 0x0A1612)] : [Color(hex: 0xE6FFF3), Color(hex: 0xFFF0F7)]
        case .halloween:    return dark ? [Color(hex: 0x2A0E3F), Color(hex: 0x0B0414)] : [Color(hex: 0xFFE8D1), Color(hex: 0xEFE3FF)]
        case .christmas:    return dark ? [Color(hex: 0x0E2A3E), Color(hex: 0x05101A)] : [Color(hex: 0xE3F4FF), Color(hex: 0xFFF0F2)]
        case .winter:       return dark ? [Color(hex: 0x0F1F3A), Color(hex: 0x060B16)] : [Color(hex: 0xE4F0FF), Color(hex: 0xF4F7FF)]
        case .spring:       return dark ? [Color(hex: 0x1C2E1F), Color(hex: 0x0A120B)] : [Color(hex: 0xFFEAF5), Color(hex: 0xEAFFF0)]
        case .summer:       return dark ? [Color(hex: 0x0B2A3F), Color(hex: 0x05121C)] : [Color(hex: 0xFFF5CC), Color(hex: 0xD9F4FF)]
        case .autumn:       return dark ? [Color(hex: 0x3A1E0E), Color(hex: 0x150A05)] : [Color(hex: 0xFFE9D2), Color(hex: 0xFFF4EA)]
        }
    }

    /// What's falling / floating / glowing on the wallpaper.
    var particles: ParticleStyle {
        switch self {
        case .classic:      return .none
        case .lunarNewYear: return .lanterns
        case .newYear:      return .fireworks
        case .valentines:   return .hearts
        case .easter:       return .eggs
        case .halloween:    return .spooky
        case .christmas:    return .snow
        case .winter:       return .snow
        case .spring:       return .petals
        case .summer:       return .bubbles
        case .autumn:       return .leaves
        }
    }

    /// Sound shelves that are only on display in this season (in addition
    /// to the year-round ones). The first is the headline shelf.
    var soundCategories: [SoundCategory] {
        switch self {
        case .classic:      return []
        case .lunarNewYear: return [.lunarNewYear, .winter]
        case .newYear:      return [.newYear, .christmas, .winter]
        case .valentines:   return [.valentines, .winter]
        case .easter:       return [.easter, .spring]
        case .halloween:    return [.halloween, .autumn]
        case .christmas:    return [.christmas, .newYear, .winter]
        case .winter:       return [.winter]
        case .spring:       return [.spring]
        case .summer:       return [.summer]
        case .autumn:       return [.autumn]
        }
    }
}

/// The kind of thing the wallpaper animates.
enum ParticleStyle {
    case none
    case snow, leaves, spooky, lanterns, hearts, petals, fireworks, bubbles, eggs
}

extension Color {
    /// `Color(hex: 0xFF5D8F)`.
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }
}
