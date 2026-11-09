import Foundation

/// The home screen's headline: a wish for today. Priority order —
/// a real holiday ("Merry Christmas! 🎄"), then a playful "national day"
/// ("National Boyfriend Day 💙"), then a weekend / Friday / Monday mood,
/// then plain time of day ("Good morning!").
enum Greeting {
    static func text(for date: Date = Date(), calendar: Calendar = .current) -> String {
        if let holiday = holiday(on: date, calendar: calendar) { return holiday }
        if let fun = funDay(on: date, calendar: calendar) { return fun }
        let hour = calendar.component(.hour, from: date)
        switch calendar.component(.weekday, from: date) {
        case 6: return L("Happy Friday! 🎉")
        case 7: return L("Happy Saturday! 😎")
        case 1: return L("Happy Sunday! ☕️")
        case 2 where hour < 12: return L("Monday. We got this. 💪")
        default: break
        }
        switch hour {
        case 5..<12:  return L("Good morning!")
        case 12..<17: return L("Good afternoon!")
        case 17..<22: return L("Good evening!")
        default:      return L("Night owl, huh?")
        }
    }

    // MARK: - Holidays

    private static func holiday(on date: Date, calendar: Calendar) -> String? {
        let c = calendar.dateComponents([.year, .month, .day, .weekday], from: date)
        guard let year = c.year, let month = c.month, let day = c.day, let weekday = c.weekday else { return nil }

        // Fixed dates.
        switch (month, day) {
        case (1, 1):   return L("Happy New Year! 🎉")
        case (2, 14):  return L("Happy Valentine's Day! 💘")
        case (3, 17):  return L("Happy St. Patrick's Day! ☘️")
        case (4, 22):  return L("Happy Earth Day! 🌍")
        case (7, 4):   return L("Happy 4th of July! 🎆")
        case (10, 31): return L("Happy Halloween! 🎃")
        case (12, 24): return L("Merry Christmas Eve! 🎄")
        case (12, 25): return L("Merry Christmas! 🎄")
        case (12, 31): return L("Happy New Year's Eve! 🥂")
        default: break
        }

        // Nth weekday of the month (weekday: 1 = Sun … 7 = Sat).
        let nth = (day - 1) / 7 + 1
        if month == 5, weekday == 1, nth == 2 { return L("Happy Mother's Day! 💐") }
        if month == 6, weekday == 1, nth == 3 { return L("Happy Father's Day! 🧢") }
        if month == 11, weekday == 5, nth == 4 { return L("Happy Thanksgiving! 🦃") }

        // Moveable feasts.
        if let easter = Season.easterSunday(year: year, calendar: calendar),
           calendar.isDate(date, inSameDayAs: easter) { return L("Happy Easter! 🐣") }
        if let lny = Season.lunarNewYear(in: year, calendar: calendar),
           calendar.isDate(date, inSameDayAs: lny) { return L("Happy Lunar New Year! 🧧") }
        if inWindow(date, start: hanukkah[year], days: 8, calendar: calendar) { return L("Happy Hanukkah! 🕎") }
        if inWindow(date, start: diwali[year], days: 1, calendar: calendar) { return L("Happy Diwali! 🪔") }
        if inWindow(date, start: eidAlFitr[year], days: 1, calendar: calendar) { return L("Eid Mubarak! 🌙") }
        return nil
    }

    private static func inWindow(_ date: Date, start: (month: Int, day: Int)?, days: Int, calendar: Calendar) -> Bool {
        guard let start,
              let year = calendar.dateComponents([.year], from: date).year,
              let first = calendar.date(from: DateComponents(year: year, month: start.month, day: start.day)),
              let end = calendar.date(byAdding: .day, value: days, to: first) else { return false }
        return date >= calendar.startOfDay(for: first) && date < end
    }

    /// First evening/day of Hanukkah (Gregorian).
    private static let hanukkah: [Int: (month: Int, day: Int)] = [
        2025: (12, 14), 2026: (12, 4), 2027: (12, 24), 2028: (12, 12), 2029: (12, 1), 2030: (12, 20),
        2031: (12, 9), 2032: (11, 27), 2033: (12, 16), 2034: (12, 6), 2035: (12, 25),
    ]
    /// Main day of Diwali (Lakshmi Puja).
    private static let diwali: [Int: (month: Int, day: Int)] = [
        2025: (10, 20), 2026: (11, 8), 2027: (10, 29), 2028: (10, 17), 2029: (11, 5), 2030: (10, 26),
        2031: (11, 14), 2032: (11, 2), 2033: (10, 22), 2034: (11, 10), 2035: (10, 30),
    ]
    /// Eid al-Fitr (expected dates — the real day follows the moon sighting).
    private static let eidAlFitr: [Int: (month: Int, day: Int)] = [
        2025: (3, 30), 2026: (3, 20), 2027: (3, 9), 2028: (2, 26), 2029: (2, 14), 2030: (2, 4),
        2031: (1, 24), 2032: (1, 14), 2033: (1, 2), 2034: (12, 12), 2035: (12, 1),
    ]

    // MARK: - Fun days

    private static func funDay(on date: Date, calendar: Calendar) -> String? {
        let c = calendar.dateComponents([.month, .day], from: date)
        switch (c.month ?? 0, c.day ?? 0) {
        case (1, 24):  return L("National Compliment Day — you look great. 😉")
        case (2, 9):   return L("National Pizza Day! 🍕")
        case (3, 14):  return L("Happy Pi Day! 🥧")
        case (4, 1):   return L("April Fools! (The alarm is real.) 🤡")
        case (6, 21):  return L("Happy first day of summer! 🌞")
        case (7, 17):  return L("World Emoji Day! 😀")
        case (8, 1):   return L("National Girlfriend Day 💕")
        case (8, 8):   return L("International Cat Day! 🐱")
        case (8, 26):  return L("National Dog Day! 🐶")
        case (9, 29):  return L("National Coffee Day! ☕️")
        case (10, 3):  return L("National Boyfriend Day 💙")
        case (10, 4):  return L("National Taco Day! 🌮")
        case (11, 13): return L("World Kindness Day 💛")
        case (12, 4):  return L("National Cookie Day! 🍪")
        default:       return nil
        }
    }
}
