import SwiftUI
import StoreKit

/// Summary shown the instant the challenge is done (Milestone 7). Turns the
/// worst moment of the morning into a small win — streak, reps, total, and
/// the coach's one tip — with a share button and a Done button that finally
/// closes the alarm.
struct CelebrationInfo: Identifiable, Equatable {
    let id = UUID()
    /// Reps done, or seconds held. (Named for the pushup-only days.)
    let pushups: Int
    let streak: Int
    /// All-time reps.
    let totalPushups: Int
    var exercise: Exercise = .pushup
    var completedAt: Date = Date()
    /// Bedtime wind-down: quieter copy ("Sleep well"), no morning framing.
    var isBedtime: Bool = false
    /// The coach's report for this session, when one was produced.
    var report: FormReport? = nil
    /// A wake-up check follows in this many minutes (0 = none).
    var wakeCheckMinutes: Int = 0
    /// Ask for an App Store rating on this screen (the engine sets it from
    /// the second completed wake-up onward, once per app version — see
    /// `RatingPrompt`). The happiest moment in the app: they just won.
    var askForRating: Bool = false

    static func == (a: CelebrationInfo, b: CelebrationInfo) -> Bool { a.id == b.id }
}

/// When to ask for a rating. Apple shows the sheet at most three times a
/// year per app and ignores calls beyond that, so we spend them well: never
/// on the first alarm (no opinion yet), never on bedtime or free workouts
/// (lower-stakes moments), and once per version.
enum RatingPrompt {
    private static let askedVersionKey = "ratingPrompt.askedVersion"
    /// Never on the very first alarm: no opinion yet.
    static let minimumCompletedAlarms = 2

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
    static func omit(_ k: String) -> Bool {
        (UserDefaults.standard.string(forKey: "debugCelebrationOmit") ?? "").contains(k)
    }
    @Environment(\.requestReview) private var requestReview
    @EnvironmentObject private var storeManager: StoreManager
    @EnvironmentObject private var stats: StatsStore

    var body: some View {
        ZStack {
            LinearGradient(colors: [Theme.indigo, info.exercise.tint],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
            if !info.isBedtime, !Self.omit("c") {
                ConfettiView()
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }

            VStack(spacing: 18) {
                // Brand header — the app logo with the app name, top center.
                if !Self.omit("b") {
                BrandHeader(logoSize: 36, font: .title3.weight(.bold))
                    .padding(.top, 8)
                }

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
                    .lineLimit(2)
                    .minimumScaleFactor(0.75)
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
                    .padding(.horizontal, 16)

                Text(info.exercise.amountText(info.pushups))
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

                if let report = info.report, !Self.omit("o") {
                    coachCard(report)
                        .padding(.top, 6)
                }

                if info.wakeCheckMinutes > 0 {
                    Label(L("Wake-up check in %d min. Stay up!", info.wakeCheckMinutes),
                          systemImage: "eye.fill")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(.white.opacity(0.18), in: Capsule())
                }

                Spacer()

                if !Self.omit("s") { ShareButton }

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
            #if DEBUG
            DebugHooks.mark("celebration appeared")
            #endif
            withAnimation(.spring(response: 0.5, dampingFraction: 0.6)) { appeared = true }
        }
        #if DEBUG
        .onDisappear { DebugHooks.mark("celebration gone") }
        .task {
            // `-debugDoneAfter N`: tap Done N seconds after the screen appears.
            let after = UserDefaults.standard.double(forKey: "debugDoneAfter")
            guard after > 0 else { return }
            try? await Task.sleep(for: .seconds(after))
            guard !Task.isCancelled else { return }
            DebugHooks.mark("Done tapped")
            onDone()
        }
        #endif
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
                    headline: L("%@ done", info.exercise.amountText(info.pushups)),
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

    /// The coach's verdict, right where the win is: the grade, the one tip,
    /// and what went well. When the review is a Pro one, the card says a
    /// tip is waiting instead — no paywall here; this is the user's moment.
    private func coachCard(_ report: FormReport) -> some View {
        let locked = !report.tip.isPraise
            && storeManager.isCoachLocked(reportsOnRecord: stats.formReports.count)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                EnergyOrbView(size: 18)
                    .frame(width: 26, height: 26)
                Text(L("Coach"))
                    .font(.caption.weight(.heavy))
                    .tracking(1.2)
                    .textCase(.uppercase)
                    .foregroundStyle(.white.opacity(0.8))
                Spacer()
                Text(report.grade)
                    .font(.subheadline.weight(.heavy))
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(.white.opacity(0.22), in: Capsule())
            }
            if locked {
                Label(L("Your coach has a tip. See it in the Coach tab."),
                      systemImage: "lock.fill")
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(report.message)
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !report.wins.isEmpty {
                HStack(spacing: 6) {
                    ForEach(report.wins, id: \.self) { win in
                        Label(win.label, systemImage: "checkmark")
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(.white.opacity(0.18), in: Capsule())
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }
            }
        }
        .foregroundStyle(.white)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
            .strokeBorder(.white.opacity(0.25), lineWidth: 1))
    }

    private func stat(_ value: String, _ label: String, _ icon: String) -> some View {
        BigMetric(value: value, label: label, icon: icon, numberSize: 34)
    }
}

/// A burst of confetti falling once. Pure function of time on a Canvas —
/// no per-particle state — and silent under Reduce Motion.
struct ConfettiView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date()
    private let colors: [Color] = [.yellow, .pink, .mint, .orange, .cyan, .white]

    var body: some View {
        if reduceMotion {
            Color.clear
        } else {
            TimelineView(.animation) { tl in
                Canvas { ctx, size in
                    let t = tl.date.timeIntervalSince(start)
                    guard t < 4.5 else { return }
                    for i in 0..<70 {
                        // Cheap deterministic "random" per piece.
                        let a = Double((i * 7919) % 1000) / 1000
                        let b = Double((i * 104729) % 1000) / 1000
                        let c = Double((i * 1299709) % 1000) / 1000
                        let delay = a * 0.6
                        let life = t - delay
                        guard life > 0 else { continue }
                        let x = size.width * (0.05 + 0.9 * b) + sin(life * (2 + c * 3) + a * 6) * 18
                        let y = -20 + life * (180 + 220 * c) + life * life * 40
                        guard y < size.height + 20 else { continue }
                        let fade = max(0, min(1, 4.5 - t))
                        var piece = ctx
                        piece.opacity = fade
                        piece.translateBy(x: x, y: y)
                        piece.rotate(by: .radians(life * (3 + a * 5)))
                        let rect = CGRect(x: -4, y: -6, width: 8, height: 12)
                        piece.fill(Path(roundedRect: rect, cornerRadius: 2),
                                   with: .color(colors[i % colors.count]))
                    }
                }
            }
            .onAppear { start = Date() }
        }
    }
}

#Preview {
    CelebrationView(info: CelebrationInfo(pushups: 10, streak: 5, totalPushups: 240), onDone: {})
        .environmentObject(StoreManager.shared)
        .environmentObject(StatsStore())
}
