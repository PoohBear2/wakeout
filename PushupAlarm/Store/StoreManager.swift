import Foundation
import StoreKit
import Combine
import SwiftUI   // for the shared `storeErrorAlert` modifier below
import UserNotifications

/// Handles all in-app purchases with StoreKit 2 (Milestone 6).
///
/// Two auto-renewing subscriptions (one group) unlock the **Pro** entitlement:
///   • **yearly** ($17.99/yr in the US, 50% off monthly) — the hero plan, with a **7-day free trial**
///     (an introductory offer configured in App Store Connect; the paywall
///     reads it from StoreKit and only shows it to eligible users), and
///   • **monthly** ($2.99/mo in the US). Every storefront has its own price set in App Store Connect (e.g. ₹99 / ₹599 in India); the app never hardcodes one.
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
/// Pro is also never re-trialed: once an Apple ID has held Pro on this
/// install, a lapsed subscription locks the app immediately — the user
/// has to subscribe again, not ring another free alarm.
@MainActor
final class StoreManager: ObservableObject {
    static let shared = StoreManager()

    enum ProductID {
        /// The INTRO-PRICE yearly plan ($17.99/yr): offered only while the
        /// onboarding offer window is open (`onboardingOfferActive`).
        static let yearly   = "com.jerryzhou.PushupAlarm.pro.yearly"
        /// The regular yearly plan ($29.99/yr) — what everyone sees once the
        /// onboarding window has closed. A separate product rather than a
        /// price change so existing subscribers are never repriced.
        static let yearlyStandard = "com.jerryzhou.PushupAlarm.pro.yearly.standard"
        static let monthly  = "com.jerryzhou.PushupAlarm.pro.monthly"
        /// One-time purchase, Pro forever.
        static let lifetime = "com.jerryzhou.PushupAlarm.pro.lifetime"
        /// What the paywall sells.
        /// Lifetime is no longer sold (Milestone 14) — it stays in `all` so
        /// people who bought it keep Pro.
        static let forSale: [String] = [yearly, yearlyStandard, monthly]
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

    /// This Apple ID may start the yearly plan's free trial (never had an
    /// introductory offer in this subscription group). StoreKit decides;
    /// the paywall shows "Start free trial" only when this is true.
    @Published private(set) var isTrialEligible = false
    /// Currently inside the free trial (the active subscription transaction
    /// is the introductory offer).
    @Published private(set) var isInTrial = false
    /// When the current trial converts to paid (nil outside a trial).
    @Published private(set) var trialEndsAt: Date?

    /// A win-back offer (configured in App Store Connect ▸ the yearly
    /// subscription ▸ Win-back Offers) that StoreKit says this lapsed
    /// subscriber is eligible for. Nil for everyone else. The paywall
    /// swaps its yearly card for the discounted price when this is set.
    var winBackOffer: Product.SubscriptionOffer? {
        guard hasEverBeenPro, !isPro else { return nil }
        return yearlyStandard?.subscription?.winBackOffers.first
            ?? yearly?.subscription?.winBackOffers.first
    }

    /// How many times a paywall has been closed without a purchase.
    var paywallDismissals: Int {
        UserDefaults.standard.integer(forKey: AppSettings.paywallDismissals)
    }
    func notePaywallDismissed() {
        UserDefaults.standard.set(paywallDismissals + 1, forKey: AppSettings.paywallDismissals)
    }

    // MARK: - Onboarding intro price (limited-time, enforced)

    /// When the intro price stops being offered on this install. Set the
    /// first time the onboarding paywall appears; never extended. Nil until
    /// then. The deadline is REAL: after it, `yearly` resolves to the
    /// standard-price product and the intro product is never sold again
    /// here — a "limited time" offer that isn't is a 3.1.1 / FTC problem.
    private static let onboardingOfferExpiresKey = "onboardingOffer.expiresAt"
    @Published private(set) var onboardingOfferExpiresAt: Date? =
        UserDefaults.standard.object(forKey: "onboardingOffer.expiresAt") as? Date

    /// Open the window once (idempotent). Length comes from remote config.
    func startOnboardingOfferIfNeeded() {
        guard onboardingOfferExpiresAt == nil else { return }
        let ends = Date().addingTimeInterval(TimeInterval(RemoteConfig.shared.onboardingOfferMinutes * 60))
        onboardingOfferExpiresAt = ends
        UserDefaults.standard.set(ends, forKey: Self.onboardingOfferExpiresKey)
    }

    /// True while the intro price is still on the table. Never true before
    /// the window has been opened (a user who somehow reaches a paywall
    /// before onboarding sees the standard price).
    var onboardingOfferActive: Bool {
        guard let ends = onboardingOfferExpiresAt else { return false }
        return Date() < ends
    }

