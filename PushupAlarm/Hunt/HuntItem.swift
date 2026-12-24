import Foundation

/// The things the slot machine can send you to find.
///
/// Every item is something Apple's built-in image recogniser really knows
/// (its labels are in `labels`), that most homes have, and that is not
/// within arm's reach of a bed — which is why there is no pillow or lamp.
/// `Tests/HuntTests` holds each one against right and wrong photos.
enum HuntItem: String, CaseIterable, Identifiable, Codable {
    case toilet, sink, fridge, microwave, stove
    case desk, chair, clock, laptop, television
    case book, mug, spoon, bottle, plant
    case shoes, backpack

    var id: String { rawValue }

    /// "a toilet" — how it reads in "Find a toilet".
    var name: String {
        switch self {
        case .toilet:     return L("a toilet")
        case .sink:       return L("a sink")
        case .fridge:     return L("a fridge")
        case .microwave:  return L("a microwave")
        case .stove:      return L("a stove")
        case .desk:       return L("a desk")
        case .chair:      return L("a chair")
        case .clock:      return L("a clock")
        case .laptop:     return L("a laptop")
        case .television: return L("a TV")
        case .book:       return L("a book")
        case .mug:        return L("a mug")
        case .spoon:      return L("a spoon")
        case .bottle:     return L("a bottle")
        case .plant:      return L("a house plant")
        case .shoes:      return L("a pair of shoes")
        case .backpack:   return L("a backpack")
        }
    }

    /// The recogniser's names for it, and how sure it has to be of each.
    var labels: [String: Double] {
        switch self {
        case .toilet:     return ["toilet_seat": 0.25]
        case .sink:       return ["kitchen_sink": 0.25, "bathroom_faucet": 0.25, "kitchen_faucet": 0.25, "washbasin": 0.30]
        case .fridge:     return ["refrigerator": 0.25]
        case .microwave:  return ["microwave": 0.25]
        case .stove:      return ["stove": 0.25, "kitchen_oven": 0.45]
        case .desk:       return ["desk": 0.20, "table": 0.60]   // it calls plenty of real desks a table
        case .chair:      return ["chair": 0.30, "chair_other": 0.30, "armchair": 0.30, "folding_chair": 0.30, "swivel_chair": 0.30]
        case .clock:      return ["clock": 0.25]
        case .laptop:     return ["laptop": 0.25]
        case .television: return ["television": 0.25]
        case .book:       return ["book": 0.25]
        case .mug:        return ["mug": 0.25, "cup": 0.45]
        case .spoon:      return ["spoon": 0.25]
        case .bottle:     return ["bottle": 0.25, "wine_bottle": 0.25]
        case .plant:      return ["decorative_plant": 0.30, "plant": 0.70, "bonsai": 0.30, "cactus": 0.30]
        case .shoes:      return ["shoes": 0.30, "sneaker": 0.30, "sandal": 0.40, "moccasin": 0.40, "high_heel": 0.40, "boot": 0.40]
        case .backpack:   return ["backpack": 0.25]
        }
    }
}

/// What the machine may land on, and what it landed on last.
enum HuntStore {
    private static let excludedKey = "hunt.excluded.v1"
    private static let lastKey = "hunt.last.v1"
    private static let currentKey = "hunt.current.v1"
    /// Fewer than this and the machine would keep repeating itself.
    static let fewest = 3
    /// Extra pulls per alarm, for the thing you turn out not to have.
    static let extraSpins = 2

    /// Items the user has said they don't have.
    static func excluded(_ defaults: UserDefaults = .standard) -> Set<HuntItem> {
        Set((defaults.stringArray(forKey: excludedKey) ?? []).compactMap(HuntItem.init(rawValue:)))
    }

    static func setExcluded(_ items: Set<HuntItem>, _ defaults: UserDefaults = .standard) {
        defaults.set(items.map(\.rawValue).sorted(), forKey: excludedKey)
    }

    static func available(_ defaults: UserDefaults = .standard) -> [HuntItem] {
        let gone = excluded(defaults)
        let left = HuntItem.allCases.filter { !gone.contains($0) }
        return left.count >= fewest ? left : HuntItem.allCases
    }

    /// Draw an item: never the last one drawn, today or yesterday.
    static func draw(_ defaults: UserDefaults = .standard) -> HuntItem {
        #if DEBUG
        if let raw = defaults.string(forKey: "debugHuntItem"), let item = HuntItem(rawValue: raw) { return item }
        #endif
        let last = defaults.string(forKey: lastKey)
        let pick = available(defaults).filter { $0.rawValue != last }.randomElement() ?? .clock
        defaults.set(pick.rawValue, forKey: lastKey)
        return pick
    }

    // MARK: The item owed right now

    /// Kept while an alarm is ringing, so that closing the app and coming
    /// back is not a free pull of the lever.
    struct Current: Codable, Equatable {
        var item: HuntItem
        var spinsLeft: Int
        var at: Date
    }

    static func current(now: Date = Date(), _ defaults: UserDefaults = .standard) -> Current? {
        guard let data = defaults.data(forKey: currentKey),
              let current = try? JSONDecoder().decode(Current.self, from: data),
              now.timeIntervalSince(current.at) < 3 * 3600, now >= current.at.addingTimeInterval(-60) else { return nil }
        return current
    }

    static func setCurrent(_ current: Current?, _ defaults: UserDefaults = .standard) {
        if let current, let data = try? JSONEncoder().encode(current) {
            defaults.set(data, forKey: currentKey)
        } else {
            defaults.removeObject(forKey: currentKey)
        }
    }
}
