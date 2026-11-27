import Foundation

// Just enough of the app for the audio pipeline to compile on its own.
struct AlarmSound {
    var fileName: String
    var isCustom = true
    var url: URL?
}

enum AlarmEngine {
    static func trace(_ line: @autoclosure () -> String) {}
}
