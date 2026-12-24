import AppKit
import ApplicationServices

/// One item in the menu bar, as reported by Accessibility.
struct MenuBarItem {
    let pid: pid_t
    let element: AXUIElement
    /// Name shown in the launcher: the app, or the item itself for system items.
    let name: String
    /// Extra label, only set when one app owns several items.
    let detail: String
    /// Frame in Accessibility coordinates (origin at the top-left of the primary display).
    let frame: CGRect
    let icon: NSImage?
    /// Stable enough to find the same item again after a rescan.
    let key: String

    var searchText: String { detail.isEmpty ? name : "\(name) \(detail)" }
}

/// Small typed wrappers around the Accessibility C API.
enum AX {
    static func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value
    }

    static func string(_ element: AXUIElement, _ attribute: String) -> String {
        (value(element, attribute) as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    static func element(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        guard let v = value(element, attribute), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }

    static func children(_ element: AXUIElement) -> [AXUIElement] {
        (value(element, kAXChildrenAttribute) as? [AXUIElement]) ?? []
    }

    static func frame(_ element: AXUIElement) -> CGRect? {
        guard let p = value(element, kAXPositionAttribute), CFGetTypeID(p) == AXValueGetTypeID(),
              let s = value(element, kAXSizeAttribute), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &origin), AXValueGetValue(s as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: origin, size: size)
    }

    /// True when the centre of a frame (Accessibility coordinates) is on some display.
    static func isOnScreen(_ frame: CGRect) -> Bool {
        var count: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &count)
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetActiveDisplayList(count, &displays, &count)
        let centre = CGPoint(x: frame.midX, y: frame.midY)
        return displays.prefix(Int(count)).contains { CGDisplayBounds($0).contains(centre) }
    }
}

/// Finds menu bar items on demand by asking each running app for its `AXExtrasMenuBar`.
/// This is the one discovery path that does not depend on how the OS hosts status item windows,
/// which differs between macOS 15 and later releases. It only runs when the launcher opens.
enum MenuBarScanner {
    private struct Raw {
        let appIndex: Int
        let element: AXUIElement
        let title: String
        let identifier: String
        let frame: CGRect
    }

    /// Scans in the background and calls back on the main thread, items ordered right to left.
    static func scan(completion: @escaping ([MenuBarItem]) -> Void) {
        let me = getpid()
        let apps = NSWorkspace.shared.runningApplications.filter { $0.processIdentifier != me && !$0.isTerminated }
        let pids = apps.map(\.processIdentifier)

        DispatchQueue.global(qos: .userInteractive).async {
            var found = [[Raw]](repeating: [], count: pids.count)
            let lock = NSLock()
            DispatchQueue.concurrentPerform(iterations: pids.count) { i in
                let raws = rawItems(pid: pids[i], appIndex: i)
                guard !raws.isEmpty else { return }
                lock.lock()
                found[i] = raws
                lock.unlock()
            }
            DispatchQueue.main.async {
                completion(found.flatMap { items(from: $0, apps: apps) }.sorted { $0.frame.minX > $1.frame.minX })
            }
        }
    }

    private static func rawItems(pid: pid_t, appIndex: Int) -> [Raw] {
        let app = AXUIElementCreateApplication(pid)
        // One hung app must not stall the scan.
        AXUIElementSetMessagingTimeout(app, 0.25)
        guard let bar = AX.element(app, "AXExtrasMenuBar") else { return [] }
        return AX.children(bar).compactMap { child in
            guard let frame = AX.frame(child), frame.width > 0, frame.height > 0 else { return nil }
            // macOS 27 wraps each system item in a group; the item inside carries the label and takes the press.
            var target = child
            if AX.string(child, kAXRoleAttribute) == "AXGroup",
               let inner = AX.children(child).first(where: { AX.string($0, kAXRoleAttribute) == "AXMenuBarItem" }) {
                target = inner
            }
            var title = AX.string(target, kAXTitleAttribute)
            if title.isEmpty { title = AX.string(target, kAXDescriptionAttribute) }
            // "Wi‑Fi, connected, 3 bars" → "Wi‑Fi"
            if let comma = title.firstIndex(of: ",") { title = String(title[..<comma]) }
            return Raw(appIndex: appIndex, element: target, title: title,
                       identifier: AX.string(target, "AXIdentifier"), frame: frame)
        }
    }

    private static func items(from raws: [Raw], apps: [NSRunningApplication]) -> [MenuBarItem] {
        guard let first = raws.first else { return [] }
        let app = apps[first.appIndex]
        let appName = app.localizedName ?? app.bundleIdentifier ?? "Unknown"
        // Apple's hosts (Control Center, SystemUIServer, …) each carry many unrelated items.
        let isSystem = (app.bundleIdentifier ?? "").hasPrefix("com.apple.")

        return raws.enumerated().map { index, raw in
            let label = raw.title.isEmpty ? prettyIdentifier(raw.identifier) : raw.title
            // A fixed name wins: the input menu reports whichever of its menu items it showed last.
            let name = isSystem ? (systemNames[app.bundleIdentifier ?? ""] ?? (label.isEmpty ? appName : label)) : appName
            let detail = !isSystem && raws.count > 1 && label != appName ? label : ""
            let icon = (isSystem ? symbol(for: "\(raw.identifier) \(raw.title) \(app.bundleIdentifier ?? "")") : nil) ?? app.icon
            return MenuBarItem(pid: app.processIdentifier, element: raw.element, name: name, detail: detail,
                               frame: raw.frame, icon: icon,
                               key: "\(app.bundleIdentifier ?? appName)|\(raw.identifier)|\(raws.count > 1 ? index : 0)")
        }
    }

    /// System hosts whose single item has no label of its own.
    private static let systemNames = ["com.apple.TextInputMenuAgent": "Input Sources"]

    /// "com.apple.menuextra.wifi" → "Wifi"
    private static func prettyIdentifier(_ identifier: String) -> String {
        guard let last = identifier.split(separator: ".").last else { return "" }
        return last.prefix(1).uppercased() + last.dropFirst()
    }

    /// System items all share their host's app icon, so give the common ones a recognisable symbol.
    private static let symbols: [(String, String)] = [
        ("wifi", "wifi"), ("wi-fi", "wifi"), ("wi‑fi", "wifi"), ("battery", "battery.75percent"),
        ("bluetooth", "dot.radiowaves.left.and.right"), ("sound", "speaker.wave.2.fill"),
        ("volume", "speaker.wave.2.fill"), ("clock", "clock"), ("focus", "moon.fill"),
        ("nowplaying", "play.fill"), ("now-playing", "play.fill"), ("now playing", "play.fill"), ("screenmirroring", "rectangle.on.rectangle"),
        ("screen mirroring", "rectangle.on.rectangle"), ("keyboardbrightness", "light.max"),
        ("display", "display"), ("spotlight", "magnifyingglass"), ("siri", "mic.fill"),
        ("textinput", "keyboard"), ("input", "keyboard"), ("timemachine", "clock.arrow.circlepath"),
        ("time machine", "clock.arrow.circlepath"), ("vpn", "network"), ("airdrop", "dot.radiowaves.up.forward"),
        ("user", "person.crop.circle"), ("accessibility", "accessibility"),
        ("controlcenter", "switch.2"), ("control center", "switch.2"), ("bentobox", "switch.2"),
    ]

    private static func symbol(for text: String) -> NSImage? {
        let haystack = text.lowercased()
        guard let name = symbols.first(where: { haystack.contains($0.0) })?.1 else { return nil }
        return NSImage(systemSymbolName: name, accessibilityDescription: nil)
    }
}
