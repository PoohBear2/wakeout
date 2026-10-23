import SwiftUI
import StoreKit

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
    /// Free tier only (nil for Pro and free workouts): how many free alarms
    /// are left after this one, shown so the user always knows where the
    /// paywall is. 0 = that was the last one; the paywall follows.
    var freeAlarmsRemaining: Int? = nil
    /// Ask for an App Store rating on this screen (the engine sets it on the
    /// second completed wake-up onward, once per app version — see
    /// `RatingPrompt`). The happiest moment in the app: they just won.
    var askForRating: Bool = false
}

/// When to ask for a rating. Apple shows the sheet at most three times a
/// year per app and ignores calls beyond that, so we spend them well: never
/// on the first alarm (no opinion yet), never on bedtime or free workouts
/// (lower-stakes moments), and once per version.
enum RatingPrompt {
    private static let askedVersionKey = "ratingPrompt.askedVersion"
    /// One past the free limit: the last free alarm's celebration is
    /// followed by the post-alarm paywall, and two asks in a row at the
    /// best moment in the app cannibalise each other. Ask on the first
    /// alarm AFTER they've converted instead.
    @MainActor static var minimumCompletedAlarms: Int { StoreManager.freeAlarmLimit + 1 }

    @MainActor static func shouldAsk(completedAlarms: Int) -> Bool {
        guard completedAlarms >= minimumCompletedAlarms else { return false }
        return UserDefaults.standard.string(forKey: askedVersionKey) != currentVersion
    }

    static func markAsked() {
        UserDefaults.standard.set(currentVersion, forKey: askedVersionKey)
    }

    private static var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    }
}

struct CelebrationView: View {
    let info: CelebrationInfo
    var onDone: () -> Void

    @State private var appeared = false
    @Environment(\.requestReview) private var requestReview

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

                // Success mark.
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 84))
                    .foregroundStyle(.white)
                    .frame(width: 92, height: 92)
                    .scaleEffect(appeared ? 1 : 0.5)
                    .opacity(appeared ? 1 : 0)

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

                if let left = info.freeAlarmsRemaining {
                    Label(freeAlarmsLine(left), systemImage: left > 0 ? "gift.fill" : "lock.fill")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(.white.opacity(0.18), in: Capsule())
                        .padding(.top, 4)
                }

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
        .task {
            // Let the checkmark land and the numbers sink in, then ask.
            guard info.askForRating else { return }
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard !Task.isCancelled else { return }
            RatingPrompt.markAsked()
            Analytics.log(.ratingPromptShown)
            requestReview()
        }
    }

    /// The Share control — live the instant the screen appears. The card
    /// image is rendered only when the share sheet asks for it (see
    /// `ShareCardItem`), so nothing is prepared up front.
    private var ShareButton: some View {
        ShareLink(item: ShareCardItem(
                    headline: info.isBedtime ? L("%d bedtime pushups done", info.pushups)
                                             : L("%d pushups done", info.pushups),
                    streak: info.streak,
                    totalPushups: info.totalPushups),
                  preview: SharePreview(L("My Wakeout streak"))) {
            shareLabel(title: L("Share"), enabled: true)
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

    private func freeAlarmsLine(_ left: Int) -> String {
        switch left {
        case 0:  return L("That was your last free alarm")
        case 1:  return L("1 free alarm left")
        default: return L("%d free alarms left", left)
        }
    }

    private func stat(_ value: String, _ label: String, _ icon: String) -> some View {
        BigMetric(value: value, label: label, icon: icon, numberSize: 34)
    }
}

#Preview {
    CelebrationView(info: CelebrationInfo(pushups: 10, streak: 5, totalPushups: 240), onDone: {})
}
