import SwiftUI
import StoreKit

/// Where the paywall was opened from. Each moment gets its own headline
/// and sub-copy — someone who tapped a locked sound wants to hear about
/// sounds — and the context is logged with every `paywall_seen` so the
/// funnel shows WHICH moment pays.
enum PaywallContext: String, Identifiable {
    /// The crown, Settings ▸ See Pro.
    case general
    /// The closing screen of onboarding.
    case onboarding
    /// One of the rare offers after a beaten alarm.
    case postAlarm
    /// LEGACY hard-lock model only: the free alarms are spent.
    case locked
    /// A free user tried to add a second alarm.
    case secondAlarm
    /// A Pro exercise (picker, catalog, or out of free tries).
    case exercise
    /// A Pro sound, or importing a song.
    case sound
    /// A coach review past the free ones.
    case coach
    /// The detailed half of Stats.
    case stats
    case wakeCheck
    case bedtime

    var id: String { rawValue }

    /// Kept for analytics continuity; the exit-intent dialog is retired.
    var exitIntentEligible: Bool {
        self == .onboarding || self == .postAlarm || self == .locked
    }
}

/// The paywall (Milestone 6, trial + contexts in Milestone 13, conversion
/// pass in Milestone 14).
///
/// Leads with the **yearly** subscription ($17.99/yr) as the hero; the
/// **monthly** plan ($3.99/mo) as the low-commitment option. No free trial —
/// Basic is free forever. A lapsed subscriber with a StoreKit
/// **win-back offer** sees that instead.
///
/// While `RemoteConfig.launchPriceEndsAt` is in the future the header
/// carries a "Launch price — goes up on <date>" pill: ONE product, one
/// price, and the deadline is a price increase scheduled in App Store
/// Connect (existing subscribers keep their price), so nothing here is
/// a fake countdown.
///
/// Blocks, top to bottom: header → outcome-led feature list (ending with
/// what Basic already includes) → plan cards → CTA → (onboarding only)
/// "Continue with Basic" → legal. The X closes it, always, first tap.
///
/// Prices come from StoreKit (`displayPrice`); a dash is shown until products
/// have loaded. The yearly card's "SAVE n%" badge and per-month breakdown are
/// computed from the live prices, so they stay right in every storefront and
/// after any price change in App Store Connect.
///
/// App Review (3.1.2): the amount actually billed ("$17.99 / yr") is the most
/// prominent price on each card; the per-month equivalent is secondary.
struct PaywallView: View {
    var context: PaywallContext = .general

    @EnvironmentObject private var store: StoreManager
    @EnvironmentObject private var config: RemoteConfig
    @Environment(\.dismiss) private var dismiss

