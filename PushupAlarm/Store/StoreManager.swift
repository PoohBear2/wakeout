import Foundation
import StoreKit
import Combine
import SwiftUI   // for the shared `storeErrorAlert` modifier below

/// Handles all in-app purchases with StoreKit 2 (Milestone 6).
///
/// Two products unlock the same **Pro** entitlement:
///   • a **yearly subscription** ($4.99/yr), and
///   • a **lifetime** non-consumable ($9.99 Founder's price).
/// A user is Pro if they own the lifetime OR have an active subscription.
///
/// StoreKit is the source of truth: `isPro` is derived from
/// `StoreKit.Transaction.currentEntitlements`, and a background listener keeps it fresh
/// (renewals, refunds, Ask-to-Buy approvals, purchases on other devices).
///
/// This type also owns the app's **gating rules** so there's one place to change
/// what's free vs. Pro.
@MainActor
final class StoreManager: ObservableObject {
    static let shared = StoreManager()

    enum ProductID {
        static let yearly   = "com.jerryzhou.PushupAlarm.pro.yearly"
        static let lifetime = "com.jerryzhou.PushupAlarm.pro.lifetime"
        static let all: [String] = [yearly, lifetime]
    }

    // MARK: - Gating rules (single source of truth)

    /// How many alarms a free user may keep.
    static let freeAlarmLimit = 1

    /// Free users can only use the default ("Classic") sound.
    func isSoundLocked(_ sound: AlarmSound) -> Bool {
        !isPro && sound.id != AlarmSound.default.id
    }

    /// Form feedback (the Form card on the alarm list) is Pro only.
    var isFormFeedbackLocked: Bool { !isPro }

    /// Whether a free user is allowed to add another alarm given the current count.
    func canAddAlarm(currentCount: Int) -> Bool {
        isPro || currentCount < Self.freeAlarmLimit
    }

    // MARK: - Published state

    @Published private(set) var products: [Product] = []
    @Published private(set) var isPro = false
    /// True when the Pro entitlement comes from the yearly subscription
    /// (as opposed to the lifetime unlock) — drives "Manage subscription".
    @Published private(set) var isSubscriber = false
    @Published var lastError: String?

    var yearly: Product?   { products.first { $0.id == ProductID.yearly } }
    var lifetime: Product? { products.first { $0.id == ProductID.lifetime } }

    private var updatesTask: Task<Void, Never>?

    private init() {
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
            products = try await Product.products(for: ProductID.all)
        } catch {
            lastError = L("Couldn’t load store products. Check your connection and try again.")
#if DEBUG
            print("StoreManager: loadProducts failed — \(error)")
#endif
        }
    }

    // MARK: - Purchase / restore

    /// Attempt to buy a product. Returns true if the user is now Pro.
    @discardableResult
    func purchase(_ product: Product) async -> Bool {
        do {
            let result = try await product.purchase()
            switch result {
            case .success(let verification):
                let transaction = try checkVerified(verification)
                #if DEBUG
                print("StoreManager: purchase SUCCESS \(transaction.productID) id=\(transaction.id) type=\(transaction.productType) env=\(transaction.environment) revoked=\(transaction.revocationDate != nil) expires=\(String(describing: transaction.expirationDate))")
                #endif
                await transaction.finish()
                await refreshEntitlements()
                return isPro
            case .userCancelled:
#if DEBUG
                print("StoreManager: purchase CANCELLED \(product.id)")
#endif
                return false
            case .pending:
#if DEBUG
                print("StoreManager: purchase PENDING \(product.id) (Ask to Buy / SCA)")
#endif
                return false
            @unknown default:
#if DEBUG
                print("StoreManager: purchase returned unknown result for \(product.id)")
#endif
                return false
            }
        } catch {
            lastError = L("Purchase failed. Please try again.")
#if DEBUG
            print("StoreManager: purchase failed — \(error)")
#endif
            return false
        }
    }

    /// Restore previous purchases (syncs with the App Store).
    func restore() async {
        do {
            try await AppStore.sync()
            await refreshEntitlements()
            if !isPro { lastError = L("No previous purchases found for this Apple ID.") }
        } catch {
            lastError = L("Restore failed. Please try again.")
#if DEBUG
            print("StoreManager: restore failed — \(error)")
#endif
        }
    }

    // MARK: - Entitlements

    /// Recompute `isPro`.
    ///
    /// `StoreKit.Transaction.currentEntitlements` is the primary source. It has been
    /// seen returning NOTHING under Xcode's local StoreKit testing on a
    /// physical device even though verified, unrevoked, unexpired purchases
    /// exist — so when it comes back empty we fall back to
    /// `StoreKit.Transaction.latest(for:)` per product and apply the same rules
    /// (verified, our product, not revoked, not expired).
    func refreshEntitlements() async {
        var active = false
        var subscribed = false
        var seen = 0   // diagnostics only
        for await result in StoreKit.Transaction.currentEntitlements {
            seen += 1
            switch result {
            case .verified(let transaction):
                #if DEBUG
                print("StoreManager: entitlement \(transaction.productID) revoked=\(transaction.revocationDate != nil) expires=\(String(describing: transaction.expirationDate))")
                #endif
                if Self.grantsPro(transaction) {
                    active = true
                    if transaction.productID == ProductID.yearly { subscribed = true }
                }
            case .unverified(let transaction, let error):
#if DEBUG
                print("StoreManager: UNVERIFIED entitlement \(transaction.productID) — \(error)")
#else
                _ = (transaction, error)
#endif
            }
        }
#if DEBUG
        print("StoreManager: refreshEntitlements — \(seen) entitlement(s), isPro=\(active)")
#else
        _ = seen
#endif

        #if DEBUG
        // Xcode StoreKit-testing workaround only — never trusted in release
        // builds, where `currentEntitlements` is authoritative.
        if !active {
            for id in ProductID.all {
                guard let result = await StoreKit.Transaction.latest(for: id) else { continue }
                switch result {
                case .verified(let t):
                    let ok = Self.grantsPro(t)
                    print("StoreManager: latest(\(id)) env=\(t.environment.rawValue) revoked=\(t.revocationDate != nil) expires=\(String(describing: t.expirationDate)) grantsPro=\(ok)")
                    if ok {
                        active = true
                        if t.productID == ProductID.yearly { subscribed = true }
                    }
                case .unverified(_, let error):
                    print("StoreManager: latest(\(id)) UNVERIFIED — \(error)")
                }
            }
            if active { print("StoreManager: isPro granted via StoreKit.Transaction.latest fallback") }
        }
        #endif

        isPro = active
        isSubscriber = subscribed
    }

    /// The ownership rule shared by both paths: one of our products, not
    /// refunded, and (for the subscription) not past its expiry.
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
