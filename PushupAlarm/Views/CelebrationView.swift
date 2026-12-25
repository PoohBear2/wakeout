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
    /// Today's star drops into the week a moment after everything else.
    @State private var starLanded = false
    @Environment(\.requestReview) private var requestReview
    @EnvironmentObject private var stats: StatsStore

    private var look: CelebrationLook { CelebrationLook(.current, bedtime: info.isBedtime) }

    var body: some View {
        ZStack {
            CelebrationSky(look: look)
                .ignoresSafeArea()
            if !info.isBedtime {
                ConfettiView(season: look.season)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }

            // The logo and name are as big as the rest of the screen allows:
            // full size on most phones, a little smaller when the coach's
            // card is there or the phone is short.
            ViewThatFits(in: .vertical) {
                screen(logo: 156)
                screen(logo: 132)
                screen(logo: 110)
                screen(logo: 88)
                screen(logo: 68)
            }
            .fillsPad()
        }
        .onAppear {
            #if DEBUG
            DebugHooks.mark("celebration appeared")
            #endif
            RingtonePlayer.shared.playVictory(soft: info.isBedtime)
            withAnimation(.spring(response: 0.5, dampingFraction: 0.6)) { appeared = true }
            withAnimation(.spring(response: 0.45, dampingFraction: 0.55).delay(0.75)) { starLanded = true }
        }
        .onDisappear { RingtonePlayer.shared.stopVictory() }
        .onAppActivity { active in if !active { RingtonePlayer.shared.stopVictory() } }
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

    private func screen(logo: CGFloat) -> some View {
        VStack(spacing: logo > 90 ? 13 : 9) {
            Spacer(minLength: 0)

            brand(logo: logo)

            VStack(spacing: 7) {
                Text(headline)
                    .font(.system(size: 27, weight: .heavy, design: .rounded))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                    .shadow(color: .black.opacity(0.22), radius: 5, y: 2)
                Text(info.completedAt.formatted(.dateTime.weekday(.wide).month(.abbreviated).day().hour().minute().locale(AppLanguage.current.locale)))
                    .font(.footnote.weight(.bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.horizontal, 13).padding(.vertical, 6)
                    .background(.black.opacity(0.18), in: Capsule())
            }
            .foregroundStyle(.white)

            HStack(spacing: 12) {
                streakCard.modifier(PopIn(shown: appeared, order: 1, tilt: -2.2))
                workCard.modifier(PopIn(shown: appeared, order: 2, tilt: 2.2))
            }
            .padding(.top, 3)

            if let report = info.report {
                coachCard(report).modifier(PopIn(shown: appeared, order: 3))
            } else {
                WeekStars(days: week, landed: starLanded)
                    .padding(.horizontal, 10).padding(.vertical, 9)
                    .sticker()
                    .modifier(PopIn(shown: appeared, order: 3))
                    .accessibilityHidden(true)   // the streak says it
            }

            if info.wakeCheckMinutes > 0 {
                Label(L("Wake-up check in %d min. Stay up!", info.wakeCheckMinutes),
                      systemImage: "eye.fill")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(MascotArt.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .sticker(corner: 17, lip: 3)
            }

            Spacer(minLength: 8)

            HStack(spacing: 12) {
                ShareButton
                Button(action: onDone) { Text(L("Done")) }
                    .buttonStyle(StickerButtonStyle(fill: look.pop))
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 14)
        .readableColumn(Layout.narrowColumn)
    }

    /// A different cheer from one morning to the next.
    private var headline: String {
        if info.isBedtime { return L("Wind-down done. Sleep well 🌙") }
        let cheers = [L("You're up!"), L("You did it!"), L("Good morning, champion!")]
        return cheers[(Calendar.current.ordinality(of: .day, in: .era, for: info.completedAt) ?? 0) % cheers.count]
    }

    private var streakCard: some View {
        statCard(number: "\(info.streak)", label: L("day streak"), detail: nil) { FlameBuddy(size: 50) }
    }

    /// What just got done, and how much of it there has been in all.
    private var workCard: some View {
        let counted = info.exercise.kind == .reps && info.exercise != .hunt
        return statCard(number: counted ? "\(info.pushups)" : nil,
                        label: counted ? info.exercise.noun : info.exercise.amountText(info.pushups),
                        detail: L("%@ in total", totalSoFar)) {
            ExerciseBadge(exercise: info.exercise, size: 52)
        }
    }

    private func statCard<Art: View>(number: String?, label: String, detail: String?, @ViewBuilder art: () -> Art) -> some View {
        HStack(spacing: 9) {
            art()
            VStack(alignment: .leading, spacing: 0) {
                if let number {
                    Text(number)
                        .font(.system(size: 32, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                }
                Text(label)
                    .font(number == nil ? .headline.weight(.heavy) : .footnote.weight(.heavy))
                    .lineLimit(number == nil ? 2 : 1)
                if let detail {
                    Text(detail)
                        .font(.caption2.weight(.bold))
                        .opacity(0.6)
                        .lineLimit(1)
                }
            }
            .minimumScaleFactor(0.6)
            Spacer(minLength: 0)
        }
        .foregroundStyle(MascotArt.ink)
        .padding(.horizontal, 11)
        .frame(maxWidth: .infinity)
        .frame(height: 82)
        .sticker()
        .accessibilityElement(children: .combine)
    }

    /// The last seven days up to this one.
    private var week: [(letter: String, done: Bool)] {
        let cal = Calendar.current, today = cal.startOfDay(for: info.completedAt), totals = stats.dailyPushups()
        return (0..<7).reversed().map { back in
            let day = cal.date(byAdding: .day, value: -back, to: today) ?? today
            let letter = Weekday(rawValue: cal.component(.weekday, from: day))?.veryShortLabel ?? ""
            return (letter, back == 0 || (totals[day] ?? 0) > 0)
        }
    }

    /// Who got you up, and that it is done: the app's logo with a tick on
    /// its corner, and its name in big letters.
    private func brand(logo: CGFloat) -> some View {
        VStack(spacing: logo * 0.07) {
            Image("AppLogo")
                .resizable()
                .scaledToFit()
                .frame(width: logo, height: logo)
                .clipShape(RoundedRectangle(cornerRadius: logo * 0.24, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: logo * 0.24, style: .continuous)
                    .strokeBorder(.white.opacity(0.9), lineWidth: max(3, logo * 0.03)))
                .shadow(color: .black.opacity(0.28), radius: logo * 0.14, y: logo * 0.07)
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "checkmark")
                        .font(.system(size: logo * 0.17, weight: .black))
                        .foregroundStyle(.white)
                        .frame(width: logo * 0.34, height: logo * 0.34)
                        .background(Circle().fill(Color(red: 0.16, green: 0.76, blue: 0.42)))
                        .overlay(Circle().strokeBorder(.white, lineWidth: max(3, logo * 0.03)))
                        .shadow(color: .black.opacity(0.2), radius: 5, y: 2)
                        .offset(x: logo * 0.11, y: logo * 0.09)
                        .scaleEffect(appeared ? 1 : 0.2)
                        .opacity(appeared ? 1 : 0)
                }
                .scaleEffect(appeared ? 1 : 0.7)
            Wordmark(size: 28 + logo * 0.29, season: look.season)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Wakeout")
        .accessibilityAddTraits(.isHeader)
    }

    /// The Share control — live the instant the screen appears. The card
    /// image is rendered only when the share sheet asks for it (see
    /// `ShareCardItem`), so nothing is prepared up front.
    private var ShareButton: some View {
        ShareLink(item: ShareCardItem(
                    headline: L("%@ done", info.exercise.amountText(info.pushups)),
                    streak: info.streak,
                    totalPushups: info.totalPushups),
                  preview: SharePreview(L("My Wakeout streak"), image: Image("AppLogo"))) {
            Label(L("Share"), systemImage: "square.and.arrow.up")
        }
        .buttonStyle(StickerButtonStyle(fill: .white))
    }

    /// The coach's verdict, right where the win is: the grade, the one tip,
    /// and what went well.
    private func coachCard(_ report: FormReport) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                EnergyOrbView(size: 18)
                    .frame(width: 26, height: 26)
                Text(L("Coach"))
                    .font(.subheadline.weight(.heavy))
                Spacer()
                // Stamped on, a little crooked.
                Text(report.grade)
                    .font(.subheadline.weight(.black))
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .background(Color(hex: 0xFFD84D), in: Capsule())
                    .overlay(Capsule().strokeBorder(MascotArt.ink, lineWidth: 2.2))
                    .rotationEffect(.degrees(4))
            }
            Text(report.message)
                .font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            if !report.wins.isEmpty {
                HStack(spacing: 6) {
                    ForEach(report.wins, id: \.self) { win in
                        Label(win.label, systemImage: "star.fill")
                            .font(.caption2.weight(.heavy))
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(Color(hex: 0xD9F7D2), in: Capsule())
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }
            }
        }
        .foregroundStyle(MascotArt.ink)
        .padding(.horizontal, 14).padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .sticker()
    }

    /// All-time reps; after a game, that game's own total (its points aren't
    /// reps, and "0 total" right after winning reads like a mistake).
    private var totalSoFar: String {
        let total = max(stats.totalsByExercise[info.exercise] ?? 0, info.pushups)
        return info.exercise.kind == .hold ? Exercise.durationText(total) : "\(total)"
    }
}

/// Lands with a bounce, one after another, and stays a little crooked.
private struct PopIn: ViewModifier {
    let shown: Bool
    let order: Int
    var tilt = 0.0

    func body(content: Content) -> some View {
        content
            .rotationEffect(.degrees(shown ? tilt : tilt * 5))
            .scaleEffect(shown ? 1 : 0.4)
            .opacity(shown ? 1 : 0)
            .animation(.spring(response: 0.45, dampingFraction: 0.58).delay(0.12 * Double(order)), value: shown)
    }
}

/// A burst of confetti falling once, with the look's own little things in
/// it: hearts, snowflakes, bats. Pure function of time on a Canvas —
/// no per-particle state — and silent under Reduce Motion.
struct ConfettiView: View {
    var season: Season = .classic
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
                        if i % 3 == 0 {
                            piece.scaleBy(x: 0.75 + 0.45 * c, y: 0.75 + 0.45 * c)
                            ThemeBit.draw(piece, season, i / 3, flap: t, sleepy: false)
                            continue
                        }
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
