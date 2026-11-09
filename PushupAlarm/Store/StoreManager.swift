import Foundation
import StoreKit
import Combine
import SwiftUI   // for the shared `storeErrorAlert` modifier below
import UserNotifications

/// Handles all in-app purchases with StoreKit 2 (Milestone 6).
///
/// Two auto-renewing subscriptions (one group) unlock the **Pro** entitlement:
///   • **yearly** ($17.99/yr in the US, ~62% off monthly) — the hero plan, and
///   • **monthly** ($3.99/mo in the US). Every storefront has its own price set in App Store Connect; the app never hardcodes one.
/// There is NO free trial and no introductory offer (removed Oct 2026): the
/// free alarms are the trial. A "launch price" deadline shown on the paywall
/// comes from `RemoteConfig.launchPriceEndsAt` and must match a price
/// increase scheduled in App Store Connect.
/// Plus the **lifetime** non-consumable — pay once, Pro forever (price set
/// in App Store Connect, $34.99 in the US since Oct 2026; early buyers paid a $9.99 Founder's price and keep
/// it, of course).
/// A user is Pro if they own the lifetime OR have an active subscription.
///
/// StoreKit is the source of truth: `isPro` is derived from
/// `StoreKit.Transaction.currentEntitlements`, and a background listener keeps it fresh
/// (renewals, refunds, Ask-to-Buy approvals, purchases on other devices).
///
/// This type also owns the app's **gating rules** — what is Basic (free)
/// and what is Pro — so there's one place to change them (see "Gating
/// rules" below).
@MainActor
final class StoreManager: ObservableObject {
    static let shared = StoreManager()

    enum ProductID {
        /// The yearly plan ($17.99/yr) — the one yearly price, for everyone.
        static let yearly   = "com.jerryzhou.PushupAlarm.pro.yearly"
        /// LEGACY: the short-lived $29.99/yr product from the Milestone 14
        /// "intro price with a countdown" experiment. Removed from sale in
        /// App Store Connect (every subscription in the group shows up on
        /// Apple's Manage Subscriptions sheet, so a second yearly product
        /// can't be hidden). Kept here so anyone who subscribed to it keeps
        /// Pro and keeps renewing.
        static let yearlyStandard = "com.jerryzhou.PushupAlarm.pro.yearly.standard"
        static let monthly  = "com.jerryzhou.PushupAlarm.pro.monthly"
        /// One-time purchase, Pro forever.
        static let lifetime = "com.jerryzhou.PushupAlarm.pro.lifetime"
        /// What the paywall sells.
        /// Lifetime is no longer sold (Milestone 14) — it stays in `all` so
        /// people who bought it keep Pro.
        static let forSale: [String] = [yearly, monthly]
        static let subscriptions: Set<String> = [yearly, yearlyStandard, monthly]
        /// Everything that grants Pro (including the legacy lifetime).
        static let all: [String] = [yearly, yearlyStandard, monthly, lifetime]
    }

    // MARK: - Gating rules (single source of truth)
    //
    // Wakeout is FREEMIUM, the way the big alarm apps are:
    //
    //   Basic (free, forever)
    //     • one alarm that ALWAYS rings — the free tier never stops an alarm
    //     • the free exercises (push-ups and squats), every difficulty
    //     • the Default sounds, gentle wake-up, labels, quick alarms
    //     • streak and totals; unlimited practice of the free exercises
    //     • the coach's full review of the first few sessions
    //
    //   Pro
    //     • every exercise + "Surprise me"
    //     • the whole sound library and your own songs
    //     • the coach's review of every session, with history
    //     • full stats, more alarms, wake-up check, the bedtime wind-down
    //
    // Nothing a free user set up ever silently breaks: if Pro lapses, an
    // alarm that used a Pro exercise or sound still rings — with push-ups
    // and the Classic tone (`effective(_:)`).
    //
    // `RemoteConfig.hardLockAfterFreeAlarms` (off by default) restores the
    // older model — N free alarms with everything unlocked, then nothing
    // rings until the user subscribes — without an app update.

    /// The exercises Basic includes.
    static var freeExercises: Set<Exercise> { RemoteConfig.shared.freeExercises }

