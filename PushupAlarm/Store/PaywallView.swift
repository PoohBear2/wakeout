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
    /// A free user tried to add a second wake-up alarm.
    case secondAlarm

    var id: String { rawValue }

    /// High-intent moments get the exit-intent confirmation on close.
    var exitIntentEligible: Bool {
        switch self {
        case .onboarding, .postAlarm, .locked: return true
        case .general, .secondAlarm:           return false
        }
    }
}

/// The paywall (Milestone 6, trial + contexts in Milestone 13, conversion
/// pass in Milestone 14).
///
/// Leads with the **yearly** subscription as the hero — the **intro price**
/// ($17.99/yr) with a live countdown while the onboarding offer window is
/// open, the **standard price** ($29.99/yr) after — with its **7-day free
/// trial** when StoreKit says the user is eligible; the **monthly** plan
/// ($2.99/mo) as the low-commitment option. A lapsed subscriber with a
/// StoreKit **win-back offer** sees that instead.
///
/// Blocks, top to bottom (each togglable from `RemoteConfig`):
/// header → outcome-led feature list → social proof (real reviews only) →
/// plan cards → trial timeline → CTA → legal. Closing a high-intent paywall
/// asks once ("Leave without your trial?").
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
    /// Ticks once a second while the intro-price countdown is on screen so
    /// the timer, and the switch to the standard price at expiry, render.
    @State private var now = Date()
    private let clock = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    header
                    if let offer = store.winBackOffer { winBackBanner(offer) }
                    featureList
                    if config.paywallShowSocialProof { socialProof }
                    planCards
                    if config.paywallShowTimeline, selected == .yearly, store.trialDays != nil {
                        trialTimeline
                    }
                    ctaButton
                    restoreAndLegal
                }
                .padding(24)
            }
            .background(AppBackdrop())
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
            .onReceive(clock) { now = $0 }
            // Don't replay an error from an earlier screen the moment we open.
            .onAppear {
                store.lastError = nil
                if context == .onboarding { store.startOnboardingOfferIfNeeded() }
                // Someone who has said no to yearly a couple of times gets
                // the low-commitment plan pre-selected.
                // …except while the intro price is live: the discounted
                // yearly is the better deal and should stay the hero.
                if store.paywallDismissals >= config.dismissalsBeforeMonthlyDefault,
                   config.dismissalsBeforeMonthlyDefault > 0,
                   !store.onboardingOfferActive {
                    selected = .monthly
                }
                if store.winBackOffer != nil { Analytics.log(.winBackShown) }
                Analytics.log(.paywallSeen, ["context": context.rawValue,
                                             "trial_offered": store.offersTrial,
                                             "intro_price": store.onboardingOfferActive,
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

    private func closeTapped() {
        if config.exitIntentEnabled, context.exitIntentEligible, !store.isPro,
           store.yearly != nil {
            Analytics.log(.exitIntentShown, ["context": context.rawValue])
            showingExitIntent = true
        } else {
            closeForReal()
        }
    }

    private func closeForReal() {
        store.notePaywallDismissed()
        Analytics.log(.paywallDismissed, ["context": context.rawValue,
                                          "dismissals": store.paywallDismissals])
        dismiss()
    }

    private var exitIntentTitle: String {
        if store.onboardingOfferActive { return L("Leave without the intro price?") }
        if store.trialDays != nil { return L("Leave without your free trial?") }
        return L("Leave without Pro?")
    }

    private var exitIntentMessage: String {
        var lines: [String] = []
        if store.onboardingOfferActive, let intro = store.yearlyIntro, let std = store.yearlyStandard {
            lines.append(L("%@ / yr instead of %@ — gone in %@.", intro.displayPrice, std.displayPrice, countdownText))
        }
        switch context {
        case .onboarding:
            lines.append(L("You can still use your %d free alarms first.", StoreManager.freeAlarmLimit))
        case .postAlarm, .locked:
            lines.append(L("No alarm will ring until you pick a plan."))
        default: break
        }
        return lines.joined(separator: "\n")
    }

    private var exitIntentCTA: String {
        if let d = store.trialDays { return L("Start %d-day free trial", d) }
        return L("Unlock Yearly")
    }

    // MARK: - Header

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
            Text(headline)
                .font(.title3.weight(.semibold))
                .multilineTextAlignment(.center)
            // Keep this copy neutral: disparaging "subscription traps" directly
            // above a subscription we sell is an App Review / user-trust risk.
            Text(subcopy)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if store.onboardingOfferActive { introPricePill }
        }
    }

    /// Outcome first. The quiz goal, when known, makes it personal.
    private var headline: String {
        switch context {
        case .general:
            return OnboardingQuiz.goal?.paywallHeadline ?? L("Own your mornings")
        case .onboarding:
            return OnboardingQuiz.goal?.paywallHeadline ?? L("Your plan is ready")
        case .postAlarm:  return L("You did it. Keep the streak alive.")
        case .locked:     return store.hasEverBeenPro
                                ? L("Welcome back")
                                : L("Your free alarms are used up")
        case .secondAlarm: return L("Add a second alarm")
        }
    }

    private var subcopy: String {
        let trial = store.trialDays
        switch context {
        case .general:
            return trial != nil
                ? L("Try everything free for %d days. Cancel anytime.", trial!)
                : L("Go yearly and save, or pay monthly.")
        case .onboarding:
            if let wake = OnboardingQuiz.wakeTimeText {
                return trial != nil
                    ? L("Wakeout will get you up at %@, every day. Start a %d-day free trial now — or use your %d free alarms first.", wake, trial!, StoreManager.freeAlarmLimit)
                    : L("Wakeout will get you up at %@, every day. Unlock unlimited alarms whenever you’re ready.", wake)
            }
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
        case .secondAlarm:
            return L("Free includes one wake-up alarm at a time. Pro lets you set as many as you need — weekdays, weekends, naps.")
        }
    }

    /// "Intro price · ends in 14:32" — the window is real (see
    /// `StoreManager.onboardingOfferActive`); the countdown just shows it.
    private var introPricePill: some View {
        HStack(spacing: 6) {
            Image(systemName: "timer")
            Text(L("Intro price ends in %@", countdownText))
                .monospacedDigit()
        }
        .font(.caption.weight(.bold))
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(Color.orange.opacity(0.16), in: Capsule())
        .foregroundStyle(.orange)
        .accessibilityLabel(L("Intro price ends in %@", countdownText))
    }

    private var countdownText: String {
        guard let ends = store.onboardingOfferExpiresAt else { return "0:00" }
        let s = max(0, Int(ends.timeIntervalSince(now)))
        return String(format: "%d:%02d", s / 60, s % 60)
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

    /// Outcomes, not inventory: "unlimited alarms" is the reason people pay,
    /// so it leads and is framed as what it does for them.
    private var featureList: some View {
        VStack(alignment: .leading, spacing: 14) {
            if config.paywallOutcomeFeatures {
                FeatureRow(icon: "alarm.waves.left.and.right.fill", title: L("Never oversleep again"),
                           subtitle: L("Unlimited alarms, every sound — it won’t stop until you’re up."))
                FeatureRow(icon: "figure.strengthtraining.traditional", title: L("Wake up actually awake"),
                           subtitle: L("Pushups counted by the camera — no snooze, no fake-outs."))
                FeatureRow(orb: true, title: L("Get stronger every morning"),
                           subtitle: L("AI Coach grades depth, tempo and balance after every alarm."))
                FeatureRow(icon: "chart.bar.xaxis", title: L("Watch the streak grow"),
                           subtitle: L("Stats, calendar and form quality over time. 8 languages."))
            } else {
                FeatureRow(icon: "alarm.waves.left.and.right.fill", title: L("Unlimited alarms"),
                           subtitle: L("As many wake-up alarms as you need, every sound unlocked."))
                FeatureRow(icon: "globe", title: L("8 languages"),
                           subtitle: L("English, Spanish, French, German, Portuguese, Chinese, Japanese, and Hindi."))
                FeatureRow(orb: true, title: L("AI Coach feedback"),
                           subtitle: L("Your pushups analyzed after every alarm — depth, tempo, balance."))
                FeatureRow(icon: "chart.bar.xaxis", title: L("Full stats & streaks"),
                           subtitle: L("Pushups and form quality over time, streaks, calendar."))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Social proof

    /// Rendered only when remote config carries REAL reviews. Nothing is
    /// shown by default — an empty block beats an invented one.
    @ViewBuilder
    private var socialProof: some View {
        if !config.testimonials.isEmpty || !config.socialProofHeadline.isEmpty {
            VStack(spacing: 12) {
                if !config.socialProofHeadline.isEmpty {
                    Text(config.socialProofHeadline)
                        .font(.subheadline.weight(.semibold))
                        .multilineTextAlignment(.center)
                }
                ForEach(config.testimonials, id: \.self) { t in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 2) {
                            ForEach(0..<max(1, min(5, t.stars)), id: \.self) { _ in
                                Image(systemName: "star.fill")
                            }
                        }
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        Text("“" + t.quote + "”")
                            .font(.subheadline)
                        Text("— " + t.author)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassCard(cornerRadius: 16)
                }
            }
        }
    }

    // MARK: - Plans

    private var planCards: some View {
        VStack(spacing: 12) {
            PlanCard(
                title: L("Yearly"),
                price: (store.yearly?.displayPrice ?? "—") + L(" / yr"),
                strikePrice: store.onboardingOfferActive ? store.yearlyStandard.map { $0.displayPrice + L(" / yr") } : nil,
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

            if let introSavingsLine {
                Text(introSavingsLine)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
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

    /// "$1.50 / mo · billed yearly" — the yearly price spread over 12 months,
    /// formatted in the storefront's own currency.
    private var yearlyCaption: String {
        guard let yearly = store.yearly else { return L("Auto-renews · cancel anytime") }
        let perMonth = (yearly.price / 12).formatted(yearly.priceFormatStyle)
        if let days = store.trialDays {
            return L("%d days free, then %@ / mo · billed yearly", days, perMonth)
        }
        return L("%@ / mo · billed yearly", perMonth)
    }

    /// "Locks in 50% off monthly" — shown under the cards while the intro
    /// price is live, so the monthly comparison isn't lost to the intro badge.
    private var introSavingsLine: String? {
        guard store.onboardingOfferActive,
              let pct = Self.percentOff(store.yearly?.price, versus: store.monthly.map { $0.price * 12 })
        else { return nil }
        return L("The intro price also locks in %d%% off vs. paying monthly.", pct)
    }

    /// Every number here is computed from the LIVE StoreKit prices, never
    /// typed in: "INTRO · 40% OFF" (intro vs. standard yearly) while the
    /// window is open, "SAVE 50%" (yearly vs. twelve months of monthly)
    /// otherwise, "BEST VALUE" until the prices needed are known.
    private var yearlyBadge: String {
        if store.onboardingOfferActive {
            if let pct = Self.percentOff(store.yearlyIntro?.price, versus: store.yearlyStandard?.price) {
                return L("INTRO · %d%% OFF", pct)
            }
            return L("INTRO PRICE")
        }
        if let pct = Self.percentOff(store.yearly?.price, versus: store.monthly.map { $0.price * 12 }) {
            return L("SAVE %d%%", pct)
        }
        return store.offersTrial ? L("FREE TRIAL") : L("BEST VALUE")
    }

    /// Whole-percent discount of `price` against `reference`; nil unless
    /// both are known and it's a real saving.
    private static func percentOff(_ price: Decimal?, versus reference: Decimal?) -> Int? {
        guard let price, let reference, reference > 0, price < reference else { return nil }
        let ratio = NSDecimalNumber(decimal: price / reference).doubleValue
        let pct = Int(((1 - ratio) * 100).rounded())
        return pct > 0 ? pct : nil
    }

    // MARK: - Trial timeline

    /// What happens when — the single most-cited reason trial-averse users
    /// give for not tapping "Start free trial" is not knowing when the
    /// charge lands. The reminder day matches `StoreManager`'s local
    /// notification (two days before conversion).
    private var trialTimeline: some View {
        let days = store.trialDays ?? 7
        let price = store.yearly?.displayPrice ?? "—"
        return VStack(alignment: .leading, spacing: 0) {
            TimelineRow(icon: "lock.open.fill", day: L("Today"),
                        text: L("Full access to everything. No charge."), first: true)
            TimelineRow(icon: "bell.fill", day: L("Day %d", max(1, days - 2)),
                        text: L("We remind you the trial is ending."))
            TimelineRow(icon: "creditcard.fill", day: L("Day %d", days),
                        text: L("%@ / year, unless you cancelled.", price), last: true)
        }
        .padding(16)
        .glassCard(cornerRadius: 18)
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
            if selected == .yearly, store.onboardingOfferActive, let std = store.yearlyStandard {
                Text(L("Intro price locked in for as long as you stay subscribed. After the offer ends, new subscriptions are %@ / year.", std.displayPrice))
                    .font(.caption2)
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
            if let days = store.trialDays { return L("Start %d-Day Free Trial", days) }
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
        let winBack = (selected == .yearly && product.id == store.yearlyStandard?.id) ? store.winBackOffer : nil
        await store.purchase(product, winBack: winBack)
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

private struct TimelineRow: View {
    let icon: String
    let day: String
    let text: String
    var first = false
    var last = false

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 0) {
                Rectangle().fill(first ? Color.clear : Theme.accent.opacity(0.35))
                    .frame(width: 2, height: 8)
                IconChip(systemName: icon, size: 30)
                Rectangle().fill(last ? Color.clear : Theme.accent.opacity(0.35))
                    .frame(width: 2)
                    .frame(minHeight: 10)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(day).font(.subheadline.weight(.bold))
                Text(text).font(.subheadline).foregroundStyle(.secondary)
            }
            .padding(.top, 10)
            .padding(.bottom, last ? 0 : 14)
            Spacer(minLength: 0)
        }
    }
}

private struct PlanCard: View {
    let title: String
    let price: String
    /// The regular price, shown struck through above the live price when
    /// the intro price is on.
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
