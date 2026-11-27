import Foundation

/// A shelf in the sound library. Year-round shelves are always shown; the
/// seasonal ones only appear in their season (see `Season.soundCategories`).
enum SoundCategory: String, CaseIterable, Identifiable {
    // Always visible, in picker order.
    case current, trending, herVoice, hisVoice, `default`, loud, classic, nature, cheerful, calm, motivation, fun, religious
    // Seasonal shelves.
    case christmas, newYear, halloween, lunarNewYear, valentines, easter, spring, summer, autumn, winter
    // Imported from Files.
    case myOwn

    var id: String { rawValue }

    static let yearRound: [SoundCategory] = [
        .current, .trending, .herVoice, .hisVoice, .default, .loud, .classic, .nature, .cheerful, .calm, .motivation, .fun, .religious,
    ]

    /// The shelves on display for a season: Currently using, Trending, the
    /// season's own shelves, then the rest, with My own last.
    static func visible(for season: Season) -> [SoundCategory] {
        visible(holidays: season.soundCategories)
    }

    /// The same, for an explicit set of holiday shelves. The pickers pass
    /// `Season.holidayShelves()`: the sounds on offer rotate with the
    /// calendar whatever look is pinned in Settings.
    static func visible(holidays: [SoundCategory]) -> [SoundCategory] {
        [.current, .trending] + holidays
            + yearRound.filter { $0 != .current && $0 != .trending } + [.myOwn]
    }

    var emoji: String {
        switch self {
        case .current:      return "🎧"
        case .trending:     return "💖"
        case .herVoice:     return "💁‍♀️"
        case .hisVoice:     return "🙋‍♂️"
        case .default:      return "🔔"
        case .loud:         return "📢"
        case .classic:      return "⏰"
        case .nature:       return "🌿"
        case .cheerful:     return "🌈"
        case .calm:         return "🫧"
        case .motivation:   return "🔥"
        case .fun:          return "🤪"
        case .religious:    return "🙏"
        case .christmas:    return "🎄"
        case .newYear:      return "🎆"
        case .halloween:    return "🎃"
        case .lunarNewYear: return "🧧"
        case .valentines:   return "💝"
        case .easter:       return "🐣"
        case .spring:       return "🌸"
        case .summer:       return "🌞"
        case .autumn:       return "🍂"
        case .winter:       return "❄️"
        case .myOwn:        return "📁"
        }
    }

    var title: String {
        switch self {
        case .current:      return L("Currently using")
        case .trending:     return L("Trending")
        case .herVoice:     return L("Her voice")
        case .hisVoice:     return L("His voice")
        case .default:      return L("Default")
        case .loud:         return L("Loud")
        case .classic:      return L("Classic")
        case .nature:       return L("Nature")
        case .cheerful:     return L("Cheerful")
        case .calm:         return L("Calm")
        case .motivation:   return L("Motivation")
        case .fun:          return L("Memes & Fun")
        case .religious:    return L("Religious")
        case .christmas:    return L("Christmas")
        case .newYear:      return L("New Year")
        case .halloween:    return L("Halloween")
        case .lunarNewYear: return L("Lunar New Year")
        case .valentines:   return L("Valentine's")
        case .easter:       return L("Easter")
        case .spring:       return L("Spring")
        case .summer:       return L("Summer")
        case .autumn:       return L("Autumn")
        case .winter:       return L("Winter")
        case .myOwn:        return L("My own")
        }
    }

    /// A one-liner under the shelf title.
    var blurb: String {
        switch self {
        case .herVoice:   return L("She talks you out of bed. On loop.")
        case .hisVoice:   return L("He talks you out of bed. On loop.")
        case .loud:       return L("Absolutely diabolical. You WILL get up.")
        case .calm:       return L("Easy does it.")
        case .fun:        return L("For people who wake up laughing.")
        case .myOwn:      return L("Import any song or sound from Files.")
        case .trending:   return L("What everyone's waking up to this week.")
        default:          return ""
        }
    }
}

/// One ringtone in the library.
///
/// `id` is the stable value stored on an `Alarm` (`alarm.sound`); `fileName`
/// is the bundle resource (or, for imports, a file in the custom sounds
/// folder — see `isCustom`). Bundled files are short loops; the player
/// repeats them until the challenge is done.
struct AlarmSound: Identifiable, Hashable {
    let id: String
    /// The English name (bundled sounds) or the file's name (imports).
    let name: String
    let fileName: String
    var category: SoundCategory = .default
    /// Calm tones reserved for the bedtime alarm — never offered in the
    /// wake-up picker, never Pro-gated.
    var bedtimeOnly = false

