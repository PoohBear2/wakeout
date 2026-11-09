import Foundation
import CryptoKit

/// Remote config + A/B experiments without an SDK (Milestone 14).
///
/// Every conversion knob — what Basic includes, where the onboarding
/// paywall sits, which paywall blocks show, social proof copy — reads from
/// here instead of being hardcoded, so it can be changed by editing ONE
/// static JSON file (`site/config.json`, served by GitHub Pages) without an
/// app update. Values ship with safe defaults, the last fetched copy is
/// cached in `UserDefaults`, and a fresh copy is fetched on every launch.
///
/// ## Experiments
/// `config.json` may carry an `experiments` map. Each experiment lists
/// variants, each variant a set of overrides. The install is assigned to a
/// variant with a stable hash (install id + experiment name), so a user
/// stays in their bucket for the experiment's lifetime and the split is
/// even. The assignment is logged to analytics as a user property
/// (`exp_<name>`) so every funnel event can be sliced by variant.
///
/// ```json
/// {
///   "freeExercises": ["pushup", "squat"],
///   "freeCoachReports": 2,
///   "experiments": {
///     "free_exercises": {
///       "variants": { "two": { "freeExercises": ["pushup", "squat"] },
///                     "one": { "freeExercises": ["pushup"] } }
///     }
///   }
/// }
/// ```
@MainActor
final class RemoteConfig: ObservableObject {
    static let shared = RemoteConfig()

    /// Where the JSON lives. Same GitHub Pages site as the privacy policy.
    static let url = URL(string: "https://poohbear2.github.io/pushup-alarm/config.json")!

    // MARK: - Knobs (defaults = what ships if the fetch never succeeds)

    /// LEGACY model switch. false (default) = freemium: the free alarm
    /// always rings and Pro unlocks the extras. true = the older hard lock:
    /// `freeAlarmLimit` alarms ring with everything unlocked, then no alarm
    /// rings until the user subscribes.
    @Published private(set) var hardLockAfterFreeAlarms = false
    /// Legacy hard-lock model only: alarms that ring before the lock.
    @Published private(set) var freeAlarmLimit = 2
    /// Free "try it" practice sessions of Pro exercises.
    @Published private(set) var freeWorkoutLimit = 2
    /// The exercises Basic includes (raw `Exercise` names in the JSON).
    @Published private(set) var freeExercises: Set<Exercise> = [.pushup, .squat]
    /// Sessions that get the coach's full review for free.
    @Published private(set) var freeCoachReports = 2
    /// The first post-alarm offer follows this many beaten alarms.
    @Published private(set) var proactiveOfferAfterAlarms = 3
    /// Lifetime cap on offers the user didn't ask for (after onboarding).
    @Published private(set) var proactiveOfferMax = 2
    /// Minimum days between two such offers.
    @Published private(set) var proactiveOfferMinDays = 5
    /// Show the 3-question quiz + "building your plan" step in onboarding.
    @Published private(set) var onboardingQuizEnabled = true
    /// Present the onboarding paywall inside onboarding as its closing
    /// screen, right after the permission prompts (true), or as a sheet
    /// over the alarm list once onboarding has closed (false, the old
    /// placement).
    @Published private(set) var onboardingPaywallBeforePermissions = true
    /// Paywall blocks.
    @Published private(set) var paywallOutcomeFeatures = true
    /// A "Leave without the launch price?" confirmation when the X is tapped on a
    /// high-intent paywall (onboarding / post-alarm / locked).
    @Published private(set) var exitIntentEnabled = true
    /// After this many paywall dismissals the monthly plan is pre-selected
    /// (lower commitment for someone who has said no to yearly twice).
    @Published private(set) var dismissalsBeforeMonthlyDefault = 2
    /// The launch-price deadline. While this date is in the future the
    /// paywall says "Launch price — goes up to <launchPriceNext> on <date>"
    /// and the exit-intent asks "Leave without the launch price?". It MUST
    /// match a price increase actually scheduled in App Store Connect
    /// (Subscriptions ▸ Pro Yearly ▸ Subscription Prices ▸ Plan a Price
    /// Change, with "preserve current price for existing subscribers") —
    /// a deadline that nothing happens after is a 3.1.1 / FTC problem.
    /// Nil = no urgency line at all. ISO date, "2026-12-01", read as end
    /// of that day in the user's time zone. The built-in default matches
    /// `site/config.json` so the first launch shows it even offline; set
    /// the key to "" in config.json to switch it off everywhere.
    @Published private(set) var launchPriceEndsAt: Date? = RemoteConfig.endOfDay("2026-12-01")
    /// The price after the deadline, as display text ("$29.99"). Shown
    /// only when non-empty; storefront-specific amounts belong in
    /// App Store Connect, this is just the headline figure.
    @Published private(set) var launchPriceNext = "$29.99"
    /// The launch discount as a whole percent (17.99 vs 29.99 = 40). A
    /// config value rather than a computation so it's right in every
    /// storefront's currency. 0 hides the "n% OFF" badge.
    @Published private(set) var launchPriceOffPercent = 40
    /// Optional one-liner under the plan cards.
    /// Keep it true; a fake countdown is worse than none.
    @Published private(set) var urgencyLine = ""

