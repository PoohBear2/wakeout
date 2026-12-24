import SwiftUI
import StoreKit

/// Who is looking at the paywall. Each gets its own headline and sub-copy,
/// and the context is logged with every `paywall_seen`.
enum PaywallContext: String {
    /// Never had a plan: fresh out of onboarding (or an install from before
    /// the hard paywall that never bought one).
    case onboarding
    /// Had a plan and it ended (expired, refunded, cancelled).
    case lapsed
}

/// The paywall — a HARD one. Wakeout has no free tier: this screen sits
/// between onboarding and the app, and it is the whole screen
/// (`ContentView` shows it INSTEAD of the app while there is no
/// entitlement). There is no close button, no "maybe later" and nothing to
/// swipe away; the only ways off it are a purchase or a restore. It is not
/// presented from anywhere else.
///
/// Leads with the **yearly** subscription as the hero; the **monthly**
/// plan as the low-commitment option, and a **lifetime** one-time
/// purchase. The products carry no free trial. A lapsed subscriber with a
/// StoreKit **win-back offer** sees that instead.
///
/// SAVINGS are always on show, and always true: the Yearly and Lifetime
/// cards each carry a big `DiscountStamp` and a struck-through reference
/// price, both computed from the LIVE StoreKit prices — yearly against
/// twelve months of monthly, lifetime against five years of monthly. No
/// dates, no remote flags, nothing that can go stale or differ by country.
///
/// Blocks, top to bottom: header (personalised from the onboarding
/// answers) → outcome-led feature list → plan cards → CTA → Restore
/// Purchases, the auto-renewal terms, Terms and Privacy.
///
/// Prices come from StoreKit (`displayPrice`); a dash is shown until products
/// have loaded. The stamps and the per-month breakdown are computed from the
/// live prices, so they stay right in every storefront and after any price
/// change in App Store Connect.
///
/// App Review (3.1.2): the amount actually billed ("$39.99 / yr") is the most
/// prominent price on each card; the reference price and the per-month
/// equivalent are secondary.
///
/// Alarm safety: alarms are never gated (see `AlarmEngine`). Someone whose
/// plan lapsed still has their alarms ringing, so this screen offers them
/// the one piece of control they must keep — switching those alarms off.
struct PaywallView: View {
    var context: PaywallContext = .onboarding

    @EnvironmentObject private var store: StoreManager
    @EnvironmentObject private var config: RemoteConfig
    @EnvironmentObject private var alarms: AlarmStore
    @EnvironmentObject private var engine: AlarmEngine
    @AppStorage(AppSettings.bedtimeEnabled) private var bedtimeEnabled = false

