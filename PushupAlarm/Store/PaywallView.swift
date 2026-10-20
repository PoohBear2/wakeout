import SwiftUI
import StoreKit

/// Where the paywall was opened from. Each moment gets its own headline
/// and sub-copy, because "you just did it" converts differently from "you
/// tapped a locked button" — and the context is logged with every
/// `paywall_seen` so the funnel shows WHICH moment pays.
enum PaywallContext: String, Identifiable {
    /// Upgrade button, Settings, a locked feature.
    case general
    /// Right after onboarding — the free alarm is explained, the trial offered.
    case onboarding
    /// The free alarm's pushups were just completed: the product has proven
    /// itself seconds ago.
    case postAlarm
    /// The free alarm is spent (or Pro lapsed) and the user tapped something:
    /// the win-back screen.
    case locked

    var id: String { rawValue }
}

/// The paywall (Milestone 6, trial + contexts in Milestone 13).
///
/// Leads with the **yearly** subscription ($17.99/yr in the US; 50% off twelve months of monthly) as the hero — with its
/// **7-day free trial** when StoreKit says the user is eligible — the
/// **monthly** plan ($2.99/mo in the US) as the low-commitment option, and a
/// **lifetime** one-time purchase for people who hate subscriptions.
/// Prices come from StoreKit (`displayPrice`); a dash is shown until products
/// have loaded. The yearly card's "SAVE n%" badge and per-month breakdown are
/// computed from the live prices, so they stay right in every storefront and
/// after any price change in App Store Connect.
///
/// App Review (3.1.2): the amount actually billed ("$17.99 / yr") is the most
/// prominent price on each card; the per-month equivalent is secondary.
///
/// Always a closable sheet. Once the free alarm is used up
/// (`StoreManager.isLocked`) the alarm list opens it for every action until
/// the user pays.
struct PaywallView: View {
    var context: PaywallContext = .general

    @EnvironmentObject private var store: StoreManager
    @Environment(\.dismiss) private var dismiss

