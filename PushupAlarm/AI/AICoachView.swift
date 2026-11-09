import SwiftUI
#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - Energy Orb

/// The AI Coach's identity: an animated, glowing ball of pure energy.
/// Pure SwiftUI — a radiant core, a soft pulsing halo, and two
/// counter-rotating plasma streaks — so it renders crisp at any size,
/// from the toolbar button up to the chat header.
/// `isExcited` ramps the motion up while the model is thinking.
struct EnergyOrbView: View {
    var size: CGFloat
    var isExcited: Bool = false

    /// Freeze the orb when the user has asked for less motion.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // Palette: deep navy base, electric cyan, violet, hot magenta, white-hot.
    private let navy    = Color(red: 0.05, green: 0.09, blue: 0.30)
    private let cyan    = CoachTheme.cyan
    private let violet  = CoachTheme.violet
    private let magenta = CoachTheme.magenta
    private let hot     = Color(red: 1.00, green: 0.96, blue: 0.85)

    /// The orb is on screen permanently in the toolbar and the Form tile; at
    /// those sizes (≤ 40 pt) five blurred, screen-blended layers at 30 fps is
    /// pure GPU burn nobody can see. Small orbs animate at 12 fps; the big
    /// coach-screen orb keeps the full rate.
    private var frameInterval: Double { size <= 40 ? 1.0 / 12.0 : 1.0 / 30.0 }

    var body: some View {
        TimelineView(.animation(minimumInterval: frameInterval, paused: reduceMotion)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let speed: Double = isExcited ? 1.8 : 1.0
            let pulse = 1 + 0.04 * speed * sin(t * 5 * speed)

            ZStack {
                // Outer aura: a breathing glow plus a soft ring of color
                // that orbits the sphere the opposite way to the rim.
                Circle()
                    .fill(RadialGradient(
                        colors: [violet.opacity(0.35), cyan.opacity(0.10), .clear],
                        center: .center, startRadius: size * 0.42, endRadius: size * 0.8))
                    .frame(width: size * 1.6, height: size * 1.6)
                    .scaleEffect(1 + 0.06 * sin(t * 2.2 * speed))
                Circle()
                    .strokeBorder(
                        AngularGradient(colors: [.clear, cyan, .clear, magenta, .clear, violet, .clear],
                                        center: .center, angle: .degrees(-t * 45 * speed)),
                        lineWidth: size * 0.12)
                    .frame(width: size * 1.36, height: size * 1.36)
                    .blur(radius: size * 0.05)
                    .opacity(0.55 + 0.25 * sin(t * 3 * speed + 1))
                    .blendMode(.screen)

                // The sphere: a hard-edged disc with everything swirling INSIDE it.
                ZStack {
                    // Base body, lit from the upper left.
                    Circle().fill(RadialGradient(
                        colors: [Color(red: 0.10, green: 0.30, blue: 0.70), navy],
                        center: UnitPoint(x: 0.35, y: 0.30),
                        startRadius: 0, endRadius: size * 0.6))

                    // Smoke: colored plumes that drift at different rates.
                    // Blurred for softness, but clipped by the sphere so the
                    // outline stays crisp and the colors stay saturated.
                    plume(t: t * speed,          phase: 0.0, color: cyan,    r: 0.24, w: 0.70, h: 0.40)
                    plume(t: -t * speed * 0.75,  phase: 2.0, color: magenta, r: 0.26, w: 0.55, h: 0.36)
                    plume(t: t * speed * 1.25,   phase: 4.1, color: violet,  r: 0.20, w: 0.62, h: 0.34)
                    plume(t: -t * speed * 1.6,   phase: 1.2, color: hot,     r: 0.16, w: 0.34, h: 0.20)

                    // White-hot core that breathes.
                    Circle()
                        .fill(RadialGradient(colors: [hot, cyan.opacity(0.6), .clear],
                                             center: .center, startRadius: 0, endRadius: size * 0.22))
                        .frame(width: size * 0.5, height: size * 0.5)
                        .scaleEffect(pulse)
                        .blendMode(.screen)

                    // Two crisp plasma arcs for readable motion.
                    arc(angle: t * 140 * speed, color: hot.opacity(0.95), d: 0.78, line: 0.045)
                    arc(angle: -t * 95 * speed + 120, color: magenta.opacity(0.9), d: 0.56, line: 0.05)

                    // Specular highlight sells the sphere.
                    Ellipse()
                        .fill(Color.white.opacity(0.7))
                        .frame(width: size * 0.32, height: size * 0.17)
                        .blur(radius: size * 0.03)
                        .offset(x: -size * 0.16, y: -size * 0.26)
                }
                .frame(width: size, height: size)
                .clipShape(Circle())
                // Bright rim: a rotating angular gradient so the edge shimmers.
                .overlay(
                    Circle().strokeBorder(
                        AngularGradient(colors: [cyan, violet, magenta, cyan],
                                        center: .center, angle: .degrees(t * 60 * speed)),
                        lineWidth: max(1, size * 0.045)))
                .shadow(color: cyan.opacity(0.45), radius: size * 0.12)
            }
            .frame(width: size * 1.6, height: size * 1.6)
        }
        .accessibilityHidden(true)
    }