    /// True while the launch price is still on.
    var launchPriceActive: Bool {
        guard let ends = launchPriceEndsAt else { return false }
        return Date() < ends
    }

    /// Which variant this install is in, per experiment. Empty = none.
    @Published private(set) var assignments: [String: String] = [:]

    // MARK: - Lifecycle

    private static let cacheKey = "remoteConfig.cache.v1"
    private static let installIDKey = "remoteConfig.installID"

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.cacheKey) {
            apply(data)
        }
    }

    /// Fetch the live JSON (short timeout — never holds up launch), cache it,
    /// apply it. Call once at launch, fire-and-forget.
    func refresh() async {
        var request = URLRequest(url: Self.url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 6
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse).map({ 200..<300 ~= $0.statusCode }) ?? true,
              apply(data) else { return }
        UserDefaults.standard.set(data, forKey: Self.cacheKey)
    }

    /// Parse + apply. Returns false (and changes nothing) on malformed JSON.
    @discardableResult
    private func apply(_ data: Data) -> Bool {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return false
        }
        // Base values, then each experiment's assigned variant on top.
        var merged = root
        var assigned: [String: String] = [:]
        if let experiments = root["experiments"] as? [String: Any] {
            for (name, raw) in experiments {
                guard let exp = raw as? [String: Any],
                      let variants = exp["variants"] as? [String: [String: Any]],
                      !variants.isEmpty else { continue }
                let names = variants.keys.sorted()
                let pick = names[Int(Self.bucket(name) % UInt64(names.count))]
                assigned[name] = pick
                for (k, v) in variants[pick] ?? [:] { merged[k] = v }
            }
        }
        assignments = assigned
        for (name, variant) in assigned {
            Analytics.setExperiment(name, variant: variant)
        }

        func int(_ k: String, _ cur: Int) -> Int { (merged[k] as? NSNumber)?.intValue ?? cur }
        func bool(_ k: String, _ cur: Bool) -> Bool { (merged[k] as? NSNumber)?.boolValue ?? cur }
        func str(_ k: String, _ cur: String) -> String { merged[k] as? String ?? cur }

        hardLockAfterFreeAlarms = bool("hardLockAfterFreeAlarms", hardLockAfterFreeAlarms)
        if let names = merged["freeExercises"] as? [String] {
            let parsed = Set(names.compactMap { Exercise(rawValue: $0) })
            if !parsed.isEmpty { freeExercises = parsed }
        }
        freeCoachReports = max(0, int("freeCoachReports", freeCoachReports))
        proactiveOfferAfterAlarms = max(1, int("proactiveOfferAfterAlarms", proactiveOfferAfterAlarms))
        proactiveOfferMax = max(0, int("proactiveOfferMax", proactiveOfferMax))
        proactiveOfferMinDays = max(0, int("proactiveOfferMinDays", proactiveOfferMinDays))
        freeAlarmLimit = max(1, int("freeAlarmLimit", freeAlarmLimit))
        freeWorkoutLimit = max(0, int("freeWorkoutLimit", freeWorkoutLimit))
        onboardingQuizEnabled = bool("onboardingQuizEnabled", onboardingQuizEnabled)
        onboardingPaywallBeforePermissions = bool("onboardingPaywallBeforePermissions", onboardingPaywallBeforePermissions)
        paywallOutcomeFeatures = bool("paywallOutcomeFeatures", paywallOutcomeFeatures)
        exitIntentEnabled = bool("exitIntentEnabled", exitIntentEnabled)
        dismissalsBeforeMonthlyDefault = max(0, int("dismissalsBeforeMonthlyDefault", dismissalsBeforeMonthlyDefault))
        urgencyLine = str("urgencyLine", urgencyLine)
        launchPriceNext = str("launchPriceNext", launchPriceNext)
        launchPriceOffPercent = max(0, min(99, int("launchPriceOffPercent", launchPriceOffPercent)))
        if let iso = merged["launchPriceEndsAt"] as? String { launchPriceEndsAt = Self.endOfDay(iso) }
        return true
    }

    /// "2026-12-01" → 23:59:59 on that day, local time. Nil for anything else.
    private static func endOfDay(_ iso: String) -> Date? {
        let parts = iso.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var c = DateComponents(year: parts[0], month: parts[1], day: parts[2],
                               hour: 23, minute: 59, second: 59)
        c.calendar = Calendar.current
        return c.date
    }

    // MARK: - Stable bucketing

    /// A per-install random id, created once. Not tied to the user.
    static var installID: String {
        if let id = UserDefaults.standard.string(forKey: installIDKey) { return id }
        let id = UUID().uuidString
        UserDefaults.standard.set(id, forKey: installIDKey)
        return id
    }

    /// SHA-256 of installID + experiment → first 8 bytes as a number.
    private static func bucket(_ experiment: String) -> UInt64 {
        let digest = SHA256.hash(data: Data((installID + "|" + experiment).utf8))
        return digest.prefix(8).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
    }
}
