import SwiftUI
import StoreKit

/// The paywall (Milestone 6).
///
/// Leads with the **Founder's lifetime** ($9.99) as the hero, with the yearly
/// subscription ($4.99/yr) as the low-commitment option. Prices come from
/// StoreKit (`displayPrice`); a dash is shown until products have loaded.
struct PaywallView: View {
    @EnvironmentObject private var store: StoreManager
    @Environment(\.dismiss) private var dismiss

    private enum Plan { case lifetime, yearly }
    @State private var selected: Plan = .lifetime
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
                    Button { dismiss() } label: {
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
            .onAppear { store.lastError = nil }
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
            // Keep this copy neutral: disparaging "subscription traps" directly
            // above a subscription we sell is an App Review / user-trust risk.
            Text(L("Own your mornings. Pay once, or go yearly. Your call."))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }

    private var featureList: some View {
        VStack(alignment: .leading, spacing: 14) {
            FeatureRow(icon: "infinity", title: L("Unlimited alarms"),
                       subtitle: L("Set as many wake-ups as you want."))
            FeatureRow(icon: "speaker.wave.3.fill", title: L("Every alarm sound"),
                       subtitle: L("Unlock the whole sound library."))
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
                title: L("Lifetime"),
                price: store.lifetime?.displayPrice ?? "—",
                caption: L("One-time · Founder’s price"),
                badge: L("BEST VALUE"),
                isSelected: selected == .lifetime
            ) { selected = .lifetime }

            PlanCard(
                title: L("Yearly"),
                price: (store.yearly?.displayPrice ?? "—") + L(" / yr"),
                caption: L("Auto-renews · cancel anytime"),
                badge: nil,
                isSelected: selected == .yearly
            ) { selected = .yearly }
        }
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
            Button(L("Restore Purchases")) {
                Task { await store.restore() }
            }
            .font(.subheadline)

            Text(L("The yearly plan auto-renews unless cancelled at least 24 hours before the end of the period; manage it in Settings. The lifetime unlock is a one-time purchase. Payment is charged to your Apple ID."))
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
        selected == .lifetime ? store.lifetime : store.yearly
    }

    private var ctaTitle: String {
        switch selected {
        case .lifetime: return L("Unlock Forever")
        case .yearly:   return L("Unlock Yearly")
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

    /// The "BEST VALUE" capsule. `fixedSize` guarantees the text is never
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
    PaywallView()
        .environmentObject(StoreManager.shared)
}