    private enum Plan { case yearly, monthly, lifetime }
    @State private var selected: Plan = .yearly
    @State private var isPurchasing = false
    @State private var isLoadingProducts = false
    @State private var confirmingAlarmsOff = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    header
                    if let offer = store.winBackOffer { winBackBanner(offer) }
                    featureList
                    planCards
                    ctaButton
                    restoreAndLegal
                    alarmsStillRing
                }
                .padding(24)
                .readableColumn(Layout.narrowColumn)
            }
            .softScrollEdges(reaching: .bottom)
            .background(SeasonalBackdrop(subtle: true))
            .toolbar(.hidden, for: .navigationBar)
            // Don't replay an error from an earlier screen the moment we open.
            .onAppear {
                store.lastError = nil
                if store.winBackOffer != nil { Analytics.log(.winBackShown) }
                Analytics.log(.paywallSeen, ["context": context.rawValue,
                                             "goal": OnboardingQuiz.goal?.rawValue ?? "none"])
            }
            // Products may have failed to load at launch (offline) — retry here.
            .task { if store.products.isEmpty { await loadProducts() } }
            .storeErrorAlert(store)
        }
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
            if context == .onboarding, let hours = OnboardingPlan.saved?.snoozeHoursPerYear, hours > 0 {
                // Their own sum from onboarding (snoozes × 9 min × mornings).
                Text(L("About %d hours a year back from snooze.", hours))
                    .font(.subheadline.weight(.heavy))
                    .foregroundStyle(Theme.gradient)
                    .multilineTextAlignment(.center)
            }
        }
    }

    /// Built from what the user told onboarding: their goal.
    private var headline: String {
        switch context {
        case .onboarding: return OnboardingQuiz.goal?.paywallHeadline ?? L("Own your mornings")
        case .lapsed:     return L("Welcome back")
        }
    }

    /// …and the alarm they just put together.
    private var subcopy: String {
        switch context {
        case .onboarding:
            if let plan = OnboardingPlan.saved { return plan.readyLine }
            return L("Go yearly and save, or pay monthly. Cancel anytime.")
        case .lapsed:
            return L("Your plan has ended. Pick a plan to open Wakeout again.")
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

    /// Outcomes, not inventory.
    private var featureList: some View {
        VStack(alignment: .leading, spacing: 14) {
            FeatureRow(emoji: "🚫", title: L("No more snoozing"),
                       subtitle: L("Out of bed and moving before it stops."))
            FeatureRow(emoji: "🤸", title: L("Never the same morning twice"),
                       subtitle: L("8 exercises, 3 games, plus Surprise me."))
            FeatureRow(emoji: "🎵", title: L("Wake up to anything"),
                       subtitle: L("100+ sounds, or your own songs."))
            FeatureRow(orb: true, title: L("Get better every day"),
                       subtitle: L("Your coach reviews every session, with history."))
            FeatureRow(emoji: "👀", title: L("Actually stay up"),
                       subtitle: L("Wake-up check, more alarms, full stats."))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Plans

    private var planCards: some View {
        // Extra room between cards: the stamps overhang the top edge.
        VStack(spacing: 16) {
            if let line = savingsLine { savingsPill(line) }

            PlanCard(
                title: L("Yearly"),
                price: (store.yearly?.displayPrice ?? "—") + L(" / yr"),
                strikePrice: yearlyReference.map { $0 + L(" / yr") },
                caption: yearlyCaption,
                stamp: yearlyStamp,
                isSelected: selected == .yearly
            ) { selected = .yearly }

            PlanCard(
                title: L("Monthly"),
                price: (store.monthly?.displayPrice ?? "—") + L(" / mo"),
                caption: L("Billed monthly · cancel anytime"),
                stamp: nil,
                isSelected: selected == .monthly
            ) { selected = .monthly }

            // Only offered once StoreKit has it: taken off sale in App
            // Store Connect, the card goes without an app update.
            if let lifetime = store.lifetime {
                PlanCard(
                    title: L("Lifetime"),
                    price: lifetime.displayPrice,
                    strikePrice: lifetimeReference,
                    caption: lifetimeReference != nil
                        ? L("Pay once · vs 5 years of monthly")
                        : L("Pay once · yours forever"),
                    stamp: lifetimeStamp,
                    isSelected: selected == .lifetime
                ) { selected = .lifetime }
            }

            if !config.urgencyLine.isEmpty {
                Text(config.urgencyLine)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
            }
        }
    }

    // MARK: - Savings (always on, always from the live prices)

    /// How many months of the monthly plan Lifetime is measured against.
    private static let lifetimeMonths: Decimal = 60

    /// Whole percent yearly saves against twelve months of monthly.
    private var yearlyPercent: Int? {
        Self.percentOff(store.yearly?.price, versus: store.monthly.map { $0.price * 12 })
    }

    /// Whole percent lifetime saves against five years of monthly.
    private var lifetimePercent: Int? {
        Self.percentOff(store.lifetime?.price, versus: store.monthly.map { $0.price * Self.lifetimeMonths })
    }

    /// Twelve months of monthly ("$59.88") — what yearly is struck against.
    /// Nil unless yearly really is cheaper: a reference price with no
    /// saving behind it is a 3.1.1 / FTC problem.
    private var yearlyReference: String? {
        guard yearlyPercent != nil, let monthly = store.monthly else { return nil }
        return (monthly.price * 12).formatted(monthly.priceFormatStyle)
    }

    /// Five years of monthly ("$299.40") — what lifetime is struck against.
    private var lifetimeReference: String? {
        guard lifetimePercent != nil, let monthly = store.monthly else { return nil }
        return (monthly.price * Self.lifetimeMonths).formatted(monthly.priceFormatStyle)
    }

    /// The yearly card ALWAYS wears a stamp: the saving, or "BEST VALUE"
    /// until the prices needed are known.
    private var yearlyStamp: DiscountStamp.Content {
        yearlyPercent.map { .percent($0) } ?? .bestValue
    }

    private var lifetimeStamp: DiscountStamp.Content? {
        lifetimePercent.map { .percent($0) }
    }

    /// "Save 33% with Yearly" above the cards. Hidden only if the store
    /// ever says yearly is NOT cheaper.
    private var savingsLine: String? {
        guard store.yearly != nil, store.monthly != nil else {
            return L("Save with Yearly")               // prices still loading
        }
        return yearlyPercent.map { L("Save %d%% with Yearly", $0) }
    }

    private func savingsPill(_ line: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "tag.fill")
            Text(line)
        }
        .font(.headline.weight(.heavy))
        .foregroundStyle(.white)
        .multilineTextAlignment(.center)
        .padding(.horizontal, 14).padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(Theme.dealGradient, in: Capsule())
        .shadow(color: Theme.dealShadow.opacity(0.30), radius: 8, y: 4)
        .accessibilityElement(children: .combine)
    }

    /// "$3.33 / mo · billed yearly" — the yearly price spread over 12 months,
    /// formatted in the storefront's own currency.
    private var yearlyCaption: String {
        guard let yearly = store.yearly else { return L("Auto-renews · cancel anytime") }
        let perMonth = (yearly.price / 12).formatted(yearly.priceFormatStyle)
        return L("%@ / mo · billed yearly", perMonth)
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
        .disabled(isPurchasing || isLoadingProducts)
        .opacity(isLoadingProducts ? 0.5 : 1)
    }

    /// The price list is a network fetch; with no way past this screen, a
    /// failed one must be retryable from here (the CTA does it).
    private func loadProducts() async {
        guard !isLoadingProducts else { return }
        isLoadingProducts = true
        await store.loadProducts()
        isLoadingProducts = false
    }

    // MARK: - Alarms that still ring (lapsed plan)

    private var hasAlarmsOn: Bool {
        bedtimeEnabled || alarms.alarms.contains(where: \.isEnabled)
    }

    /// Alarms are never gated, so a lapsed subscriber's keep ringing. They
    /// can't reach the alarm list from here — this is their off switch.
    @ViewBuilder
    private var alarmsStillRing: some View {
        if hasAlarmsOn, engine.ringingAlarm == nil {
            VStack(spacing: 6) {
                Text(L("Your alarms still ring."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button(L("Turn off my alarms")) { confirmingAlarmsOff = true }
                    .font(.footnote.weight(.semibold))
            }
            .multilineTextAlignment(.center)
            .confirmationDialog(L("Turn off my alarms"), isPresented: $confirmingAlarmsOff,
                                titleVisibility: .visible) {
                Button(L("Turn off my alarms"), role: .destructive) { turnAlarmsOff() }
            }
        }
    }

    private func turnAlarmsOff() {
        for alarm in alarms.wakeAlarms where alarm.isEnabled { alarms.toggle(alarm) }
        if bedtimeEnabled {
            bedtimeEnabled = false
            engine.applySettings()   // removes the bedtime alarm
        }
        Analytics.log(.lapsedAlarmsOff)
    }

    private var restoreAndLegal: some View {
        VStack(spacing: 12) {
            Button(L("Restore Purchases")) {
                Task { await store.restore() }
            }
            .font(.subheadline)

            Text(selected == .lifetime
                 ? L("One-time purchase, charged to your Apple ID. No subscription.")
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
        if selectedProduct == nil { return isLoadingProducts ? L("Loading…") : L("Try again") }
        switch selected {
        case .yearly:
            if store.winBackOffer != nil { return L("Claim Welcome-Back Offer") }
            return L("Unlock Yearly")
        case .monthly:  return L("Unlock Monthly")
        case .lifetime: return L("Unlock Lifetime")
        }
    }

    private func buySelected() async {
        guard let product = selectedProduct else {
            await loadProducts()
            if selectedProduct == nil {
                store.lastError = L("Couldn’t load store products. Check your connection and try again.")
            }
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
    /// What this plan is measured against (twelve months, or five years,
    /// of monthly), shown struck through beside the price actually billed.
    var strikePrice: String? = nil
    let caption: String
    /// The savings seal on the card's top-right corner.
    let stamp: DiscountStamp.Content?
    let isSelected: Bool
    let onTap: () -> Void

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 22, style: .continuous) }

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 14) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(isSelected ? AnyShapeStyle(Theme.gradient) : AnyShapeStyle(Color.secondary))
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.subheadline.weight(.heavy))
                        .textCase(.uppercase)
                        .tracking(0.8)
                        .foregroundStyle(isSelected ? AnyShapeStyle(Theme.gradient) : AnyShapeStyle(Color.secondary))
                    // Billed price with the reference beside it; when the
                    // two don't fit on a line (long currencies, Display
                    // Zoom) the reference drops underneath, never truncated.
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            priceText
                            strikeText
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            priceText
                            strikeText
                        }
                    }
                    Text(caption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 16)
            .padding(.leading, 16)
            // Keeps the text clear of the stamp.
            .padding(.trailing, stamp == nil ? 16 : DiscountStamp.size + 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.ultraThinMaterial, in: shape)
            .background(Theme.gradient.opacity(isSelected ? 0.14 : 0), in: shape)
            .overlay(
                shape.strokeBorder(isSelected ? AnyShapeStyle(Theme.gradient)
                                              : AnyShapeStyle(Theme.edge),
                                   lineWidth: isSelected ? 2.5 : 1)
            )
            .shadow(color: Theme.indigo.opacity(isSelected ? 0.28 : 0),
                    radius: 12, y: 5)
            .overlay(alignment: .topTrailing) {
                if let stamp {
                    DiscountStamp(content: stamp)
                        .offset(x: 6, y: -12)
                }
            }
        }
        .buttonStyle(.plain)
        .animation(.easeOut(duration: 0.18), value: isSelected)
    }

    private var priceText: some View {
        Text(price)
            .font(.title2.weight(.heavy))
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize()
    }

    @ViewBuilder
    private var strikeText: some View {
        if let strikePrice {
            Text(strikePrice)
                .font(.subheadline.weight(.medium))
                .strikethrough(true, color: Theme.dealShadow)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
        }
    }
}