    private enum Plan { case yearly, monthly }
    @State private var selected: Plan = .yearly
    @State private var isPurchasing = false
    @State private var showingExitIntent = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    header
                    if let offer = store.winBackOffer { winBackBanner(offer) }
                    featureList
                    planCards
                    ctaButton
                    if context == .onboarding { freeFirstButton }
                    restoreAndLegal
                }
                .padding(24)
            }
            .background(SeasonalBackdrop(subtle: true))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { closeTapped() } label: {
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
                // Someone who has said no to yearly a couple of times gets
                // the low-commitment plan pre-selected.
                if store.paywallDismissals >= config.dismissalsBeforeMonthlyDefault,
                   config.dismissalsBeforeMonthlyDefault > 0 {
                    selected = .monthly
                }
                if store.winBackOffer != nil { Analytics.log(.winBackShown) }
                Analytics.log(.paywallSeen, ["context": context.rawValue,
                                             "launch_price": config.launchPriceActive,
                                             "dismissals": store.paywallDismissals])
            }
            // Products may have failed to load at launch (offline) — retry here.
            .task { if store.products.isEmpty { await store.loadProducts() } }
            .storeErrorAlert(store)
            .confirmationDialog(exitIntentTitle, isPresented: $showingExitIntent, titleVisibility: .visible) {
                Button(exitIntentCTA) {
                    Analytics.log(.exitIntentAccepted, ["context": context.rawValue])
                    selected = .yearly
                    Task { await buySelected() }
                }
                Button(L("Maybe later"), role: .cancel) { closeForReal() }
            } message: {
                Text(exitIntentMessage)
            }
        }
    }

    // MARK: - Close / exit intent

    /// X closes the paywall. Period. The "Leave without Pro?" exit-intent
    /// dialog is retired (M15): a close is a close — no second ask.
    private func closeTapped() {
        closeForReal()
    }

    private func closeForReal(reason: String = "close") {
        store.notePaywallDismissed()
        Analytics.log(.paywallDismissed, ["context": context.rawValue,
                                          "reason": reason,
                                          "dismissals": store.paywallDismissals])
        dismiss()
    }

    private var exitIntentTitle: String {
        if config.launchPriceActive { return L("Leave without the launch price?") }
        return L("Leave without Pro?")
    }

    private var exitIntentMessage: String {
        var lines: [String] = []
        if let line = launchPriceLine { lines.append(line) }
        if context == .locked { lines.append(L("Alarms off until you pick a plan.")) }
        return lines.joined(separator: "\n")
    }

    private var exitIntentCTA: String {
        if config.launchPriceActive, let yearly = store.yearly { return L("Lock in %@ / yr", yearly.displayPrice) }
        return L("Unlock Yearly")
    }

    // MARK: - Header

    private var header: some View {
        VStack(spacing: 14) {
            // The catalog, looping: what Pro is, at a glance.
            HStack(spacing: -10) {
                ForEach([Exercise.jumpingJack, .plank, .burpee], id: \.self) { e in
                    ExerciseBadge(exercise: e, size: 62)
                        .rotationEffect(.degrees(e == .jumpingJack ? -8 : e == .burpee ? 8 : 0))
                        .offset(y: e == .plank ? -8 : 0)
                }
            }
            .padding(.top, 6)
            HStack(spacing: 8) {
                Text("Wakeout")
                    .font(.largeTitle.weight(.bold))
                Text("Pro")
                    .font(.largeTitle.weight(.bold))
                    .foregroundStyle(Theme.gradient)
            }
            .multilineTextAlignment(.center)
            Text(headline)
                .font(.title3.weight(.semibold))
                .multilineTextAlignment(.center)
            // Keep this copy neutral: disparaging "subscription traps" directly
            // above a subscription we sell is an App Review / user-trust risk.
            Text(subcopy)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if config.launchPriceActive { launchPricePill }
        }
    }

    // MARK: - Launch price

    /// "Launch price · goes up to $29.99 on Dec 1" — real (see
    /// `RemoteConfig.launchPriceEndsAt`); nothing here counts down.
    private var launchPricePill: some View {
        HStack(spacing: 6) {
            Image(systemName: "tag.fill")
            Text(launchPriceLine ?? "")
        }
        .font(.caption.weight(.bold))
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(Color.orange.opacity(0.16), in: Capsule())
        .foregroundStyle(.orange)
        .multilineTextAlignment(.center)
    }

    private var launchPriceLine: String? {
        guard config.launchPriceActive, let ends = config.launchPriceEndsAt else { return nil }
        let day = ends.formatted(.dateTime.month(.abbreviated).day())
        if config.launchPriceNext.isEmpty {
            return L("Launch price — goes up after %@", day)
        }
        return L("Launch price — goes up to %@ / yr after %@", config.launchPriceNext, day)
    }

    /// Outcome first, and about what the user just reached for.
    private var headline: String {
        switch context {
        case .general:
            return OnboardingQuiz.goal?.paywallHeadline ?? L("Own your mornings")
        case .onboarding:
            if config.launchPriceActive, config.launchPriceOffPercent > 0 {
                return L("Your plan is ready — lock in %d%% off", config.launchPriceOffPercent)
            }
            return OnboardingQuiz.goal?.paywallHeadline ?? L("Your plan is ready")
        case .postAlarm:   return L("You're on a roll. Make it stick.")
        case .locked:      return store.hasEverBeenPro ? L("Welcome back") : L("Your free alarms are used up")
        case .secondAlarm: return L("Add another alarm")
        case .exercise:    return L("Unlock every exercise")
        case .sound:       return L("Wake up to any sound")
        case .coach:       return L("Your coach, every session")
        case .stats:       return L("See the whole picture")
        case .wakeCheck:   return L("Make sure you stay up")
        case .bedtime:     return L("Wind down, wake up better")
        }
    }

    private var subcopy: String {
        switch context {
        case .general:
            return L("Go yearly and save, or pay monthly. Cancel anytime.")
        case .onboarding:
            if let wake = OnboardingQuiz.wakeTimeText {
                return L("Wakeout will get you up at %@. Go Pro for every exercise and sound, or keep Basic. It's free forever.", wake)
            }
            return L("Go Pro for every exercise and sound, or keep Basic. It's free forever.")
        case .postAlarm:
            return L("Pro keeps mornings fresh: new exercises, new sounds, and your coach after every one.")
        case .locked:
            if store.hasEverBeenPro {
                return L("Your Pro plan has ended. Pick a plan to switch your alarms back on.")
            }
            return L("No alarm will ring until you choose a plan. Go yearly and save, or pay monthly.")
        case .secondAlarm:
            return L("Basic includes one alarm. Pro lets you set as many as you need: weekdays, weekends, naps.")
        case .exercise:
            return L("Jumping jacks, planks, sit-ups, lunges, high knees, burpees, or a surprise every morning.")
        case .sound:
            return L("100+ sounds, from birdsong to air-raid sirens. Or bring your own song.")
        case .coach:
            return L("One clear tip after every workout, with your history, so each morning is a little better.")
        case .stats:
            return L("Your 14-day trend and a calendar of every morning you showed up.")
        case .wakeCheck:
            return L("Wakeout asks “Still up?” a few minutes later. No answer, and the alarm rings again.")
        case .bedtime:
            return L("A calm alarm at night: a few easy reps, then lights out.")
        }
    }

    // MARK: - Win-back

    private func winBackBanner(_ offer: Product.SubscriptionOffer) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "gift.fill").foregroundStyle(Theme.gradient)
            VStack(alignment: .leading, spacing: 2) {
                Text(L("Welcome-back offer")).font(.headline)
                Text(L("%@ for your first year back, then the regular price.", offer.displayPrice))
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: 16)
    }

    // MARK: - Features

    /// Outcomes, not inventory — and what Basic already gives, so the
    /// choice is honest: Pro is more, not the only way to use the app.
    private var featureList: some View {
        VStack(alignment: .leading, spacing: 14) {
            FeatureRow(emoji: "🤸", title: L("Never the same morning twice"),
                       subtitle: L("All 8 camera-counted exercises, plus Surprise me."))
            FeatureRow(emoji: "🎵", title: L("Wake up to anything"),
                       subtitle: L("100+ sounds for every season, or your own songs."))
            FeatureRow(orb: true, title: L("Get better every day"),
                       subtitle: L("Your coach reviews every session, with history."))
            FeatureRow(emoji: "👀", title: L("Actually stay up"),
                       subtitle: L("Wake-up check, more alarms, bedtime wind-down, full stats."))
            if context != .locked {
                Text(L("Basic stays free: one alarm, push-ups and squats, the classic sounds."))
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Plans

    private var planCards: some View {
        VStack(spacing: 12) {
            PlanCard(
                title: L("Yearly"),
                price: (store.yearly?.displayPrice ?? "—") + L(" / yr"),
                strikePrice: config.launchPriceActive && !config.launchPriceNext.isEmpty
                    ? config.launchPriceNext + L(" / yr") : nil,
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

            if let line = launchSavingsLine {
                Text(line)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
            }
            if !config.urgencyLine.isEmpty {
                Text(config.urgencyLine)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
            }
        }
    }

    /// "Launch price: $17.99 instead of $29.99 — ends Dec 1" under the cards.
    private var launchSavingsLine: String? {
        guard config.launchPriceActive, let ends = config.launchPriceEndsAt,
              let yearly = store.yearly, !config.launchPriceNext.isEmpty else { return nil }
        return L("Launch price: %@ instead of %@ / yr — ends %@", yearly.displayPrice, config.launchPriceNext,
                 ends.formatted(.dateTime.month(.abbreviated).day()))
    }

    /// "$1.50 / mo · billed yearly" — the yearly price spread over 12 months,
    /// formatted in the storefront's own currency.
    private var yearlyCaption: String {
        guard let yearly = store.yearly else { return L("Auto-renews · cancel anytime") }
        let perMonth = (yearly.price / 12).formatted(yearly.priceFormatStyle)
        return L("%@ / mo · billed yearly", perMonth)
    }

    /// "LAUNCH · 40% OFF" while the launch price is on (the percent comes
    /// from remote config and matches the price increase scheduled in App
    /// Store Connect); otherwise "SAVE 50%" computed from the LIVE StoreKit
    /// prices (yearly vs. twelve months of monthly), or "BEST VALUE" until
    /// the prices needed are known.
    private var yearlyBadge: String {
        if config.launchPriceActive, config.launchPriceOffPercent > 0 {
            return L("LAUNCH · %d%% OFF", config.launchPriceOffPercent)
        }
        if let pct = Self.percentOff(store.yearly?.price, versus: store.monthly.map { $0.price * 12 }) {
            return L("SAVE %d%%", pct)
        }
        return L("BEST VALUE")
    }

    /// Whole-percent discount of `price` against `reference`; nil unless
    /// both are known and it's a real saving.
    private static func percentOff(_ price: Decimal?, versus reference: Decimal?) -> Int? {
        guard let price, let reference, reference > 0, price < reference else { return nil }
        let ratio = NSDecimalNumber(decimal: price / reference).doubleValue
        let pct = Int(((1 - ratio) * 100).rounded())
        return pct > 0 ? pct : nil
    }

    // MARK: - CTA / legal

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

    /// Onboarding only: the explicit "not now" — an honest decline that is
    /// measured (`reason: free_first`) instead of a hunt for the X.
    private var freeFirstButton: some View {
        Button {
            closeForReal(reason: "free_first")
        } label: {
            Text(L("Continue with Basic (free)"))
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
    }

    private var restoreAndLegal: some View {
        VStack(spacing: 12) {
            if selected == .yearly, config.launchPriceActive {
                Text(L("Subscribe now and your price stays the same for as long as you keep the subscription."))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            Button(L("Restore Purchases")) {
                Task { await store.restore() }
            }
            .font(.subheadline)

            Text(L("Subscriptions auto-renew at the price shown unless cancelled at least 24 hours before the end of the period. Manage or cancel anytime in Settings. Payment is charged to your Apple ID."))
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
        }
    }

    private var ctaTitle: String {
        switch selected {
        case .yearly:
            if store.winBackOffer != nil { return L("Claim Welcome-Back Offer") }
            if config.launchPriceActive, let yearly = store.yearly {
                return L("Lock in %@ / yr", yearly.displayPrice)
            }
            return L("Unlock Yearly")
        case .monthly:  return L("Unlock Monthly")
        }
    }

    private func buySelected() async {
        guard let product = selectedProduct else {
            store.lastError = L("Store isn’t ready yet. Please try again in a moment.")
            return
        }
        isPurchasing = true
        defer { isPurchasing = false }
        let winBack = selected == .yearly ? store.winBackOffer : nil
        await store.purchase(product, winBack: winBack)
    }
}

// MARK: - Subviews

private struct FeatureRow: View {
    var emoji: String = ""
    /// Show the AI Coach's energy orb instead of an emoji chip.
    var orb: Bool = false
    let title: String
    let subtitle: String

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            if orb {
                EnergyOrbView(size: 24)
                    .frame(width: 38, height: 38)
            } else {
                EmojiIcon(emoji: emoji, size: 38)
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
    /// The regular price, shown struck through above the live price while
    /// the launch price is on.
    var strikePrice: String? = nil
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
                VStack(alignment: .trailing, spacing: 1) {
                    if let strikePrice {
                        Text(strikePrice)
                            .font(.caption)
                            .strikethrough()
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Text(price)
                        .font(.title3.weight(.bold))
                        .monospacedDigit()
                        .lineLimit(1)
                }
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
        .environmentObject(RemoteConfig.shared)
}