    /// How many wake-up alarms a free user may keep at once.
    static let freeConcurrentAlarmLimit = 1

    /// How many sessions get the coach's full review for free. Counted by
    /// reports on record, so it needs no bookkeeping of its own.
    static var freeCoachReports: Int { RemoteConfig.shared.freeCoachReports }

    /// Free "try it" practice sessions of Pro exercises.
    static var freeWorkoutLimit: Int { RemoteConfig.shared.freeWorkoutLimit }

    /// Legacy hard-lock model only: alarms that ring before the lock.
    static var freeAlarmLimit: Int { RemoteConfig.shared.freeAlarmLimit }

    /// Pro, or (legacy hard-lock model) still inside the free alarms.
    var hasProFeatures: Bool {
        RemoteConfig.shared.hardLockAfterFreeAlarms ? !isLocked : isPro
    }

    func isExerciseLocked(_ exercise: Exercise) -> Bool {
        !hasProFeatures && !Self.freeExercises.contains(exercise)
    }

    /// The Default shelf is free; everything else (and imported songs) is Pro.
    func isSoundLocked(_ sound: AlarmSound) -> Bool {
        !hasProFeatures && (sound.isCustom || sound.category != .default)
    }

    /// "Surprise me", wake-up check, the bedtime wind-down alarm.
    var isSurpriseLocked: Bool { !hasProFeatures }
    var isWakeCheckLocked: Bool { !hasProFeatures }
    var isBedtimeLocked: Bool { !hasProFeatures }

    /// The coach's detailed review. Free users get the first
    /// `freeCoachReports` sessions in full; after that the newest review is
    /// there but covered until they go Pro.
    func isCoachLocked(reportsOnRecord: Int) -> Bool {
        !hasProFeatures && reportsOnRecord > Self.freeCoachReports
    }

    /// Free coach reviews still to come (shown quietly on the Coach tab).
    func freeCoachReportsLeft(reportsOnRecord: Int) -> Int {
        max(0, Self.freeCoachReports - reportsOnRecord)
    }

    /// The detailed half of Stats (calendar, trends, form history).
    var isStatsLocked: Bool { !hasProFeatures }

    /// Whether the user may add another wake-up alarm given the current
    /// count. Basic is a single alarm — Pro lifts the cap.
    func canAddAlarm(currentCount: Int) -> Bool {
        isPro || currentCount < Self.freeConcurrentAlarmLimit
    }

    /// The exercises a "Surprise me" alarm may draw from right now.
    var surprisePool: [Exercise] {
        Exercise.allCases.filter { !isExerciseLocked($0) }
    }

    /// The alarm as it will actually ring for THIS user: anything Pro on it
    /// falls back to its free equivalent when the user isn't Pro, so a
    /// lapsed plan can never leave someone without their alarm.
    func effective(_ alarm: Alarm) -> Alarm {
        guard !hasProFeatures else { return alarm }
        var a = alarm
        if isExerciseLocked(a.exercise) {
            a.exercise = .pushup
            a.amount = Exercise.pushup.defaultAmount(for: a.difficulty)
        }
        if isSoundLocked(AlarmSound.resolve(a.sound)) { a.sound = AlarmSound.default.id }
        a.surprise = false
        a.wakeCheckMinutes = 0
        return a
    }

    /// Lifetime count of alarms that have rung on this install. Persisted
    /// in `UserDefaults`, so deleting alarms doesn't reset it.
    @Published private(set) var freeAlarmsUsed: Int

    private static let freeAlarmsUsedKey = "freeAlarmsUsed.v2"

    /// Lifetime count of free "try it" sessions STARTED on this install — a
    /// session is spent the moment its first rep is counted, so opening the
    /// camera and closing it again costs nothing.
    @Published private(set) var freeWorkoutsUsed: Int
    private static let freeWorkoutsUsedKey = "freeWorkoutsUsed.v1"

    /// Set the first time this install sees an active Pro entitlement and
    /// never cleared (win-back offers; the legacy lock).
    @Published private(set) var hasEverBeenPro: Bool
    private static let hasEverBeenProKey = "hasEverBeenPro.v1"

