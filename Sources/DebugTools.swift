#if DEBUG_TOOLS
import AppKit

/// Test-only input driver, compiled in by `make testbuild` and never part of a release.
/// It lets a script press real keys and click real pixels through OruBar's own Accessibility
/// grant, so the hotkey, typing and status item clicks can be exercised end to end:
///
///     build/obj/dbg "hotkey"        build/obj/dbg "type tail"        build/obj/dbg "key 36"
enum DebugTools {
    static let channel = Notification.Name("io.nesin.orubar.debug")

    static func install(handler: @escaping ([String]) -> Void) {
        DistributedNotificationCenter.default().addObserver(forName: channel, object: nil, queue: .main) { note in
            guard let command = note.object as? String else { return }
            Shared.log("debug: \(command)")
            handler(command.split(separator: " ", maxSplits: 1).map(String.init))
        }
    }

    static func flags(_ text: String) -> CGEventFlags {
        var flags: CGEventFlags = []
        if text.contains("cmd") { flags.insert(.maskCommand) }
        if text.contains("opt") { flags.insert(.maskAlternate) }
        if text.contains("ctrl") { flags.insert(.maskControl) }
        if text.contains("shift") { flags.insert(.maskShift) }
        return flags
    }

    static func key(_ code: CGKeyCode, flags: CGEventFlags = []) {
        let source = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)
            event?.flags = flags
            event?.post(tap: .cghidEventTap)
        }
    }

    /// US-layout key codes; enough for search queries.
    private static let codes: [Character: CGKeyCode] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13,
        "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "9": 25, "7": 26,
        "8": 28, "0": 29, "o": 31, "u": 32, "i": 34, "p": 35, "l": 37, "j": 38, "k": 40, "n": 45, "m": 46, " ": 49,
    ]

    static func type(_ text: String) {
        for (index, character) in text.lowercased().enumerated() {
            guard let code = codes[character] else { continue }
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(index) * 0.04) { key(code) }
        }
    }

    /// Point in global display coordinates (origin top-left).
    static func click(_ point: CGPoint, right: Bool = false, flags: CGEventFlags = []) {
        let source = CGEventSource(stateID: .hidSystemState)
        let button: CGMouseButton = right ? .right : .left
        CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)?
            .post(tap: .cghidEventTap)
        // Hold a real Option key, as a person would.
        let option = flags.contains(.maskAlternate)
        if option { CGEvent(keyboardEventSource: source, virtualKey: 58, keyDown: true)?.post(tap: .cghidEventTap) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            for type in right ? [CGEventType.rightMouseDown, .rightMouseUp] : [.leftMouseDown, .leftMouseUp] {
                let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: button)
                event?.flags = flags
                event?.post(tap: .cghidEventTap)
            }
            if option {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    CGEvent(keyboardEventSource: source, virtualKey: 58, keyDown: false)?.post(tap: .cghidEventTap)
                }
            }
        }
    }

    static func move(_ point: CGPoint) {
        CGEvent(mouseEventSource: CGEventSource(stateID: .hidSystemState), mouseType: .mouseMoved,
                mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
    }

    static func point(_ text: String) -> CGPoint? {
        let parts = text.split(separator: " ").compactMap { Double($0) }
        return parts.count >= 2 ? CGPoint(x: parts[0], y: parts[1]) : nil
    }
}
#endif