    /// The name to show, in the app's language. An imported song keeps the
    /// name its file has.
    var displayName: String { isCustom ? name : L(name) }

    /// Imported sounds live under `custom:` ids and in Application Support.
    var isCustom: Bool { id.hasPrefix(Self.customPrefix) }
    static let customPrefix = "custom:"

    // MARK: - The catalogue

    static let all: [AlarmSound] = bundled

    /// What the wake-up alarm's sound picker offers (bundled + imported).
    static var pickable: [AlarmSound] { (bundled + custom).filter { !$0.bedtimeOnly } }

    static let `default` = bundled[0]
    /// The bedtime alarm's tone.
    static let bedtime = bundled.first { $0.id == "dusk" }!

    /// Sounds on a shelf. `current` and `trending` are computed shelves.
    static func sounds(in category: SoundCategory, season: Season, selectedID: String) -> [AlarmSound] {
        switch category {
        case .current:
            return [resolve(selectedID)]
        case .trending:
            return trendingIDs(for: season).compactMap { id in pickable.first { $0.id == id } }
        case .myOwn:
            return custom
        default:
            return pickable.filter { $0.category == category }
        }
    }

    /// The Trending shelf: the season's headliners, then evergreen favourites.
    static func trendingIDs(for season: Season) -> [String] {
        let seasonal: [String]
        switch season {
        case .classic:      seasonal = []
        case .christmas:    seasonal = ["jingle_bells", "deck_the_halls", "sleigh_ride_bells", "we_wish_you"]
        case .newYear:      seasonal = ["auld_lang_syne", "countdown_fireworks", "champagne_pop"]
        case .halloween:    seasonal = ["mountain_king", "funeral_march", "witch_cackle", "haunted_music_box"]
        case .lunarNewYear: seasonal = ["gong_firecrackers", "jasmine_flower", "lion_dance"]
        case .valentines:   seasonal = ["greensleeves", "love_bells", "heartbeat"]
        case .easter:       seasonal = ["bunny_hop", "easter_bells", "spring_birds"]
        case .winter:       seasonal = ["snowfall_chimes", "cozy_fireplace"]
        case .spring:       seasonal = ["spring_birds", "garden_morning"]
        case .summer:       seasonal = ["beach_waves", "ice_cream_truck", "surf_guitar"]
        case .autumn:       seasonal = ["falling_leaves", "school_bell", "harvest_drums"]
        }
        return seasonal + ["ring_a_ling", "rooster_riot", "sunny_side_up", "air_raid_siren", "drumline", "cat_concert", "birds_at_dawn"]
    }

    // MARK: - Resolution

    /// Resolve a stored sound identifier to a sound. Falls back to Classic, and
    /// also accepts legacy display-name values (e.g. "Default", "Radar") that
    /// older alarms may have saved before the library existed.
    static func resolve(_ stored: String?) -> AlarmSound {
        guard let stored else { return .default }
        if stored.hasPrefix(customPrefix) {
            if let c = custom.first(where: { $0.id == stored }) { return c }
            return .default
        }
        if let byID = bundled.first(where: { $0.id == stored }) { return byID }
        if let byName = bundled.first(where: { $0.name.caseInsensitiveCompare(stored) == .orderedSame }) { return byName }
        return .default
    }

    /// The bundled file for AlarmKit's lock-screen alert (`.named`), which
    /// only accepts mp3/caf from the bundle. Every library sound ships as
    /// an IMA4 .caf, so it's the same file; imports have no bundled copy
    /// (nil → the system alarm sound on the lock screen, the real file
    /// everywhere else).
    var alarmKitSoundName: String? { isCustom ? nil : fileName }

    /// Where this sound's audio lives: the bundle, or the custom folder.
    var url: URL? {
        if isCustom { return Self.customDirectory.appendingPathComponent(fileName) }
        let name = (fileName as NSString).deletingPathExtension
        let ext = (fileName as NSString).pathExtension
        return Bundle.main.url(forResource: name, withExtension: ext.isEmpty ? nil : ext)
    }

    // MARK: - Imported sounds ("My own")