    /// LEGACY hard-lock model only (`RemoteConfig.hardLockAfterFreeAlarms`):
    /// true when the user hasn't paid and either the free alarms are spent
    /// or Pro has lapsed — no alarm is registered with the system until
    /// they subscribe. Always false in the default freemium model.
    var isLocked: Bool {
        RemoteConfig.shared.hardLockAfterFreeAlarms
            && !isPro && (hasEverBeenPro || freeAlarmsUsed >= Self.freeAlarmLimit)
    }

    /// Legacy hard-lock model: free alarms still to ring before the lock.
    var freeAlarmsRemaining: Int {
        hasEverBeenPro ? 0 : max(0, Self.freeAlarmLimit - freeAlarmsUsed)
    }

    /// Free "try it" sessions of Pro exercises still available.
    var freeWorkoutsRemaining: Int {
        max(0, Self.freeWorkoutLimit - freeWorkoutsUsed)
    }

    /// Whether practising `exercise` opens the camera (rather than the
    /// paywall): always for a free exercise or a Pro user; for a Pro
    /// exercise, while a free try is left.
    func canPractice(_ exercise: Exercise) -> Bool {
        !isExerciseLocked(exercise) || freeWorkoutsRemaining > 0
    }

    /// The first rep of a practice session was just counted. Only a free
    /// user trying a PRO exercise spends a try.
    func registerWorkoutStarted(_ exercise: Exercise = .pushup) {
        Analytics.log(.workoutStarted, ["is_pro": isPro, "exercise": exercise.rawValue])
        guard isExerciseLocked(exercise) else { return }
        freeWorkoutsUsed += 1
        UserDefaults.standard.set(freeWorkoutsUsed, forKey: Self.freeWorkoutsUsedKey)
        if freeWorkoutsUsed == Self.freeWorkoutLimit {
            Analytics.log(.freeWorkoutSpent)
        }
    }

    /// Sanity check at launch against the stats log, which records every
    /// alarm that has ever rung on this install: the counter can never
    /// claim MORE rings than are on record.
    func reconcileFreeAlarms(ringsOnRecord: Int) {
        let capped = max(0, min(freeAlarmsUsed, ringsOnRecord))
        guard capped != freeAlarmsUsed else { return }
        freeAlarmsUsed = capped
        UserDefaults.standard.set(freeAlarmsUsed, forKey: Self.freeAlarmsUsedKey)
    }

    /// An alarm has just started ringing. Called once per occurrence by the
    /// engine.
    func registerAlarmRing() {
        freeAlarmsUsed += 1
        UserDefaults.standard.set(freeAlarmsUsed, forKey: Self.freeAlarmsUsedKey)
        Analytics.log(.alarmRang, ["is_pro": isPro, "alarms_rung": freeAlarmsUsed])
        if !isPro, RemoteConfig.shared.hardLockAfterFreeAlarms, freeAlarmsUsed == Self.freeAlarmLimit {
            Analytics.log(.freeAlarmSpent)
        }
    }

    // MARK: - Proactive offers (the ONLY paywalls the user didn't ask for)
    //
    // Every other paywall opens because the user tapped something marked
    // Pro. These are the exceptions, and they are rationed hard so the app
    // never nags: one at the end of onboarding, and after that at most
    // `proactiveOfferMax` more in the app's lifetime, only right after a
    // win (an alarm beaten), never closer together than
    // `proactiveOfferMinDays`, and never once the user has said no twice.

    private static let proactiveCountKey = "proactiveOffers.count"
    private static let proactiveLastKey = "proactiveOffers.last"

    /// Should the post-alarm offer follow this celebration?
    /// - Parameter completedAlarms: alarms beaten so far, including this one.
    func shouldOfferAfterAlarm(completedAlarms: Int) -> Bool {
        guard !isPro else { return false }
        if RemoteConfig.shared.hardLockAfterFreeAlarms { return isLocked }
        let config = RemoteConfig.shared
        let defaults = UserDefaults.standard
        let shown = defaults.integer(forKey: Self.proactiveCountKey)
        guard shown < config.proactiveOfferMax else { return false }
        if let last = defaults.object(forKey: Self.proactiveLastKey) as? Date,
           Date().timeIntervalSince(last) < Double(config.proactiveOfferMinDays) * 86_400 {
            return false
        }
        // The first comes once the habit has had a few mornings to prove
        // itself; any later one waits for a real milestone.
        let first = config.proactiveOfferAfterAlarms
        return shown == 0 ? completedAlarms >= first : completedAlarms >= first * 4
    }