    /// A drifting, blurred plume of color inside the sphere. Sizes are
    /// fractions of `size` so the look holds from 16pt to 64pt.
    private func plume(t: Double, phase: Double, color: Color,
                       r: CGFloat, w: CGFloat, h: CGFloat) -> some View {
        let a = t * 1.3 + phase
        return Ellipse()
            .fill(color.opacity(0.85))
            .frame(width: size * w, height: size * h)
            .rotationEffect(.degrees(a * 45))
            .offset(x: cos(a) * size * r, y: sin(a * 1.4) * size * r)
            .blur(radius: size * 0.09)
            .blendMode(.screen)
    }

    private func arc(angle: Double, color: Color, d: CGFloat, line: CGFloat) -> some View {
        Circle()
            .trim(from: 0, to: 0.42)
            .stroke(color, style: StrokeStyle(lineWidth: size * line, lineCap: .round))
            .frame(width: size * d, height: size * d)
            .rotationEffect(.degrees(angle))
            .blur(radius: size * 0.01)
            .blendMode(.screen)
    }
}

// MARK: - Shared style

/// Accent used across the coach UI so every glowing edge matches the orb.
/// Public: the alarm list colors the coach's feedback text with it too.
let coachGradient = CoachTheme.gradient

private let coachEdgeGradient = LinearGradient(
    colors: [CoachTheme.cyan.opacity(0.45), CoachTheme.violet.opacity(0.15)],
    startPoint: .topLeading, endPoint: .bottomTrailing)

/// The Coach tab: what the camera saw in your workouts, said plainly.
///
/// Top to bottom: the latest review of each exercise you've done (grade,
/// the one thing to fix, what went well, the rep-by-rep strip), your recent
/// sessions, and a chat with the on-device coach for anything else.
///
/// The first few reviews are free; after that a free user sees that a new
/// review is ready and can unlock it — the card says so itself, there is no
/// banner and no popup.
struct CoachView: View {
    @EnvironmentObject private var stats: StatsStore
    @EnvironmentObject private var storeManager: StoreManager
    @EnvironmentObject private var router: AppRouter

    private var reports: [FormReport] { stats.latestReportPerExercise }

    /// A review's correction is free if the review is among the first
    /// `freeCoachReports` ever. Praise is never locked — there is nothing
    /// to hold back.
    private func isLocked(_ report: FormReport) -> Bool {
        guard !storeManager.hasProFeatures, !report.tip.isPraise else { return false }
        let index = stats.formReports.firstIndex(of: report) ?? 0
        return index >= StoreManager.freeCoachReports
    }

    /// The cards to show in full size. Pro: the latest review of every
    /// exercise. Free: the same, except that locked reviews collapse into
    /// the history list — apart from the newest one, which keeps its card
    /// (and the one unlock on the page). One ask, not a wall of them.
    private var cards: [FormReport] {
        var keptLocked = false
        return reports.filter { report in
            guard isLocked(report) else { return true }
            if keptLocked { return false }
            keptLocked = true
            return true
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    header
                    if reports.isEmpty {
                        emptyState
                    } else {
                        ForEach(cards) { report in
                            CoachReportCard(report: report, locked: isLocked(report)) {
                                router.paywall = .coach
                            }
                        }
                        if stats.formReports.count > cards.count {
                            history
                        }
                    }
                    askCard
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .background(AppBackdrop(tint: CoachTheme.cyan))
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            TabTitle(title: L("Coach"), subtitle: subtitle)
            EnergyOrbView(size: 44)
                .frame(width: 66, height: 66)
        }
        .padding(.horizontal, 4)
    }

    /// Quietly says how many free reviews are still to come — the only
    /// mention of the free allowance anywhere, and only while it applies.
    private var subtitle: String {
        if !storeManager.hasProFeatures {
            let left = storeManager.freeCoachReportsLeft(reportsOnRecord: stats.formReports.count)
            if left == 1 { return L("Your next review is on the house.") }
            if left > 1 { return L("Your next %d reviews are on the house.", left) }
        }
        return L("One clear tip after every workout.")
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Text("🎯").font(.system(size: 50))
            Text(L("No reviews yet"))
                .font(.title3.weight(.heavy))
            Text(L("Finish a workout and your coach tells you the one thing to fix, and what you nailed."))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button { router.startPractice(.pushup, store: storeManager) } label: {
                Text(L("Try push-ups now"))
            }
            .buttonStyle(BubbleButtonStyle(compact: true))
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .bubbleCard(cornerRadius: 28, padding: 24)
    }

