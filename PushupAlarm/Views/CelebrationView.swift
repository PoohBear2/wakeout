import SwiftUI

/// Summary shown the instant the pushups are done (Milestone 7). Turns the worst
/// moment of the morning into a small win — streak, reps, total — with a share
/// button and a Done button that finally closes the alarm.
struct CelebrationInfo: Identifiable, Equatable {
    let id = UUID()
    let pushups: Int
    let streak: Int
    let totalPushups: Int
    var exercise: Exercise = .pushup
    var completedAt: Date = Date()
    /// Bedtime pushups: quieter copy ("Sleep well"), no morning framing.
    var isBedtime: Bool = false
}

struct CelebrationView: View {
    let info: CelebrationInfo
    var onDone: () -> Void

    @State private var shareImage: Image?
    @State private var appeared = false

    var body: some View {
        ZStack {
            LinearGradient(colors: [Theme.indigo, Theme.violet],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()

            VStack(spacing: 18) {
                // Brand header — the app logo with the app name, top center.
                BrandHeader(logoSize: 36, font: .title3.weight(.bold))
                    .padding(.top, 8)

                Spacer()

                // Success mark — a spinner while the share card is still
                // rendering, so the user knows the page is loading; the
                // checkmark pops in once everything is ready.
                Group {
                    if shareImage == nil {
                        ProgressView()
                            .progressViewStyle(.circular)
                            .tint(.white)
                            .scaleEffect(2.4)
                    } else {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 84))
                            .foregroundStyle(.white)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .frame(width: 92, height: 92)
                .scaleEffect(appeared ? 1 : 0.5)
                .opacity(appeared ? 1 : 0)
                .animation(.spring(response: 0.45, dampingFraction: 0.65),
                           value: shareImage == nil)

                // The date is the focal point of the screen.
                Text(info.completedAt.formatted(.dateTime.weekday(.wide).month(.abbreviated).day().hour().minute().locale(AppLanguage.current.locale)))
                    .font(.system(size: 30, weight: .bold))
                    .tracking(-0.5)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
                    .padding(.horizontal, 16)

                Text("\(info.pushups) \(info.exercise.noun)")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.85))

                if info.isBedtime {
                    Text(L("Wind-down done. Sleep well 🌙"))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white.opacity(0.85))
                }

                HStack(spacing: 36) {
                    stat("\(info.streak)", L("day streak"), "flame.fill")
                    stat("\(info.totalPushups)", L("total"), "sum")
                }
                .padding(.top, 8)

                Spacer()

                ShareButton

                // Styling lives INSIDE the button's label and the hit area is
                // made explicit with `contentShape` — styling applied outside
                // a Button decorates the pill but leaves only the text
                // tappable, which is exactly the bug this fixes.
                Button(action: onDone) {
                    Text(L("Done"))
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(.white, in: RoundedRectangle(cornerRadius: 16))
                        .foregroundStyle(Theme.indigo)
                        .contentShape(RoundedRectangle(cornerRadius: 16))
                }
                .buttonStyle(.plain)
            }
            .padding(24)
        }
        .onAppear {
            withAnimation(.spring(response: 0.5, dampingFraction: 0.6)) { appeared = true }
        }
        // Render the share card off the critical path so both buttons are
        // responsive the moment the screen appears. `ImageRenderer` is
        // main-actor bound, so let the entrance animation settle first, then
        // render at a lighter scale. A `.task` so SwiftUI cancels it if the
        // screen is dismissed before the render happens.
        .task {
            guard shareImage == nil else { return }
            try? await Task.sleep(for: .seconds(0.3))   // let the UI settle
            guard !Task.isCancelled else { return }
            shareImage = ShareCardRenderer.image(
                headline: info.isBedtime ? L("%d bedtime pushups done", info.pushups)
                                         : L("%d pushups done", info.pushups),
                streak: info.streak,
                totalPushups: info.totalPushups)
        }
    }

    /// The Share control. It's always on screen and tappable; while the card is
    /// still rendering it shows a subtle "preparing" state instead of blocking.
    @ViewBuilder
    private var ShareButton: some View {
        if let shareImage {
            ShareLink(item: shareImage,
                      preview: SharePreview(L("My Wakeout streak"), image: shareImage)) {
                shareLabel(title: L("Share"), enabled: true)
            }
        } else {
            shareLabel(title: L("Preparing share…"), enabled: false)
                .opacity(0.6)
        }
    }

    private func shareLabel(title: String, enabled: Bool) -> some View {
        Label(title, systemImage: "square.and.arrow.up")
            .font(.headline)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 14))
            .foregroundStyle(.white)
            // Full-pill hit area, independent of the translucent background.
            .contentShape(RoundedRectangle(cornerRadius: 14))
    }

    private func stat(_ value: String, _ label: String, _ icon: String) -> some View {
        BigMetric(value: value, label: label, icon: icon, numberSize: 34)
    }
}

#Preview {
    CelebrationView(info: CelebrationInfo(pushups: 10, streak: 5, totalPushups: 240), onDone: {})
}