/// The savings seal: a scalloped, tilted, hot-orange stamp that overhangs
/// a plan card's corner. Loud on purpose — it is the first thing the eye
/// lands on. What it says is always computed from the live prices.
private struct DiscountStamp: View {
    enum Content: Equatable {
        case percent(Int)
        case bestValue
    }

    static let size: CGFloat = 78

    let content: Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var landed = false

    var body: some View {
        ZStack {
            SealShape(points: 14, depth: 0.09)
                .fill(Theme.dealGradient)
            Circle()
                .strokeBorder(.white.opacity(0.85), style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                .padding(8)
            label
                .foregroundStyle(.white)
                .padding(13)
        }
        .frame(width: Self.size, height: Self.size)
        .rotationEffect(.degrees(12))
        .shadow(color: Theme.dealShadow.opacity(0.45), radius: 8, y: 4)
        .scaleEffect(landed || reduceMotion ? 1 : 1.7)
        .opacity(landed || reduceMotion ? 1 : 0)
        .onAppear {
            withAnimation(.spring(response: 0.38, dampingFraction: 0.55).delay(0.25)) { landed = true }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    @ViewBuilder
    private var label: some View {
        switch content {
        case .percent(let pct):
            VStack(spacing: -2) {
                Text(L("SAVE"))
                    .font(.system(size: 11, weight: .heavy, design: .rounded))
                    .tracking(1)
                Text("\(pct)%")
                    .font(.system(size: 24, weight: .black, design: .rounded))
                    .monospacedDigit()
            }
            .lineLimit(1)
            .minimumScaleFactor(0.5)
        case .bestValue:
            VStack(spacing: 1) {
                Image(systemName: "star.fill").font(.system(size: 13, weight: .bold))
                Text(L("BEST VALUE"))
                    .font(.system(size: 11, weight: .heavy, design: .rounded))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.5)
            }
        }
    }

    private var accessibilityText: String {
        switch content {
        case .percent(let pct): return L("SAVE %d%%", pct)
        case .bestValue:        return L("BEST VALUE")
        }
    }
}

/// A circle with a scalloped edge, like a price seal.
private struct SealShape: Shape {
    var points: Int
    /// How deep the scallops cut, as a fraction of the radius.
    var depth: CGFloat

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let outer = min(rect.width, rect.height) / 2
        let steps = points * 16
        var path = Path()
        for i in 0...steps {
            let angle = CGFloat(i) / CGFloat(steps) * 2 * .pi
            let radius = outer * (1 - depth * (1 - cos(angle * CGFloat(points))) / 2)
            let point = CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        return path
    }
}

#Preview {
    PaywallView(context: .onboarding)
        .environmentObject(StoreManager.shared)
        .environmentObject(RemoteConfig.shared)
        .environmentObject(AlarmStore())
        .environmentObject(AlarmEngine.shared)
}