    private enum Plan { case yearly, monthly, lifetime }
    @State private var selected: Plan = .yearly
    @State private var isPurchasing = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    header
                    featureList
                    planCards
                    ctaButton
                    restoreAndLegal
                }
                .padding(24)
            }
            .background(AppBackdrop())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        Analytics.log(.paywallDismissed, ["context": context.rawValue])
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.body.weight(.semibold))
                    }
                    .accessibilityLabel(L("Close"))
                }
            }
            .onChange(of: store.isPro) { _, pro in
                if pro { dismiss() }   // unlocked — get out of the way
            }
            // Don't replay an error from an earlier screen the moment we open.
            .onAppear {
                store.lastError = nil
                Analytics.log(.paywallSeen, ["context": context.rawValue,
                                             "trial_offered": store.offersTrial])
            }
            // Products may have failed to load at launch (offline) — retry here.
            .task { if store.products.isEmpty { await store.loadProducts() } }
            .storeErrorAlert(store)
        }
    }

    // MARK: - Pieces

    private var header: some View {
        VStack(spacing: 14) {
            Image(systemName: "bolt.badge.clock.fill")
                .font(.system(size: 44, weight: .medium))
                .foregroundStyle(Theme.gradient)
                .padding(22)
                .glassCard(cornerRadius: 26)
                .shadow(color: Theme.indigo.opacity(0.25), radius: 14, y: 6)
            HStack(spacing: 8) {
                Text("Wakeout")
                    .font(.largeTitle.weight(.bold))
                Text("Pro")
                    .font(.largeTitle.weight(.bold))
                    .foregroundStyle(Theme.gradient)
            }
            .multilineTextAlignment(.center)
            if let headline {
                Text(headline)
                    .font(.title3.weight(.semibold))
                    .multilineTextAlignment(.center)
            }
            // Keep this copy neutral: disparaging "subscription traps" directly
            // above a subscription we sell is an App Review / user-trust risk.
            Text(subcopy)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }

    /// Context line above the sub-copy; nil for the plain upgrade screen.
    private var headline: String? {
        switch context {
        case .general:    return nil
        case .onboarding: return L("Your first %d alarms are free", StoreManager.freeAlarmLimit)
        case .postAlarm:  return L("You did it. Keep the streak alive.")
        case .locked:     return store.hasEverBeenPro
                                ? L("Welcome back")
                                : L("Your free alarms are used up")
        }
    }

    private var subcopy: String {
        let trial = store.trialDays
        switch context {
        case .general:
            return trial != nil
                ? L("Try everything free for %d days. Cancel anytime.", trial!)
                : L("Own your mornings. Go yearly and save, or pay monthly.")
        case .onboarding:
            return trial != nil
                ? L("Set it, do the pushups, feel it work. Start a %d-day free trial now for unlimited alarms — or use your free alarms first.", trial!)
                : L("Set it, do the pushups, feel it work. Unlock unlimited alarms whenever you’re ready.")
        case .postAlarm:
            return trial != nil
                ? L("That was your last free alarm. Start a %d-day free trial to keep waking up like this — cancel anytime.", trial!)
                : L("That was your last free alarm. Go Pro to keep waking up like this.")
        case .locked:
            if store.hasEverBeenPro {
                return L("Your Pro plan has ended. Pick a plan to switch your alarms back on.")
            }
            return trial != nil
                ? L("No alarm will ring until you choose a plan. Start a %d-day free trial — you won’t be charged if you cancel before it ends.", trial!)
                : L("No alarm will ring until you choose a plan. Go yearly and save, or pay monthly.")
        }
    }

    private var featureList: some View {
        VStack(alignment: .leading, spacing: 14) {
            FeatureRow(icon: "alarm.waves.left.and.right.fill", title: L("Unlimited alarms"),
                       subtitle: L("As many wake-up alarms as you need, every sound unlocked."))
            FeatureRow(icon: "globe", title: L("8 languages"),
                       subtitle: L("English, Spanish, French, German, Portuguese, Chinese, Japanese, and Hindi."))
            FeatureRow(orb: true, title: L("AI Coach feedback"),
                       subtitle: L("Your pushups analyzed after every alarm — depth, tempo, balance."))
            FeatureRow(icon: "chart.bar.xaxis", title: L("Full stats & streaks"),
                       subtitle: L("Pushups and form quality over time, streaks, calendar."))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var planCards: some View {
        VStack(spacing: 12) {
            PlanCard(
                title: L("Yearly"),
                price: (store.yearly?.displayPrice ?? "—") + L(" / yr"),
                caption: yearlyCaption,
                badge: yearlyBadge,
                isSelected: selected == .yearly
            ) { selected = .yearly }

            PlanCard(
                title: L("Monthly"),
                price: (store.monthly?.displayPrice ?? "—") + L(" / mo"),
                caption: L("Billed monthly · cancel anytime"),
                badge: nil,
                isSelected: selected == .monthly
            ) { selected = .monthly }

            // Only offered once StoreKit has it (it can be pulled from sale
            // in App Store Connect without an app update).
            if let lifetime = store.lifetime {
                PlanCard(
                    title: L("Lifetime"),
                    price: lifetime.displayPrice + L(" once"),
                    caption: L("Pay once · yours forever · no subscription"),
                    badge: L("ONE-TIME"),
                    isSelected: selected == .lifetime
                ) { selected = .lifetime }
            }
        }
    }

    /// "$2.50 / mo · billed yearly" — the yearly price spread over 12 months,
    /// formatted in the storefront's own currency.
    private var yearlyCaption: String {
        guard let yearly = store.yearly else { return L("Auto-renews · cancel anytime") }
        let perMonth = (yearly.price / 12).formatted(yearly.priceFormatStyle)
        if let days = store.trialDays {
            return L("%d days free, then %@ / mo · billed yearly", days, perMonth)
        }
        return L("%@ / mo · billed yearly", perMonth)
    }

    /// "SAVE 50%" — yearly vs. twelve months of the monthly plan. Falls back
    /// to "BEST VALUE" until both prices are known (or if there's no saving).
    private var yearlyBadge: String {
        if store.offersTrial { return L("FREE TRIAL") }
        guard let yearly = store.yearly, let monthly = store.monthly,
              monthly.price > 0 else { return L("BEST VALUE") }
        let ratio = NSDecimalNumber(decimal: yearly.price / (monthly.price * 12)).doubleValue
        let percent = Int(((1 - ratio) * 100).rounded())
        return percent > 0 ? L("SAVE %d%%", percent) : L("BEST VALUE")
    }

    private var ctaButton: some View {
        Button {
            Task { await buySelected() }
        } label: {
            HStack {
                if isPurchasing { ProgressView().tint(.white) }
                Text(isPurchasing ? L("Processing…") : ctaTitle)
            }
        }
        .buttonStyle(PrimaryButtonStyle())
        .disabled(isPurchasing || selectedProduct == nil)
        .opacity(selectedProduct == nil ? 0.5 : 1)
    }

    private var restoreAndLegal: some View {
        VStack(spacing: 12) {
            // The trial's terms, spelled out above the fold of the legal
            // text: App Review 3.1.2 wants the price after the trial and
            // the renewal clearly stated next to the trial CTA.
            if selected == .yearly, let days = store.trialDays, let yearly = store.yearly {
                Text(L("Free for %d days, then %@ / year. Cancel anytime before the trial ends and you won’t be charged.", days, yearly.displayPrice))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            Button(L("Restore Purchases")) {
                Task { await store.restore() }
            }
            .font(.subheadline)

            Text(selected == .lifetime
                 ? L("One-time purchase, charged to your Apple ID. No subscription, no renewals.")
                 : L("Subscriptions auto-renew at the price shown unless cancelled at least 24 hours before the end of the period. Manage or cancel anytime in Settings. Payment is charged to your Apple ID."))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            HStack(spacing: 16) {
                NavigationLink(L("Terms")) { TermsView() }
                NavigationLink(L("Privacy")) { PrivacyPolicyView() }
            }
            .font(.caption2)
        }
    }

    // MARK: - Purchase

    private var selectedProduct: Product? {
        switch selected {
        case .yearly:   return store.yearly
        case .monthly:  return store.monthly
        case .lifetime: return store.lifetime
        }
    }

    private var ctaTitle: String {
        switch selected {
        case .yearly:
            if let days = store.trialDays { return L("Start %d-Day Free Trial", days) }
            return L("Unlock Yearly")
        case .monthly:  return L("Unlock Monthly")
        case .lifetime: return L("Unlock Lifetime")
        }
    }

    private func buySelected() async {
        guard let product = selectedProduct else {
            store.lastError = L("Store isn’t ready yet. Please try again in a moment.")
            return
        }
        isPurchasing = true
        defer { isPurchasing = false }
        await store.purchase(product)
    }
}

// MARK: - Subviews

private struct FeatureRow: View {
    var icon: String = ""
    /// Show the AI Coach's energy orb instead of a symbol chip.
    var orb: Bool = false
    let title: String
    let subtitle: String

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            if orb {
                EnergyOrbView(size: 24)
                    .frame(width: 34, height: 34)
            } else {
                IconChip(systemName: icon, size: 34)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }
}

private struct PlanCard: View {
    let title: String
    let price: String
    let caption: String
    let badge: String?
    let isSelected: Bool
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 14) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(isSelected ? Theme.accent : Color.secondary)
                VStack(alignment: .leading, spacing: 3) {
                    // Title + badge side by side when there's room; on
                    // narrow screens (Display Zoom) the badge drops onto
                    // its own line instead of being truncated to "BEST V…".
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            Text(title).font(.headline)
                            badgeView
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(title).font(.headline)
                            badgeView
                        }
                    }
                    Text(caption).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Text(price)
                    .font(.title3.weight(.bold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding()
            .background(.ultraThinMaterial,
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(isSelected ? AnyShapeStyle(Theme.gradient)
                                             : AnyShapeStyle(Theme.edge),
                                  lineWidth: isSelected ? 2 : 1)
            )
            .shadow(color: Theme.indigo.opacity(isSelected ? 0.22 : 0),
                    radius: 10, y: 4)
        }
        .buttonStyle(.plain)
        .animation(.easeOut(duration: 0.18), value: isSelected)
    }

    /// The "SAVE 50%" capsule. `fixedSize` guarantees the text is never
    /// squeezed or truncated — if it can't fit beside the title,
    /// `ViewThatFits` above moves it to the next line instead.
    @ViewBuilder
    private var badgeView: some View {
        if let badge {
            Text(badge)
                .font(.caption2.weight(.bold))
                .tracking(0.8)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(Theme.gradient, in: Capsule())
                .foregroundStyle(.white)
        }
    }
}

#Preview {
    PaywallView(context: .postAlarm)
        .environmentObject(StoreManager.shared)
}