    /// The intro-price product, only while the window is open.
    var yearlyIntro: Product? {
        onboardingOfferActive ? products.first { $0.id == ProductID.yearly } : nil
    }
    /// The regular-price yearly product.
    var yearlyStandard: Product? { products.first { $0.id == ProductID.yearlyStandard } }

    /// The yearly plan the paywall sells right now: intro price while the
    /// window is open, standard price after. Deliberately NO fallback to
    /// the intro product once the window has closed — if the standard
    /// product hasn't loaded, the yearly card shows a dash rather than
    /// quietly re-offering the "expired" price.
    var yearly: Product? { yearlyIntro ?? yearlyStandard }
    var monthly: Product?  { products.first { $0.id == ProductID.monthly } }
    var lifetime: Product? { products.first { $0.id == ProductID.lifetime } }

    /// The yearly plan's free-trial introductory offer, if one is configured.
    var trialOffer: Product.SubscriptionOffer? {
        guard let offer = yearly?.subscription?.introductoryOffer,
              offer.paymentMode == .freeTrial else { return nil }
        return offer
    }

    /// Length of the free trial in days (7 for "1 week"), or nil if there
    /// is no trial on offer or this user isn't eligible.
    var trialDays: Int? {
        guard isTrialEligible, let offer = trialOffer else { return nil }
        let p = offer.period
        let n = p.value * offer.periodCount
        switch p.unit {
        case .day:   return n
        case .week:  return n * 7
        case .month: return n * 30
        case .year:  return n * 365
        @unknown default: return n
        }
    }

    /// Whether the paywall should sell the trial: an eligible user, a
    /// configured offer, products loaded.
    var offersTrial: Bool { trialDays != nil }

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
            await refreshTrialEligibility()
        } catch {
            lastError = L("Couldn’t load store products. Check your connection and try again.")
        }
    }

    /// Ask StoreKit whether this Apple ID can still take the introductory
    /// offer. (Eligibility is per subscription GROUP, so a past monthly
    /// subscriber isn't eligible for the yearly trial either.)
    func refreshTrialEligibility() async {
        guard let sub = yearly?.subscription, trialOffer != nil else {
            isTrialEligible = false
            return
        }
        isTrialEligible = await sub.isEligibleForIntroOffer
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
                let startedTrial = transaction.offer?.type == .introductory
                Analytics.log(startedTrial ? .trialStarted : .purchased,
                              ["product": product.id,
                               "win_back": transaction.offer?.type == .winBack])
                if startedTrial, let ends = transaction.expirationDate {
                    scheduleTrialReminder(trialEndsAt: ends)
                }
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
        var inTrial = false
        var trialEnd: Date?
        for await result in StoreKit.Transaction.currentEntitlements {
            guard case .verified(let transaction) = result else { continue }
            if Self.grantsPro(transaction) {
                active = true
                if ProductID.subscriptions.contains(transaction.productID) {
                    subscribed = true
                    if transaction.offer?.type == .introductory {
                        inTrial = true
                        trialEnd = transaction.expirationDate
                    }
                }
            }
        }

        isPro = active
        isSubscriber = subscribed
        isInTrial = inTrial
        trialEndsAt = trialEnd
        Analytics.setIsPro(active)
        if active, !hasEverBeenPro {
            hasEverBeenPro = true
            UserDefaults.standard.set(true, forKey: Self.hasEverBeenProKey)
        }
        if !active { await refreshTrialEligibility() }
    }

    // MARK: - Trial reminder

    private static let trialReminderID = "trialReminder"

    /// A local notification two days before the trial converts to paid.
    /// Apple requires nothing here, but users who are warned rarely refund
    /// or leave a 1-star "I was charged" review — and the reminder itself
    /// is a re-engagement nudge. Skipped silently if notifications are off.
    private func scheduleTrialReminder(trialEndsAt: Date) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [Self.trialReminderID])
        let fireAt = trialEndsAt.addingTimeInterval(-2 * 24 * 3600)
        guard fireAt > Date() else { return }
        let content = UNMutableNotificationContent()
        content.title = L("Your free trial ends in 2 days")
        content.body = L("Wakeout Pro continues automatically at the yearly price. Cancel anytime in Settings.")
        content.sound = .default
        var comps = Calendar.current.dateComponents([.year, .month, .day], from: fireAt)
        comps.hour = 10; comps.minute = 0
        let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
        center.add(UNNotificationRequest(identifier: Self.trialReminderID,
                                         content: content, trigger: trigger))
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