    /// The last few sessions, one line each (newest first).
    private var history: some View {
        VStack(alignment: .leading, spacing: 10) {
            BubbleHeader(emoji: "🗓️", title: L("Recent sessions"))
            ForEach(Array(stats.formReports.suffix(8).reversed())) { report in
                HStack(spacing: 10) {
                    ExerciseBadge(exercise: report.exercise, size: 30, animated: false)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(report.exercise.title)
                            .font(.subheadline.weight(.bold))
                        Text(report.amountText + " · " + CoachReportCard.relative(report.date))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let score = report.score {
                        Text(report.grade)
                            .font(.caption.weight(.heavy))
                            .foregroundStyle(CoachReportCard.scoreTint(score))
                    }
                }
            }
        }
        .bubbleCard()
    }

    /// Chat with the on-device coach — free, private, and optional.
    private var askCard: some View {
        NavigationLink {
            CoachChatScreen()
        } label: {
            HStack(spacing: 12) {
                EmojiIcon(emoji: "💬", tint: CoachTheme.cyan)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Ask your coach"))
                        .font(.body.weight(.bold))
                        .foregroundStyle(.primary)
                    Text(L("Form, routines, motivation. Runs on your phone."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.tertiary)
            }
            .bubbleCard(cornerRadius: 22, padding: 14)
            .contentShape(RoundedRectangle(cornerRadius: 22))
        }
        .buttonStyle(.plain)
    }
}

/// The chat, pushed from the Coach tab. Shows a friendly fallback when
/// Apple Intelligence isn't available.
struct CoachChatScreen: View {
    @EnvironmentObject private var stats: StatsStore

    var body: some View {
        Group {
            if #available(iOS 26.0, *), Intelligence.isAvailable {
                CoachChatView(context: Self.context(from: stats))
            } else {
                unavailable
            }
        }
        .navigationTitle(L("Ask your coach"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
    }

    /// What the coach knows about the user's recent training, so "how do I
    /// fix my squat?" gets an answer about THEIR squat.
    static func context(from stats: StatsStore) -> String {
        let lines = stats.latestReportPerExercise.prefix(5).map { report in
            "\(report.exercise.rawValue): \(report.amountText), score \(report.score ?? 0)/100, note: \(report.tip.rawValue)"
        }
        return lines.isEmpty ? "" : "The user's most recent sessions — " + lines.joined(separator: "; ") + "."
    }

    private var unavailable: some View {
        ZStack {
            AppBackdrop(tint: CoachTheme.cyan)
            VStack(spacing: 18) {
                EnergyOrbView(size: 64)
                    .saturation(0.35)
                    .opacity(0.8)
                Text(L("Chat isn't available on this iPhone"))
                    .font(.headline)
                Text(Intelligence.unavailableReason)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 36)
                Text(L("Your workout reviews still work: they come from the camera, not from chat."))
                    .font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 36)
            }
            .padding()
        }
    }
}

// MARK: - Chat (iOS 26+)

@available(iOS 26.0, *)
private struct CoachChatView: View {
    @StateObject private var model: CoachModel

    init(context: String) {
        _model = StateObject(wrappedValue: CoachModel(context: context))
    }

    var body: some View {
        ZStack {
            AppBackdrop(tint: CoachTheme.cyan)

            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 12) {
                            ForEach(model.messages) { msg in
                                MessageBubble(message: msg).id(msg.id)
                            }
                            if model.isThinking {
                                thinkingRow.id("thinking")
                            }
                        }
                        .padding()
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .onChange(of: model.messages.count) { _, _ in
                        withAnimation { proxy.scrollTo(model.messages.last?.id, anchor: .bottom) }
                    }
                    .onChange(of: model.isThinking) { _, thinking in
                        if thinking {
                            withAnimation { proxy.scrollTo("thinking", anchor: .bottom) }
                        }
                    }
                }

