import AppKit
import Carbon.HIToolbox

/// A global shortcut: virtual key code plus Carbon modifier flags.
struct HotKey: Equatable {
    var keyCode: UInt32
    var modifiers: UInt32

    static let standard = HotKey(keyCode: UInt32(kVK_Space), modifiers: UInt32(optionKey | shiftKey))

    static func load() -> HotKey {
        let d = UserDefaults.standard
        guard d.object(forKey: Shared.Key.hotKeyCode) != nil else { return .standard }
        return HotKey(keyCode: UInt32(d.integer(forKey: Shared.Key.hotKeyCode)),
                      modifiers: UInt32(d.integer(forKey: Shared.Key.hotKeyModifiers)))
    }

    func save() {
        let d = UserDefaults.standard
        d.set(Int(keyCode), forKey: Shared.Key.hotKeyCode)
        d.set(Int(modifiers), forKey: Shared.Key.hotKeyModifiers)
    }

    static func carbonModifiers(_ flags: NSEvent.ModifierFlags) -> UInt32 {
        var m = 0
        if flags.contains(.control) { m |= controlKey }
        if flags.contains(.option) { m |= optionKey }
        if flags.contains(.shift) { m |= shiftKey }
        if flags.contains(.command) { m |= cmdKey }
        return UInt32(m)
    }

    var cocoaModifiers: NSEvent.ModifierFlags {
        var f: NSEvent.ModifierFlags = []
        if modifiers & UInt32(controlKey) != 0 { f.insert(.control) }
        if modifiers & UInt32(optionKey) != 0 { f.insert(.option) }
        if modifiers & UInt32(shiftKey) != 0 { f.insert(.shift) }
        if modifiers & UInt32(cmdKey) != 0 { f.insert(.command) }
        return f
    }

    /// For example "⌥⇧Space".
    var displayString: String {
        var s = ""
        if modifiers & UInt32(controlKey) != 0 { s += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { s += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { s += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { s += "⌘" }
        return s + HotKey.keyName(keyCode)
    }

    /// Key equivalent for showing the shortcut next to a menu item, when it can be expressed as one.
    var menuKeyEquivalent: String? {
        if keyCode == UInt32(kVK_Space) { return " " }
        let name = HotKey.keyName(keyCode)
        return name.count == 1 && HotKey.special[Int(keyCode)] == nil ? name.lowercased() : nil
    }

    private static let special: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
        kVK_Escape: "⎋", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18",
        kVK_F19: "F19", kVK_F20: "F20",
    ]

    static func keyName(_ code: UInt32) -> String {
        if let s = special[Int(code)] { return s }
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
            return "Key \(code)"
        }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        var deadKeys: UInt32 = 0
        var length = 0
        var chars = [UniChar](repeating: 0, count: 4)
        let status = data.withUnsafeBytes { bytes -> OSStatus in
            guard let layout = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return -1 }
            return UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                                  OptionBits(1 << kUCKeyTranslateNoDeadKeysBit), &deadKeys, chars.count, &length, &chars)
        }
        guard status == noErr, length > 0 else { return "Key \(code)" }
        return String(utf16CodeUnits: chars, count: length).uppercased()
    }
}

/// Registers one global shortcut with Carbon. No event tap, no permission, nothing running while idle.
final class HotKeyManager {
    var handler: (() -> Void)?
    private var ref: EventHotKeyRef?
    private var installed = false

    @discardableResult
    func register(_ hotKey: HotKey) -> Bool {
        unregister()
        if !installed {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, userData in
                guard let userData else { return noErr }
                Unmanaged<HotKeyManager>.fromOpaque(userData).takeUnretainedValue().handler?()
                return noErr
            }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), nil)
            installed = true
        }
        let id = EventHotKeyID(signature: 0x4F72_4272 /* "OrBr" */, id: 1)
        return RegisterEventHotKey(hotKey.keyCode, hotKey.modifiers, id, GetApplicationEventTarget(), 0, &ref) == noErr
    }

    func unregister() {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
    }
}
