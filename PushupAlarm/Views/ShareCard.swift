import SwiftUI

/// A square, shareable summary card (Milestone 7) — rendered to an image for the
/// system share sheet from both the celebration screen and the Stats screen.
struct ShareCard: View {
    let headline: String      // e.g. "12 pushups done" or "My mornings"
    let streak: Int
    let totalPushups: Int

    var body: some View {
        ZStack {
            LinearGradient(colors: [Theme.indigo, Theme.violet],
                           startPoint: .top, endPoint: .bottom)

            VStack(spacing: 20) {
                // Brand row: the app icon with the wordmark to its right.
                BrandHeader(logoSize: 52, font: .title2.weight(.bold))

                Spacer()

                Text(headline)
                    .font(.system(size: 44, weight: .heavy))
                    .tracking(-1)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 24)

                HStack(spacing: 28) {
                    metric(value: "\(streak)", label: L("day streak"), icon: "flame.fill")
                    metric(value: "\(totalPushups)", label: L("total pushups"), icon: "figure.strengthtraining.traditional")
                }

                Spacer()

                Text(L("Get up. Do pushups. Win the morning."))
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.white.opacity(0.85))
            }
            .padding(40)
        }
        .frame(width: 600, height: 600)
    }

    private func metric(value: String, label: String, icon: String) -> some View {
        BigMetric(value: value, label: label, icon: icon, numberSize: 40)
    }
}

enum ShareCardRenderer {
    /// Render a `ShareCard` to a SwiftUI `Image` (Transferable) for `ShareLink`.
    @MainActor
    static func image(headline: String, streak: Int, totalPushups: Int) -> Image? {
        let card = ShareCard(headline: headline, streak: streak, totalPushups: totalPushups)
        let renderer = ImageRenderer(content: card)
        renderer.scale = 2   // 1200×1200 — plenty crisp for sharing, far cheaper to render
        guard let uiImage = renderer.uiImage else { return nil }
        return Image(uiImage: uiImage)
    }
}
