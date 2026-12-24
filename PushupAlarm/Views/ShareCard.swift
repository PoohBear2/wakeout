import SwiftUI
import UniformTypeIdentifiers

/// A square, shareable summary card (Milestone 7) — rendered to an image for the
/// system share sheet from both the celebration screen and the Stats screen.
struct ShareCard: View {
    let headline: String      // e.g. "12 pushups done" or "My mornings"
    let streak: Int
    let totalPushups: Int

    var body: some View {
        ZStack {
            LinearGradient(colors: [Theme.pink, Theme.brandViolet],
                           startPoint: .topLeading, endPoint: .bottomTrailing)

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
                    // Someone who only plays the games has no reps to show.
                    if totalPushups > 0 {
                        metric(value: "\(totalPushups)", label: L("total reps"), icon: "figure.strengthtraining.traditional")
                    }
                }

                Spacer()

                Text(L("Get up. Move. Win the morning."))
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
        uiImage(headline: headline, streak: streak, totalPushups: totalPushups)
            .map { Image(uiImage: $0) }
    }

    @MainActor
    static func uiImage(headline: String, streak: Int, totalPushups: Int) -> UIImage? {
        let card = ShareCard(headline: headline, streak: streak, totalPushups: totalPushups)
        let renderer = ImageRenderer(content: card)
        renderer.scale = 2   // 1200×1200 — plenty crisp for sharing, far cheaper to render
        return renderer.uiImage
    }
}

/// A share card that renders itself only when the share sheet actually asks
/// for the data — i.e. after the user taps Share. Screens offering it show
/// a live Share button immediately instead of waiting on `ImageRenderer`
/// (main-actor bound, and a visible hitch right after the camera tears down).
struct ShareCardItem: Transferable {
    let headline: String
    let streak: Int
    let totalPushups: Int

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { item in
            try await MainActor.run {
                guard let data = ShareCardRenderer.uiImage(headline: item.headline,
                                                           streak: item.streak,
                                                           totalPushups: item.totalPushups)?
                        .pngData() else {
                    throw CocoaError(.fileWriteUnknown)
                }
                return data
            }
        }
    }
}
