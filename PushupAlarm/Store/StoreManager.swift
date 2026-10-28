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
/// This type also owns the app's **gating rules** so there's one place to change
/// what's free vs. Pro. The free tier is measured in alarms RUNG:
/// `freeAlarmLimit` alarm(s) (wake-up or bedtime) ring with the FULL Pro
/// feature set; after that `isLocked` puts every action behind the paywall.
/// Pro is also never re-tried for free: once an Apple ID has held Pro on this
/// install, a lapsed subscription locks the app immediately — the user
/// has to subscribe again, not ring another free alarm.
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

    /// How many alarms ring for free. Every alarm that goes off — a wake-up
    /// alarm or the bedtime alarm — spends one. Once they're used up, every
    /// action in the app opens the paywall until the user subscribes.
    ///
    /// The free alarms come with EVERY Pro feature (every sound, form
    /// feedback, Stats) so the trial shows what Pro actually is. The one
    /// thing they don't include is several wake-up alarms at once
    /// (`freeConcurrentAlarmLimit`) — one alarm at a time, with everything on.
    /// Two, not one: the second morning is where the habit (and the
    /// decision to pay) actually forms, and the count is shown to the
    /// user at every step so the paywall never surprises them.
    static var freeAlarmLimit: Int { RemoteConfig.shared.freeAlarmLimit }

    /// How many wake-up alarms a free user may keep at once. (The bedtime
    /// alarm lives in Settings and doesn't count toward this.)
    static let freeConcurrentAlarmLimit = 1

    /// Whether Pro features are usable right now: the user is Pro, or is
    /// still inside the free alarm (`!isLocked`). Every feature gate below
    /// keys off this rather than `isPro`, so the trial is the full product.
    var hasProFeatures: Bool { !isLocked }

    /// Every sound is open during the free alarm and for Pro.
    func isSoundLocked(_ sound: AlarmSound) -> Bool {
        !hasProFeatures && sound.id != AlarmSound.default.id
    }

    /// Form feedback (the Form card on the alarm list).
    var isFormFeedbackLocked: Bool { !hasProFeatures }

    /// Stats.
    var isStatsLocked: Bool { !hasProFeatures }

    /// Whether the user may add another wake-up alarm given the current
    /// count. The free alarm is a single alarm — Pro lifts the cap.
    func canAddAlarm(currentCount: Int) -> Bool {
        isPro || currentCount < Self.freeConcurrentAlarmLimit
    }

    /// Lifetime count of alarms that have rung on this install. Persisted
    /// in `UserDefaults`, so deleting alarms doesn't reset it. Counted for
    /// Pro users too, so a lapsed subscription doesn't restart the trial.
    @Published private(set) var freeAlarmsUsed: Int

    /// Fresh key on every install and on this update: the counter starts
    /// at 0 for everyone, so the first alarm is always free.
    private static let freeAlarmsUsedKey = "freeAlarmsUsed.v2"

    /// Set the first time this install sees an active Pro entitlement and
    /// never cleared. A former subscriber whose plan has expired is locked
    /// right away, even if they never rang an alarm while subscribed —
    /// the free alarm is for people who have never paid, not a fallback
    /// after Pro lapses.
    @Published private(set) var hasEverBeenPro: Bool
    private static let hasEverBeenProKey = "hasEverBeenPro.v1"

    /// True when the user hasn't paid and either the free alarm is spent
    /// or Pro has lapsed. The alarm list is covered by a paywall that
    /// can't be dismissed (`ContentView`), and no alarm is registered with
    /// the system (`AlarmEngine.rescheduleAll`) — buying Pro re-registers
    /// them.
    var isLocked: Bool {
        !isPro && (hasEverBeenPro || freeAlarmsUsed >= Self.freeAlarmLimit)
    }

    /// Free alarms still to ring before the lock — what the alarm list's
    /// free-tier banner shows, so the paywall never comes as a surprise.
    var freeAlarmsRemaining: Int {
        hasEverBeenPro ? 0 : max(0, Self.freeAlarmLimit - freeAlarmsUsed)
    }

    /// Sanity check at launch against the stats log, which records every
    /// alarm that has ever rung on this install: the counter can never
    /// claim MORE rings than are on record. If it somehow does (a corrupted
    /// or stale value), it's pulled back down, so nobody is ever locked out
    /// of alarms they never used. It is never raised here — the log is only
    /// a ceiling, not the source of the count.
    func reconcileFreeAlarms(ringsOnRecord: Int) {
        let capped = max(0, min(freeAlarmsUsed, ringsOnRecord))
        guard capped != freeAlarmsUsed else { return }
        freeAlarmsUsed = capped
        UserDefaults.standard.set(freeAlarmsUsed, forKey: Self.freeAlarmsUsedKey)
    }

    /// An alarm has just started ringing: spend one free alarm. Called once
    /// per occurrence by the engine (a challenge that re-rings after the
    /// app was killed mid-pushups was already counted).
    func registerAlarmRing() {
        freeAlarmsUsed += 1
        UserDefaults.standard.set(freeAlarmsUsed, forKey: Self.freeAlarmsUsedKey)
        Analytics.log(.alarmRang, ["is_pro": isPro, "free_alarms_used": freeAlarmsUsed])
        if !isPro, freeAlarmsUsed == Self.freeAlarmLimit {
            Analytics.log(.freeAlarmSpent)
        }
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

    private init() {
        freeAlarmsUsed = UserDefaults.standard.integer(forKey: Self.freeAlarmsUsedKey)
        hasEverBeenPro = UserDefaults.standard.bool(forKey: Self.hasEverBeenProKey)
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
                return false
            @unknown default:
                return false
            }
        } catch {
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
            guard case .verified(let transaction) = result else { continue }
            if Self.grantsPro(transaction) {
                active = true
                if ProductID.subscriptions.contains(transaction.productID) {
                    subscribed = true
                }
            }
        }

        isPro = active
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
