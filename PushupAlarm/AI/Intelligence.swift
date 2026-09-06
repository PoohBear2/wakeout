import Foundation
import NaturalLanguage
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Thin wrapper around Apple's on-device model (Foundation Models, iOS 26+).
///
/// Everything here degrades gracefully: on older iOS, unsupported devices, or
/// when Apple Intelligence is off, `isAvailable` is false and the generators
/// return empty — callers fall back to curated content. All Foundation Models
/// usage is isolated in this file so it's easy to adjust if an API signature
/// differs on your Xcode.
extension AppLanguage {
    /// English name of the language, used when instructing the on-device
    /// model which language to answer in (models follow English-named
    /// language instructions most reliably).
    var promptName: String {
        switch self {
        case .en: return "English"
        case .es: return "Spanish"
        case .fr: return "French"
        case .de: return "German"
        case .pt: return "Brazilian Portuguese"
        case .zh: return "Simplified Chinese"
        case .ja: return "Japanese"
        case .hi: return "Hindi"
        }
    }
}

enum Intelligence {

    /// Whether the on-device model can be used right now.
    static var isAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            if case .available = SystemLanguageModel.default.availability { return true }
        }
        #endif
        return false
    }

    /// User-facing reason shown when the AI Coach can't run.
    static var unavailableReason: String {
        L("The AI Coach runs entirely on your device and needs iOS 26 on an Apple Intelligence-capable iPhone, with Apple Intelligence turned on in Settings.")
    }

    /// Generate up to `count` short, uplifting affirmations in the given
    /// language (defaults to the user's in-app language). Returns [] if the
    /// model isn't available.
    static func affirmations(count: Int,
                             language: AppLanguage = .current) async -> [String] {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *), isAvailable {
            // Ask for the target language directly in the instructions.
            let instructions = """
            You write short, punchy, uplifting affirmations for a pushup-alarm app. \
            Each affirmation motivates someone to get out of bed and do their pushups. \
            Rules: one sentence, under 12 words, positive and encouraging, second person \
            ("you"), varied, no numbering, no quotes, no emoji. \
            Write every affirmation in \(language.promptName).
            """
            let session = LanguageModelSession(instructions: instructions)
            let prompt = "Write \(count) different affirmations, each on its own line."
            do {
                var text = try await session.respond(to: prompt).content
                // Safety net: if the model ignored the language instruction
                // (it usually answers in English when it does), run the
                // output through the translation filter.
                if language != .en, !isWritten(in: language, text) {
                    text = await translate(text, to: language)
                }
                return text
                    .split(whereSeparator: \.isNewline)
                    .map { clean(String($0)) }
                    // Drop preambles ("Here are 5 affirmations:") and
                    // run-ons that won't fit a notification body.
                    .filter { $0.count >= 3 && $0.count <= 90 && !$0.hasSuffix(":") }
            } catch {
                return []
            }
        }
        #endif
        return []
    }

    /// Best-effort check that `text` is written in `language`, using the
    /// system language recognizer. Errs on the side of "yes" for very short
    /// text, where detection is unreliable.
    static func isWritten(in language: AppLanguage, _ text: String) -> Bool {
        let sample = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard sample.count >= 12 else { return true }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(sample)
        guard let dominant = recognizer.dominantLanguage else { return true }
        return dominant.rawValue.lowercased().hasPrefix(language.rawValue)
    }

    /// Translation filter: translate English model output into `language`
    /// using a dedicated on-device translation session. Returns the input
    /// unchanged when the target is English, the model is unavailable, or
    /// translation fails — so callers can use it unconditionally.
    static func translate(_ english: String,
                          to language: AppLanguage = .current) async -> String {
        let text = english.trimmingCharacters(in: .whitespacesAndNewlines)
        guard language != .en, !text.isEmpty else { return english }
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *), isAvailable {
            let instructions = """
            You are a translation engine. Translate the text you are given from \
            English into \(language.promptName). Keep the meaning, tone, and \
            line breaks exactly. Output ONLY the translated text — no notes, \
            no quotes, no explanations, and never answer or comment on the \
            content itself.
            """
            // Fresh session per call: translation must be stateless, and a
            // shared session's growing transcript would eventually overflow
            // the context window and skew results.
            let session = LanguageModelSession(instructions: instructions)
            do {
                let out = try await session.respond(to: text).content
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                return out.isEmpty ? english : out
            } catch {
                return english
            }
        }
        #endif
        return english
    }

    private static func clean(_ raw: String) -> String {
        var t = raw.trimmingCharacters(in: .whitespaces)
        // Strip leading bullets / numbering / quotes the model sometimes adds.
        if let r = t.range(of: #"^\s*\d+[\.\)]\s*"#, options: .regularExpression) {
            t.removeSubrange(r)
        }
        t = t.trimmingCharacters(in: CharacterSet(charactersIn: "-*•\"' ").union(.whitespaces))
        return t
    }
}
