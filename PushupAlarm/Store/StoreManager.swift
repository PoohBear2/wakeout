import Foundation
import StoreKit
import Combine
import SwiftUI   // for the shared `storeErrorAlert` modifier below
import UserNotifications

/// Handles all in-app purchases with StoreKit 2 (Milestone 6).
///
/// Wakeout has NO free tier: the app is onboarding → a hard paywall → the
/// app, and `isPro` is the one entitlement that opens it (`ContentView`
/// decides what to show from it). Three products grant it:
///   • **yearly** ($39.99/yr in the US) — the hero plan,
///   • **monthly** ($4.99/mo in the US), both auto-renewing, one group, and
///   • **lifetime** ($99.99 in the US) — a non-consumable, pay once.
/// Yearly is eight months of monthly (33% off twelve): the ratio the plans
/// have always had, so a change to one price means changing the other.
/// Every storefront has its own price set in App Store Connect; the app
/// never hardcodes one. There is no free trial / introductory offer on the
/// products. A "launch price" deadline shown on the paywall comes from
/// `RemoteConfig.launchPriceEndsAt` and must match a price increase
/// scheduled in App Store Connect.
///
/// StoreKit is the source of truth: `isPro` is derived from
/// `StoreKit.Transaction.currentEntitlements`, and a background listener keeps it fresh
/// (renewals, refunds, Ask-to-Buy approvals, purchases on other devices).
///
/// The entitlement gates the app's UI ONLY. Nothing in the alarm engine
/// reads it: an alarm that is set rings, and can be beaten, even after the
/// plan has lapsed.
@MainActor
final class StoreManager: ObservableObject {
    static let shared = StoreManager()

    enum ProductID {
        /// The yearly plan ($39.99/yr) — the one yearly price, for everyone.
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
        static let forSale: [String] = [yearly, monthly, lifetime]
        static let subscriptions: Set<String> = [yearly, yearlyStandard, monthly]
        /// Everything that grants Pro.
        static let all: [String] = [yearly, yearlyStandard, monthly, lifetime]
    }

    // MARK: - Counters (analytics only)

    /// Lifetime count of alarms that have rung on this install.
    private var alarmsRung: Int
    private static let alarmsRungKey = "freeAlarmsUsed.v2"   // key kept from the old model

    /// Set the first time this install sees an active entitlement and never
    /// cleared: tells a lapsed subscriber (paywall copy, win-back offer)
    /// from someone who has never paid.
    @Published private(set) var hasEverBeenPro: Bool
    private static let hasEverBeenProKey = "hasEverBeenPro.v1"

    /// The first rep of a practice session was just counted.
    func registerWorkoutStarted(_ exercise: Exercise = .pushup) {
        Analytics.log(.workoutStarted, ["is_pro": isPro, "exercise": exercise.rawValue])
    }

    /// An alarm has just started ringing. Called once per occurrence by the
    /// engine.
    func registerAlarmRing() {
        alarmsRung += 1
        UserDefaults.standard.set(alarmsRung, forKey: Self.alarmsRungKey)
        Analytics.log(.alarmRang, ["is_pro": isPro, "alarms_rung": alarmsRung])
    }

    // MARK: - Published state

    @Published private(set) var products: [Product] = []
    @Published private(set) var isPro = false
    /// False until StoreKit has answered once this launch. The root view
    /// holds the launch screen until then, so a subscriber never sees the
    /// paywall flash by (and a lapsed one never sees the app).
    @Published private(set) var entitlementsLoaded = false
    /// True when the Pro entitlement comes from a subscription (yearly or
    /// monthly, as opposed to the lifetime unlock) — drives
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

    // MARK: - Products

    var yearly: Product?   { products.first { $0.id == ProductID.yearly } }
    var monthly: Product?  { products.first { $0.id == ProductID.monthly } }
    var lifetime: Product? { products.first { $0.id == ProductID.lifetime } }

    private var updatesTask: Task<Void, Never>?
    /// A purchase verified in this session. `currentEntitlements` can trail
    /// the purchase sheet by a moment; without this the buyer would sit on
    /// the paywall until the next launch. Dropped as soon as StoreKit's own
    /// list carries an entitlement, or the purchase is refunded or expires.
    private var justPurchased: StoreKit.Transaction?
    /// The follow-up check scheduled while a renewal is in flight (see
    /// `renewalInFlight`).
    private var renewalRecheck: Task<Void, Never>?
    /// How long past a period's end a renewing subscription keeps the app
    /// open while the renewal's transaction is still on its way.
    private static let renewalGrace: TimeInterval = 120
    private static let lastKnownProKey = "lastKnownIsPro.v1"

    private init() {
        alarmsRung = UserDefaults.standard.integer(forKey: Self.alarmsRungKey)
        hasEverBeenPro = UserDefaults.standard.bool(forKey: Self.hasEverBeenProKey)
        // Start from what StoreKit said last time. The root view waits for
        // the real answer (`entitlementsLoaded`); this is only what it falls
        // back on if StoreKit is slow to give one (see `start`).
        isPro = UserDefaults.standard.bool(forKey: Self.lastKnownProKey)
        #if DEBUG
        if DebugHooks.forcePro {   // `-debugPro 1`, from the first frame
            isPro = true
            entitlementsLoaded = true
        }
        #endif
        updatesTask = observeTransactionUpdates()
    }

