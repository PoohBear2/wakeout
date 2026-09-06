import Foundation
// (Localization: titles/nouns go through L() so they follow the app language.)

/// The kind of exercise an alarm's challenge requires.
///
/// Only pushups exist today; the enum is kept (and persisted on `Alarm`) so
/// a second exercise can be added without a data migration.
enum Exercise: String, Codable, CaseIterable, Identifiable {
    case pushup

    var id: String { rawValue }

    /// Lower-case noun for sentences, e.g. "Do 10 pushups".
    var noun: String {
        switch self {
        case .pushup: return L("pushups")
        }
    }
}
