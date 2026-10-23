import Foundation
import CryptoKit

/// Remote config + A/B experiments without an SDK (Milestone 14).
///
/// Every conversion knob — how many alarms are free, where the onboarding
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
///   "freeAlarmLimit": 2,
///   "experiments": {
///     "free_alarms": {
///       "variants": { "two": { "freeAlarmLimit": 2 }, "one": { "freeAlarmLimit": 1 } }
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

    /// Alarms that ring before the lock.
    @Published private(set) var freeAlarmLimit = 2
    /// Show the 3-question quiz + "building your plan" step in onboarding.
    @Published private(set) var onboardingQuizEnabled = true
    /// Present the onboarding paywall inside onboarding, right after the plan
    /// is built and BEFORE the three permission prompts (true), or after the
    /// permissions as a sheet over the alarm list (false, the old placement).
    @Published private(set) var onboardingPaywallBeforePermissions = true
    /// Paywall blocks.
    @Published private(set) var paywallShowTimeline = true
    @Published private(set) var paywallShowSocialProof = true
    @Published private(set) var paywallOutcomeFeatures = true
    /// A "Leave without your trial?" confirmation when the X is tapped on a
    /// high-intent paywall (onboarding / post-alarm / locked).
    @Published private(set) var exitIntentEnabled = true
    /// After this many paywall dismissals the monthly plan is pre-selected
    /// (lower commitment for someone who has said no to yearly twice).
    @Published private(set) var dismissalsBeforeMonthlyDefault = 2
    /// Social proof. EMPTY BY DEFAULT — fill from real App Store reviews
    /// only; fabricated testimonials are an App Review and trust problem.
    @Published private(set) var socialProofHeadline = ""
    @Published private(set) var testimonials: [Testimonial] = []
    /// How long the onboarding intro price stays available, from the moment
    /// the onboarding paywall first appears. 0 = the intro price is never
    /// offered (everyone sees the standard price).
    @Published private(set) var onboardingOfferMinutes = 15
    /// Optional one-liner under the plan cards ("Launch pricing — ends…").
    /// Keep it true; a fake countdown is worse than none.
    @Published private(set) var urgencyLine = ""

    struct Testimonial: Codable, Hashable {
        var quote: String
        var author: String
        var stars: Int = 5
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

        freeAlarmLimit = max(1, int("freeAlarmLimit", freeAlarmLimit))
        onboardingQuizEnabled = bool("onboardingQuizEnabled", onboardingQuizEnabled)
        onboardingPaywallBeforePermissions = bool("onboardingPaywallBeforePermissions", onboardingPaywallBeforePermissions)
        paywallShowTimeline = bool("paywallShowTimeline", paywallShowTimeline)
        paywallShowSocialProof = bool("paywallShowSocialProof", paywallShowSocialProof)
        paywallOutcomeFeatures = bool("paywallOutcomeFeatures", paywallOutcomeFeatures)
        exitIntentEnabled = bool("exitIntentEnabled", exitIntentEnabled)
        dismissalsBeforeMonthlyDefault = max(0, int("dismissalsBeforeMonthlyDefault", dismissalsBeforeMonthlyDefault))
        onboardingOfferMinutes = max(0, int("onboardingOfferMinutes", onboardingOfferMinutes))
        socialProofHeadline = str("socialProofHeadline", socialProofHeadline)
        urgencyLine = str("urgencyLine", urgencyLine)
        if let raw = merged["testimonials"],
           let d = try? JSONSerialization.data(withJSONObject: raw),
           let list = try? JSONDecoder().decode([Testimonial].self, from: d) {
            testimonials = list
        }
        return true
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
