import SwiftUI

/// "Items I own": what the slot machine may land on. Everything is on to
/// begin with; tap off what isn't in your home.
struct HuntItemsView: View {
    private let season = Season.current

    var body: some View {
        ZStack {
            SeasonalBackdrop(season: season, subtle: true)
            ScrollView {
                HuntItemsGrid()
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .readableColumn(Layout.narrowColumn)
            }
            .softScrollEdges(reaching: .bottom)
        }
        .navigationTitle(L("Items I own"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
    }
}

/// The same list as a card on the hunt's exercise page.
struct HuntItemsCard: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            BubbleHeader(emoji: "🏠", title: L("Items I own"))
            HuntItemsGrid()
        }
        .bubbleCard()
    }
}

struct HuntItemsGrid: View {
    @State private var excluded = HuntStore.excluded()
    @State private var refused = false
    private let season = Season.current

    var body: some View {
        VStack(spacing: 14) {
            Text(refused ? L("Keep at least %d, or the machine has nothing to pick from.", HuntStore.fewest)
                         : L("Tap off anything you don't have at home."))
                .font(.subheadline)
                .foregroundStyle(refused ? AnyShapeStyle(season.accent) : AnyShapeStyle(.secondary))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 10)], spacing: 10) {
                ForEach(HuntItem.allCases) { item in
                    let on = !excluded.contains(item)
                    Button { toggle(item) } label: {
                        VStack(spacing: 6) {
                            HuntCard(item: item, size: 54)
                                .grayscale(on ? 0 : 1)
                                .opacity(on ? 1 : 0.4)
                            Text(item.name)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(on ? .primary : .secondary)
                                .lineLimit(2, reservesSpace: true)
                                .minimumScaleFactor(0.75)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10).padding(.horizontal, 4)
                        .background(RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(on ? season.accent.opacity(0.14) : Color.secondary.opacity(0.08)))
                        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(on ? season.accent.opacity(0.6) : .clear, lineWidth: 2))
                        .overlay(alignment: .topTrailing) {
                            Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                .font(.body)
                                .foregroundStyle(on ? AnyShapeStyle(season.accent) : AnyShapeStyle(.tertiary))
                                .padding(6)
                        }
                        .contentShape(RoundedRectangle(cornerRadius: 18))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
    }

    private func toggle(_ item: HuntItem) {
        var next = excluded
        if next.contains(item) {
            next.remove(item)
        } else if HuntItem.allCases.count - next.count > HuntStore.fewest {
            next.insert(item)
        } else {
            refused = true
            return
        }
        refused = false
        withAnimation(.spring(response: 0.25, dampingFraction: 0.7)) { excluded = next }
        HuntStore.setExcluded(next)
    }
}