                inputBar
            }
        }
    }

    private var thinkingRow: some View {
        HStack(spacing: 8) {
            EnergyOrbView(size: 18, isExcited: true)
            Text(L("Thinking…"))
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(.leading, 2)
    }

    // MARK: Input bar

    private var hasText: Bool {
        !model.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var inputBar: some View {
        HStack(alignment: .bottom, spacing: 4) {
            TextField(L("Ask your coach anything…"), text: $model.input, axis: .vertical)
                .lineLimit(1...5)
                .padding(.leading, 16)
                .padding(.vertical, 9)

            trailingButton
                .padding(.trailing, 5)
                .padding(.bottom, 4)
        }
        .background(
            Capsule(style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(coachEdgeGradient, lineWidth: 1)
                )
        )
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private var trailingButton: some View {
        if model.isThinking {
            ProgressView()
                .tint(.cyan)
                .frame(width: 30, height: 30)
        } else if hasText {
            Button {
                model.send()
            } label: {
                Image(systemName: "arrow.up")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(coachGradient))
                    .shadow(color: .cyan.opacity(0.45), radius: 6)
            }
            .accessibilityLabel(L("Send"))
        }
    }
}

@available(iOS 26.0, *)
private struct MessageBubble: View {
    let message: CoachModel.Message

    var body: some View {
        HStack {
            if message.role == .user { Spacer(minLength: 40) }

            if message.role == .user {
                Text(message.text)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(coachGradient,
                                in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .foregroundStyle(.white)
                    .shadow(color: .blue.opacity(0.25), radius: 5, y: 2)
            } else {
                Text(message.text)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial,
                                in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(coachEdgeGradient, lineWidth: 1)
                    )
                    .foregroundStyle(.primary)
            }

            if message.role == .coach { Spacer(minLength: 40) }
        }
    }
}

@available(iOS 26.0, *)
@MainActor
final class CoachModel: ObservableObject {
    struct Message: Identifiable {
        enum Role { case user, coach }
        let id = UUID()
        let role: Role
        var text: String
    }

    @Published var messages: [Message] = [
        Message(role: .coach, text: L("Hey! I'm your on-device coach 💪 Ask me anything: workouts, form, motivation, nutrition basics, or whatever's on your mind."))
    ]
    @Published var input = ""
    @Published var isThinking = false

    #if canImport(FoundationModels)
    /// The session's system prompt names the reply language explicitly. A
    /// session's instructions are fixed at creation, so when the user changes
    /// the app language, `send()` rebuilds the session — that is how the
    /// "system prompt" gets edited to say "respond in <new language>".
    /// Because the small on-device model sometimes ignores the instruction,
    /// every reply is verified with the system language recognizer and, only
    /// when it came back in the wrong language, run through the translation
    /// filter (`Intelligence.translate`) before display.
    private var sessionLanguage = AppLanguage.current
    private lazy var session: LanguageModelSession = Self.makeSession(for: sessionLanguage, context: context)

    private static func makeSession(for language: AppLanguage, context: String) -> LanguageModelSession {
        let instructions = """
        You are a friendly, encouraging fitness and wellness coach inside \
        Wakeout, an alarm app that makes people do an exercise (push-ups, \
        squats, jumping jacks, planks, sit-ups, lunges, high knees, burpees) \
        to turn the alarm off. Help with workouts, form, motivation, habits, \
        and general questions, in a warm, upbeat, concise tone. Give \
        concrete, safe, widely accepted advice; never invent measurements. \
        You are not a doctor or dietitian — for pain, injury or medical \
        concerns, gently suggest seeing a professional. \(context)
        The user may write in any language; read and understand their message in \
        whatever language it arrives in, but ALWAYS write your reply in \
        \(language.promptName), and only \(language.promptName).
        """
        return LanguageModelSession(instructions: instructions)
    }
    #endif

    /// A line about the user's recent sessions, folded into the system
    /// prompt (see `CoachChatScreen.context`).
    private let context: String

    init(context: String = "") {
        self.context = context
    }

    func send() {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isThinking else { return }
        messages.append(Message(role: .user, text: text))
        input = ""
        isThinking = true

        #if canImport(FoundationModels)
        // Language changed? Rebuild the session so its system prompt names
        // the new reply language.
        if AppLanguage.current != sessionLanguage {
            sessionLanguage = AppLanguage.current
            session = Self.makeSession(for: sessionLanguage, context: context)
        }
        #endif

        Task {
            defer { isThinking = false }
            #if canImport(FoundationModels)
            do {
                let language = AppLanguage.current
                var reply = try await session.respond(to: text).content
                // Safety net: only if the model ignored the language
                // instruction, run the reply through the translation filter.
                if language != .en, !Intelligence.isWritten(in: language, reply) {
                    reply = await Intelligence.translate(reply, to: language)
                }
                messages.append(Message(role: .coach, text: reply))
            } catch {
                messages.append(Message(role: .coach,
                    text: L("Sorry, I couldn't answer that one. Mind rephrasing?")))
            }
            #endif
        }
    }
}
