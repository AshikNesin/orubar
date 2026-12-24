import Foundation

/// Names shared across the app.
enum Shared {
    static let bundleID = "io.nesin.orubar"
    static let website = "https://github.com/AshikNesin/orubar"
    static let accessibilitySettings =
        "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"

    /// Diagnostics on stderr when launched with ORUBAR_DEBUG=1; silent otherwise.
    static let debug = ProcessInfo.processInfo.environment["ORUBAR_DEBUG"] != nil
    static func log(_ message: @autoclosure () -> String) {
        if debug { FileHandle.standardError.write(Data("[OruBar] \(message())\n".utf8)) }
    }

    enum Key {
        static let didFirstRun = "didFirstRun"
        static let hotKeyCode = "hotKeyCode"
        static let hotKeyModifiers = "hotKeyModifiers"
        /// Seed that last placed the hidden-state spacers beside the divider.
        static let spacerSeed = "spacerSeed"
    }
}