    static var customDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("CustomSounds", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Everything the user has imported, newest first. Every file in the
    /// folder is listed whatever its extension: the importer only lets in
    /// files it has proven playable (see `SoundImporter`), and a list that
    /// filtered by extension used to hide — and so un-set — a perfectly
    /// good `.m4r` or `.flac`.
    static var custom: [AlarmSound] {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: customDirectory,
                                                      includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
                                                      options: [.skipsHiddenFiles]) else { return [] }
        return items
            .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) ?? false }
            .sorted { a, b in
                let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return da > db
            }
            .map(customSound(at:))
    }

    private static func customSound(at url: URL) -> AlarmSound {
        AlarmSound(id: customPrefix + url.lastPathComponent,
                   name: url.deletingPathExtension().lastPathComponent,
                   fileName: url.lastPathComponent,
                   category: .myOwn)
    }

    /// Bring a picked file into the custom folder: decoded, checked,
    /// loudness-normalised and proven playable — or refused with a
    /// `SoundImportError` that says why. Blocking; call off the main thread.
    @discardableResult
    static func importCustom(from source: URL) throws -> AlarmSound {
        customSound(at: try SoundImporter.importAudio(from: source, into: customDirectory))
    }

    static func deleteCustom(_ sound: AlarmSound) {
        guard sound.isCustom, let url = sound.url else { return }
        try? FileManager.default.removeItem(at: url)
    }

    // MARK: - Bundled catalogue

    private static func s(_ id: String, _ name: String, _ cat: SoundCategory, ext: String = "caf") -> AlarmSound {
        AlarmSound(id: id, name: name, fileName: "\(id).\(ext)", category: cat)
    }

    /// The full bundled library. The first entry is the free-tier default.
    static let bundled: [AlarmSound] = [
        // Default — the original six.
        AlarmSound(id: "default", name: "Classic", fileName: "alarm_loop.caf", category: .default),
        AlarmSound(id: "radar",   name: "Radar",   fileName: "radar.caf",  category: .default),
        AlarmSound(id: "chimes",  name: "Chimes",  fileName: "chimes.caf", category: .default),
        AlarmSound(id: "beacon",  name: "Beacon",  fileName: "beacon.caf", category: .default),
        AlarmSound(id: "pulse",   name: "Pulse",   fileName: "pulse.caf",  category: .default),
        AlarmSound(id: "sonar",   name: "Sonar",   fileName: "sonar.caf",  category: .default),
        AlarmSound(id: "dusk",    name: "Dusk",    fileName: "dusk.caf",   category: .calm, bedtimeOnly: true),

        // Her voice / His voice — spoken wake-up calls, a run of lines on
        // loop (English). Rendered by Scripts/make_voice_sounds.py; the
        // lines themselves live there.
        s("her_sleepyhead",     "Sleepyhead",               .herVoice),
        s("her_lazy_head",      "Lazy Head",                .herVoice),
        s("her_final_warning",  "Final Warning",            .herVoice),
        s("his_rise_and_shine", "Rise and Shine",           .hisVoice),
        s("his_drill_coach",    "Drill Coach",              .hisVoice),
        s("his_butler",         "The Butler",               .hisVoice),

        // Loud — diabolical.
        s("air_raid_siren",   "Air Raid Siren",        .loud),
        s("nuclear_meltdown", "Nuclear Meltdown",      .loud),
        s("submarine_dive",   "Submarine Dive",        .loud),
        s("fire_alarm",       "Fire Alarm",            .loud),
        s("car_alarm_chaos",  "Car Alarm Chaos",       .loud),
        s("screaming_kettle", "Screaming Kettle",      .loud),
        s("foghorn",          "Foghorn of Doom",       .loud),
        s("dialup_nightmare", "Dial-Up Nightmare",     .loud),
        s("smoke_detector",   "Smoke Detector",        .loud),
        s("drill_sergeant",   "Drill Sergeant Horn",   .loud),

        // Classic.
        s("old_school_bell",  "Old School Bell",       .classic),
        s("digital_beep",     "Digital Beep",          .classic),
        s("twin_bell",        "Twin Bell",             .classic),
        s("cuckoo_clock",     "Cuckoo Clock",          .classic),
        s("grandfather_clock","Grandfather Clock",     .classic),
        s("rotary_phone",     "Rotary Phone",          .classic),
        s("pager",            "Pager",                 .classic),

        // Nature.
        s("birds_at_dawn",    "Birds at Dawn",         .nature),
        s("rooster_riot",     "Rooster Riot",          .nature),
        s("ocean_waves",      "Ocean Waves",           .nature),
        s("rainfall",         "Rainfall",              .nature),
        s("forest_stream",    "Forest Stream",         .nature),
        s("thunderstorm",     "Thunderstorm",          .nature),
        s("crickets",         "Crickets",              .nature),
        s("wind_chimes",      "Wind Chimes",           .nature),

        // Cheerful.
        s("sunny_side_up",    "Sunny Side Up",         .cheerful),
        s("ukulele_morning",  "Ukulele Morning",       .cheerful),
        s("pop_bounce",       "Pop Bounce",            .cheerful),
        s("carnival",         "Carnival",              .cheerful),
        s("happy_whistle",    "Happy Whistle",         .cheerful),
        s("xylophone_hop",    "Xylophone Hop",         .cheerful),
        s("bubble_pop",       "Bubble Pop",            .cheerful),

        // Calm.
        s("soft_piano",       "Soft Piano",            .calm),
        s("singing_bowl",     "Singing Bowl",          .calm),
        s("harp_rise",        "Harp Rise",             .calm),
        s("gentle_bells",     "Gentle Bells",          .calm),
        s("ambient_glow",     "Ambient Glow",          .calm),
        s("music_box",        "Music Box",             .calm),

        // Motivation.
        s("drumline",         "Drumline",              .motivation),
        s("champion_fanfare", "Champion Fanfare",      .motivation),
        s("stadium_chant",    "Stadium Chant",         .motivation),
        s("epic_rise",        "Epic Rise",             .motivation),
        s("boss_fight",       "Boss Fight",            .motivation),
        s("victory_lap",      "Victory Lap",           .motivation),

        // Memes & Fun.
        s("cat_concert",      "Cat Concert",           .fun),
        s("dog_chorus",       "Dog Chorus",            .fun),
        s("8bit_boss",        "8-Bit Boss",            .fun),
        s("sad_trombone",     "Sad Trombone",          .fun),
        s("airhorn_party",    "Airhorn Party",         .fun),
        s("scream_alarm",     "Wake Up Scream",        .fun),
        s("wrong_answer",     "Wrong Answer Buzzer",   .fun),
        s("dial_tone_disco",  "Dial Tone Disco",       .fun),
        s("ring_a_ling",      "Ring-a-Ling",           .fun),

        // Religious.
        s("church_bells",     "Church Bells",          .religious),
        s("amazing_grace",    "Amazing Grace",         .religious),
        s("ode_to_joy",       "Ode to Joy",            .religious),
        s("temple_bell",      "Temple Bell",           .religious),
        s("morning_chant",    "Morning Chant",         .religious),
        s("joy_to_the_world", "Joy to the World",      .religious),

        // Christmas.
        s("jingle_bells",     "Jingle Bells",          .christmas),
        s("we_wish_you",      "We Wish You a Merry Christmas", .christmas),
        s("deck_the_halls",   "Deck the Halls",        .christmas),
        s("silent_night",     "Silent Night",          .christmas),
        s("o_christmas_tree", "O Christmas Tree",      .christmas),
        s("sleigh_ride_bells","Sleigh Ride Bells",     .christmas),
        s("santas_workshop",  "Santa's Workshop",      .christmas),
        s("snowfall_chimes",  "Snowfall Chimes",       .christmas),

        // New Year.
        s("auld_lang_syne",   "Auld Lang Syne",        .newYear),
        s("countdown_fireworks", "Countdown Fireworks", .newYear),
        s("champagne_pop",    "Champagne Pop",         .newYear),

        // Halloween.
        s("mountain_king",    "Hall of the Mountain King", .halloween),
        s("funeral_march",    "Funeral March",         .halloween),
        s("spooky_organ",     "Spooky Organ",          .halloween),
        s("witch_cackle",     "Witch Cackle",          .halloween),
        s("haunted_music_box","Haunted Music Box",     .halloween),
        s("werewolf_howl",    "Werewolf Howl",         .halloween),
        s("zombie_groans",    "Zombie Groans",         .halloween),

        // Lunar New Year.
        s("gong_firecrackers","Gong & Firecrackers",   .lunarNewYear),
        s("jasmine_flower",   "Jasmine Flower",        .lunarNewYear),
        s("lion_dance",       "Lion Dance Drums",      .lunarNewYear),
        s("lucky_chimes",     "Lucky Chimes",          .lunarNewYear),

        // Valentine's.
        s("greensleeves",     "Greensleeves",          .valentines),
        s("love_bells",       "Love Bells",            .valentines),
        s("heartbeat",        "Heartbeat",             .valentines),

        // Easter.
        s("easter_bells",     "Easter Bells",          .easter),
        s("bunny_hop",        "Bunny Hop",             .easter),

        // Spring.
        s("spring_birds",     "Spring Birds",          .spring),
        s("garden_morning",   "Garden Morning",        .spring),

        // Summer.
        s("beach_waves",      "Beach Waves",           .summer),
        s("ice_cream_truck",  "Ice Cream Truck",       .summer),
        s("surf_guitar",      "Surf Guitar",           .summer),

        // Autumn.
        s("falling_leaves",   "Falling Leaves",        .autumn),
        s("school_bell",      "School Bell",           .autumn),
        s("harvest_drums",    "Harvest Drums",         .autumn),

        // Winter.
        s("cozy_fireplace",   "Cozy Fireplace",        .winter),
        s("ice_crystals",     "Ice Crystals",          .winter),
    ]
}
