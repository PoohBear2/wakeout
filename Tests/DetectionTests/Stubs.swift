import Foundation

// The app's L() looks strings up in the translation table; tests only need
// the English key back.
func L(_ key: String) -> String { key }
func L(_ key: String, _ args: CVarArg...) -> String { String(format: key, arguments: args) }