    func noteProactiveOfferShown() {
        let defaults = UserDefaults.standard
        defaults.set(defaults.integer(forKey: Self.proactiveCountKey) + 1, forKey: Self.proactiveCountKey)
        defaults.set(Date(), forKey: Self.proactiveLastKey)
    }

    // MARK: - Published state

    @Published private(set) var products: [Product] = []
    @Published private(set) var isPro = false
    /// True when the Pro entitlement comes from a subscription (yearly or
    /// monthly, as opposed to the legacy lifetime unlock) — drives
    /// "Manage subscription".
    @Published private(set) var isSubscriber = false
    @Published var lastError: String?

    /// A win-back offer (configured in App Store Connect ▸ the yearly
    /// subscription ▸ Win-back Offers) that StoreKit says this lapsed
    /// subscriber is eligible for. Nil for everyone else. The paywall
    /// swaps its yearly card for the discounted price when this is set.
    var winBackOffer: Product.SubscriptionOffer? {
        guard hasEverBeenPro, !isPro else { return nil }
        return yearly?.subscription?.winBackOffers.first
    }

    /// How many times a paywall has been closed without a purchase.
    var paywallDismissals: Int {
        UserDefaults.standard.integer(forKey: AppSettings.paywallDismissals)
    }
    func notePaywallDismissed() {
        UserDefaults.standard.set(paywallDismissals + 1, forKey: AppSettings.paywallDismissals)
    }

    // MARK: - Products

    var yearly: Product?   { products.first { $0.id == ProductID.yearly } }
    var monthly: Product?  { products.first { $0.id == ProductID.monthly } }
    var lifetime: Product? { products.first { $0.id == ProductID.lifetime } }

    private var updatesTask: Task<Void, Never>?
    private static let lastKnownProKey = "lastKnownIsPro.v1"

    private init() {
        freeAlarmsUsed = UserDefaults.standard.integer(forKey: Self.freeAlarmsUsedKey)
        freeWorkoutsUsed = UserDefaults.standard.integer(forKey: Self.freeWorkoutsUsedKey)
        hasEverBeenPro = UserDefaults.standard.bool(forKey: Self.hasEverBeenProKey)
        // Start from what StoreKit said last time: the real answer arrives
        // a moment after launch (`refreshEntitlements`), and without this a
        // subscriber would be treated as free for that moment — long enough
        // for the alarm sync to swap their sounds out and back in.
        isPro = UserDefaults.standard.bool(forKey: Self.lastKnownProKey)
        #if DEBUG
        if DebugHooks.forcePro { isPro = true }   // `-debugPro 1`, from the first frame
        #endif
        updatesTask = observeTransactionUpdates()
    }

    // MARK: - Lifecycle

    /// Load products and refresh entitlements. Call once at launch.
    func start() async {
        await loadProducts()
        await refreshEntitlements()
    }

    func loadProducts() async {
        do {
            products = try await Product.products(for: ProductID.forSale)
        } catch {
            lastError = L("Couldn’t load store products. Check your connection and try again.")
        }
    }

    // MARK: - Purchase / restore

    /// Attempt to buy a product. Returns true if the user is now Pro.
    @discardableResult
    func purchase(_ product: Product, winBack: Product.SubscriptionOffer? = nil) async -> Bool {
        do {
            var options: Set<Product.PurchaseOption> = []
            if let winBack { options.insert(.winBackOffer(winBack)) }
            let result = try await product.purchase(options: options)
            switch result {
            case .success(let verification):
                let transaction = try checkVerified(verification)
                await transaction.finish()
                await refreshEntitlements()
                Analytics.log(.purchased,
                              ["product": product.id,
                               "win_back": transaction.offer?.type == .winBack])
                return isPro
            case .userCancelled:
                Analytics.log(.paywallDismissed, ["reason": "cancelled_purchase", "product": product.id])
                return false
            case .pending:
                #if DEBUG
                print("🛒 purchase pending (Ask to Buy / SCA) for \(product.id)")
                #endif
                return false
            @unknown default:
                return false
            }
        } catch {
            #if DEBUG
            print("🛒 purchase threw for \(product.id): \(error)")
            #endif
            lastError = L("Purchase failed. Please try again.")
            return false
        }
    }

