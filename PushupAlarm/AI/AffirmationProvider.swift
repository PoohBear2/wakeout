import Foundation

/// Supplies a fresh, uplifting affirmation for every notification.
///
/// Prefers **on-device AI-generated** lines (pooled in advance, since a scheduled
/// notification's text must be baked in at schedule time — no code runs when it
/// fires). Falls back to a large curated set so messages stay varied and positive
/// on devices without Apple Intelligence, or before the first pool is generated.
@MainActor
final class AffirmationProvider {
    static let shared = AffirmationProvider()

    private let defaults = UserDefaults.standard
    private let targetPool = 20
    /// True while a generation task is in flight, so rapid `replenish()`
    /// calls don't spawn several concurrent model sessions.
    private var replenishing = false

    /// One AI pool per language, so generated lines always match the user's
    /// in-app language. English keeps the original key (preserves any
    /// existing pool).
    private func poolKey(for language: AppLanguage) -> String {
        language == .en ? "affirmations.pool.v1"
                        : "affirmations.pool.v1.\(language.rawValue)"
    }

    /// Curated fallback affirmations (used when AI is unavailable / pool empty).
    private let fallback: [String] = [
        "You've got this, one rep at a time.",
        "Get up. Your future self is already proud.",
        "Small effort now, big win all day.",
        "The hardest part is standing up. Go.",
        "You're stronger than your snooze button.",
        "Rise and grind, you were built for this.",
        "Every rep is a promise you keep to yourself.",
        "Morning you is unstoppable. Prove it.",
        "Discipline now, freedom later. Let's move.",
        "You don't have to feel like it. Just start.",
        "One push, then another. That's how you win.",
        "Today starts with you choosing to show up.",
        "Your body is ready. Give it the green light.",
        "Champions get up. So do you.",
        "Beat the bed. Own the morning.",
        "You're two minutes from feeling amazing.",
        "Strong mornings build strong days.",
        "No excuses, just reps. You've got this.",
        "The floor is waiting. Go earn your day.",
        "You're capable of more than you think, show it.",
        "Wake the beast. Do the reps.",
        "Progress loves people who get up.",
        "Make this morning one you're proud of.",
        "Fifteen seconds of courage, then push.",
        "You started this to become stronger. Keep going.",
        "Your streak is counting on you. Rise up.",
        "Feet on the floor, mind in the game.",
        "The best days start with a little sweat.",
        "You can rest when the reps are done.",
        "Be the person who did it anyway.",
        "Up and at it, momentum starts now.",
        "This is the moment. Make it count.",
        "Your goals don't hit snooze. Neither do you.",
        "One strong choice sets the whole day.",
        "You're already awake. Now be unstoppable.",
        "Earn that first cup of coffee. Push.",
        "Tiny habit, huge payoff. Let's go.",
        "You showed up yesterday, do it again.",
        "Strength is a habit. Build it now.",
        "Go get the win that's waiting for you.",
    ]

    private init() {}

    /// A fresh affirmation for a notification body, always in the user's
    /// current language: consumes one AI-pooled line for that language if
    /// available, otherwise falls back to that language's curated set.
    func next() -> String {
        let language = AppLanguage.current
        let key = poolKey(for: language)
        var pool = defaults.stringArray(forKey: key) ?? []
        if !pool.isEmpty {
            let line = pool.removeFirst()
            defaults.set(pool, forKey: key)
            return line
        }
        if language != .en,
           let lines = Self.localizedFallback[language],
           let line = lines.randomElement() {
            return line
        }
        return fallback.randomElement() ?? "You've got this."
    }