    // MARK: - Lifecycle

    /// Refresh entitlements and load products. Call once at launch.
    ///
    /// Entitlements FIRST: they come from the device's own StoreKit record
    /// (no network needed) and the whole UI waits on them, while the product
    /// list is a network fetch only the paywall needs. If StoreKit still
    /// hasn't answered after a few seconds, stop holding the launch screen
    /// and go with the last known answer; the real one corrects it when it
    /// lands.
    func start() async {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            self?.entitlementsLoaded = true
        }
        await refreshEntitlements()
        await loadProducts()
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
                justPurchased = transaction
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
        if active {
            justPurchased = nil   // StoreKit's list has caught up
        } else if let bought = justPurchased {
            if Self.grantsPro(bought), !Self.hasExpired(bought) {
                active = true
                subscribed = ProductID.subscriptions.contains(bought.productID)
            } else {
                justPurchased = nil
            }
        }
        // A subscriber is never put on the paywall at the turn of a billing
        // period: if the period ended moments ago and the plan is renewing,
        // stay open and look again once the renewal has had time to land.
        renewalRecheck?.cancel()
        renewalRecheck = nil
        if !active, isPro, await renewalInFlight() {
            active = true
            subscribed = true
            renewalRecheck = Task { [weak self] in
                try? await Task.sleep(for: .seconds(20))
                guard !Task.isCancelled else { return }
                await self?.refreshEntitlements()
            }
        }

        #if DEBUG
        print("🛒 refreshEntitlements → isPro=\(active) isSubscriber=\(subscribed)")
        #endif
        #if DEBUG
        if DebugHooks.forcePro { active = true }   // `-debugPro 1`
        #endif
        isPro = active
        entitlementsLoaded = true
        UserDefaults.standard.set(active, forKey: Self.lastKnownProKey)
        isSubscriber = subscribed
        Analytics.setIsPro(active)
        if active, !hasEverBeenPro {
            hasEverBeenPro = true
            UserDefaults.standard.set(true, forKey: Self.hasEverBeenProKey)
        }
    }

    /// The ownership rule for a transaction StoreKit lists as a current
    /// entitlement: one of our products, and not refunded.
    ///
    /// Expiry is deliberately NOT re-checked against the device clock here.
    /// `currentEntitlements` only carries subscriptions StoreKit itself
    /// holds to be active (subscribed, or in a billing grace period), and
    /// at the turn of a period it can still list the transaction whose
    /// `expirationDate` passed seconds ago while the renewal is on its way.
    /// Second-guessing it put paying subscribers on the paywall (seen in
    /// the sandbox, where a period lasts minutes; a wrong device clock
    /// would do the same in production).
    nonisolated private static func grantsPro(_ t: StoreKit.Transaction) -> Bool {
        ProductID.all.contains(t.productID) && t.revocationDate == nil
    }

    /// For a transaction WE are holding on to (`justPurchased`), which
    /// StoreKit is not vouching for at the moment.
    nonisolated private static func hasExpired(_ t: StoreKit.Transaction) -> Bool {
        if let expires = t.expirationDate { return expires <= Date() }
        return false
    }

    /// True when a subscription's period ended within `renewalGrace` and it
    /// is set to renew: the renewal's transaction is about to arrive, and
    /// StoreKit's entitlement list can be empty for a moment in between.
    /// Bounded by `renewalGrace`, so a plan that fails to renew (billing
    /// problem) or was cancelled still lapses.
    private func renewalInFlight() async -> Bool {
        for id in ProductID.subscriptions {
            guard case .verified(let t)? = await StoreKit.Transaction.latest(for: id),
                  t.revocationDate == nil, !t.isUpgraded,
                  let expires = t.expirationDate,
                  Date().timeIntervalSince(expires) < Self.renewalGrace,
                  let status = await t.subscriptionStatus,
                  status.state != .revoked,
                  case .verified(let renewal) = status.renewalInfo,
                  renewal.willAutoRenew
            else { continue }
            #if DEBUG
            print("🛒 \(id) expired \(expires), renewal in flight (state=\(status.state))")
            #endif
            return true
        }
        return false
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
                    await self.forget(revoked: transaction)
                    await self.refreshEntitlements()
                }
            }
        }
    }

    /// A refund of the purchase made this session ends its head start.
    private func forget(revoked transaction: StoreKit.Transaction) {
        if transaction.revocationDate != nil, transaction.productID == justPurchased?.productID {
            justPurchased = nil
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
    /// One definition, so the two screens can't drift. Settings and the
    /// paywall are never on screen together, so each simply attaches it.
    func storeErrorAlert(_ store: StoreManager) -> some View {
        alert(L("Something went wrong"),
              isPresented: Binding(get: { store.lastError != nil },
                                   set: { if !$0 { store.lastError = nil } })) {
            Button(L("OK"), role: .cancel) { store.lastError = nil }
        } message: {
            Text(store.lastError ?? "")
        }
    }
}