    /// Restore previous purchases (syncs with the App Store).
    func restore() async {
        do {
            try await AppStore.sync()
            await refreshEntitlements()
            if isPro { Analytics.log(.restored) }
            else { lastError = L("No previous purchases found for this Apple ID.") }
        } catch {
            lastError = L("Restore failed. Please try again.")
        }
    }

    // MARK: - Entitlements

    /// Recompute `isPro` from `StoreKit.Transaction.currentEntitlements`,
    /// the App Store's own record of what this Apple ID owns.
    func refreshEntitlements() async {
        var active = false
        var subscribed = false
        for await result in StoreKit.Transaction.currentEntitlements {
            #if DEBUG
            switch result {
            case .verified(let t):
                print("🛒 entitlement \(t.productID) env=\(t.environment.rawValue) expires=\(String(describing: t.expirationDate)) revoked=\(String(describing: t.revocationDate)) grantsPro=\(Self.grantsPro(t))")
            case .unverified(let t, let err):
                print("🛒 UNVERIFIED entitlement \(t.productID): \(err)")
            }
            #endif
            guard case .verified(let transaction) = result else { continue }
            if Self.grantsPro(transaction) {
                active = true
                if ProductID.subscriptions.contains(transaction.productID) {
                    subscribed = true
                }
            }
        }

        #if DEBUG
        print("🛒 refreshEntitlements → isPro=\(active) isSubscriber=\(subscribed)")
        #endif
        #if DEBUG
        if DebugHooks.forcePro { active = true }   // `-debugPro 1`
        #endif
        isPro = active
        UserDefaults.standard.set(active, forKey: Self.lastKnownProKey)
        isSubscriber = subscribed
        Analytics.setIsPro(active)
        if active, !hasEverBeenPro {
            hasEverBeenPro = true
            UserDefaults.standard.set(true, forKey: Self.hasEverBeenProKey)
        }
    }

    /// The ownership rule: one of our products, not refunded, and (for a
    /// subscription) not past its expiry.
    nonisolated private static func grantsPro(_ t: StoreKit.Transaction) -> Bool {
        guard ProductID.all.contains(t.productID), t.revocationDate == nil else { return false }
        if let expires = t.expirationDate, expires <= Date() { return false }
        return true
    }

    /// `.utility`, not `.background`: a renewal / refund / Ask-to-Buy
    /// approval should update `isPro` promptly, and background-priority
    /// tasks can be deferred for a long time on a busy device.
    private func observeTransactionUpdates() -> Task<Void, Never> {
        Task(priority: .utility) { [weak self] in
            for await update in StoreKit.Transaction.updates {
                guard let self else { continue }
                if let transaction = try? self.checkVerified(update) {
                    await transaction.finish()
                    await self.refreshEntitlements()
                }
            }
        }
    }

    nonisolated private func checkVerified<T>(_ result: VerificationResult<T>) throws -> T {
        switch result {
        case .verified(let safe):   return safe
        case .unverified:           throw StoreError.failedVerification
        }
    }

    enum StoreError: Error { case failedVerification }
}

// MARK: - Error alert (shared by Settings and the Paywall)

extension View {
    /// Present `StoreManager.lastError` as an alert and clear it on dismiss.
    /// One definition, so the two screens can't drift — and it should be
    /// attached to ONE presented screen at a time (the paywall is a sheet
    /// over Settings; Settings only attaches it while the paywall is down).
    func storeErrorAlert(_ store: StoreManager, enabled: Bool = true) -> some View {
        alert(L("Something went wrong"),
              isPresented: Binding(get: { enabled && store.lastError != nil },
                                   set: { if !$0 { store.lastError = nil } })) {
            Button(L("OK"), role: .cancel) { store.lastError = nil }
        } message: {
            Text(store.lastError ?? "")
        }
    }
}