    /// Curated affirmations per non-English language.
    private static let localizedFallback: [AppLanguage: [String]] = [
        .es: [
            "Tú puedes, una repetición a la vez.",
            "Levántate. Tu futuro yo ya está orgulloso.",
            "Pequeño esfuerzo ahora, gran victoria todo el día.",
            "Eres más fuerte que el botón de posponer.",
            "La disciplina de hoy es la libertad de mañana.",
            "Empieza aunque no tengas ganas. Solo empieza.",
            "Las mañanas fuertes construyen días fuertes.",
            "Haz de esta mañana una de la que estés orgulloso.",
        ],
        .fr: [
            "Tu peux le faire, une répétition à la fois.",
            "Lève-toi. Ton futur toi est déjà fier.",
            "Petit effort maintenant, grande victoire toute la journée.",
            "Tu es plus fort que le bouton snooze.",
            "La discipline d'aujourd'hui, c'est la liberté de demain.",
            "Pas besoin d'en avoir envie. Commence, c'est tout.",
            "Les matins forts font les journées fortes.",
            "Fais de ce matin une fierté.",
        ],
        .de: [
            "Du schaffst das, eine Wiederholung nach der anderen.",
            "Steh auf. Dein zukünftiges Ich ist schon stolz.",
            "Kleine Mühe jetzt, großer Sieg den ganzen Tag.",
            "Du bist stärker als die Schlummertaste.",
            "Disziplin heute ist Freiheit morgen.",
            "Du musst keine Lust haben. Fang einfach an.",
            "Starke Morgen bauen starke Tage.",
            "Mach diesen Morgen zu einem, auf den du stolz bist.",
        ],
        .pt: [
            "Você consegue, uma repetição de cada vez.",
            "Levanta. Seu eu do futuro já está orgulhoso.",
            "Pequeno esforço agora, grande vitória o dia todo.",
            "Você é mais forte que o botão de soneca.",
            "Disciplina hoje é liberdade amanhã.",
            "Não precisa estar com vontade. Só comece.",
            "Manhãs fortes constroem dias fortes.",
            "Faça desta manhã um orgulho.",
        ],
        .zh: [
            "你可以的，一次一个俯卧撑。",
            "起来吧,未来的你已经为你骄傲。",
            "现在小小的努力,换来一整天的胜利。",
            "你比贪睡按钮更强大。",
            "今天的自律,是明天的自由。",
            "不必等有动力,开始就好。",
            "强大的早晨造就强大的一天。",
            "让今天的早晨成为你的骄傲。",
        ],
        .ja: [
            "君ならできる、1回ずつ積み重ねよう。",
            "起きよう。未来の自分がもう誇りに思っている。",
            "今の小さな努力が、一日の大きな勝利になる。",
            "君はスヌーズボタンより強い。",
            "今日の規律は明日の自由。",
            "やる気は要らない。まず始めよう。",
            "強い朝が強い一日をつくる。",
            "誇れる朝にしよう。",
        ],
        .hi: [
            "तुम कर सकते हो, एक-एक रेप करके।",
            "उठो। भविष्य का तुम अभी से गर्वित है।",
            "अभी थोड़ी मेहनत, पूरे दिन की जीत।",
            "तुम स्नूज़ बटन से ज़्यादा मज़बूत हो।",
            "आज का अनुशासन, कल की आज़ादी।",
            "मन न भी हो, बस शुरू करो।",
            "मज़बूत सुबहें मज़बूत दिन बनाती हैं।",
            "इस सुबह को अपने गर्व की सुबह बनाओ।",
        ],
    ]

    /// Top up the current language's AI pool in the background, generating
    /// in that language. No-op if the model is unavailable or the pool is
    /// already full. Safe to call often.
    func replenish() {
        let language = AppLanguage.current
        let key = poolKey(for: language)
        let current = defaults.stringArray(forKey: key)?.count ?? 0
        guard !replenishing, current < targetPool, Intelligence.isAvailable else { return }
        let need = targetPool - current
        replenishing = true
        Task { [weak self] in
            guard let self else { return }
            defer { self.replenishing = false }
            let lines = await Intelligence.affirmations(count: need, language: language)
            guard !lines.isEmpty else { return }
            var pool = self.defaults.stringArray(forKey: key) ?? []
            pool.append(contentsOf: lines)
            self.defaults.set(Array(pool.prefix(self.targetPool * 2)), forKey: key)
        }
    }
}
