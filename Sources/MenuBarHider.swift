import AppKit

/// Owns OruBar's status items: the visible control icon and, to its left, a divider.
/// Everything left of the divider is hidden; everything right of it stays visible. Position is the
/// only source of truth, and macOS itself remembers where every item sits.
///
/// Hiding works by taking up the room the hidden items would need. Older systems lay a wide item
/// out by pushing its left neighbours off-screen. macOS 27 instead drops the leftmost items that no
/// longer fit, and ignores any single item wider than about half the display. A row of
/// medium-width spacers satisfies both: the divider widens and a few extra spacers appear on its
/// left, together wider than the screen. The extras only exist while hidden, so nothing can be
/// dragged in between them. Nothing runs in this process while the bar stays hidden.
final class MenuBarHider {
    private static let iconName = "OruBarIcon"
    private static let lineName = "OruBarLine"
    private static let dividerLength: CGFloat = 10
    private static let arrangeTimeout: TimeInterval = 30
    private static let settleDelay: TimeInterval = 0.12

    /// Left click, right click and ⌥-click on the control icon are routed by the app delegate.
    var onClick: ((NSEvent.EventType, NSEvent.ModifierFlags) -> Void)?

    private(set) var isHidden = false
    private(set) var isArranging = false

    private var icon: NSStatusItem!
    private var line: NSStatusItem!
    private var extras: [NSStatusItem] = []
    private var generation = 0
    private var monitors: [Any] = []
    private var timeout: DispatchWorkItem?
    private var hint: NSPopover?
    private var screenObserver: NSObjectProtocol?

    /// Frame of the control icon in screen coordinates.
    var controlFrame: NSRect? { icon.button?.window?.frame }

    /// Items whose left edge is left of this x are hidden (or would be, once the bar collapses).
    var boundary: CGFloat? {
        guard let frame = line.button?.window?.frame, frame.width > 0 else { return controlFrame?.minX }
        return frame.maxX
    }

    func start(arrangeFirst: Bool) {
        // Spacers left behind by a crash or a kill would otherwise keep stale saved positions.
        let defaults = UserDefaults.standard
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(Self.positionKey("OruBarSpacer")) {
            defaults.removeObject(forKey: key)
        }
        seed(Self.iconName, 1)
        seed(Self.lineName, 2)
        icon = makeItem(Self.iconName, length: NSStatusItem.squareLength)
        line = makeItem(Self.lineName, length: Self.dividerLength)
        applyRoles()

        // A display change alters how much room there is to fill.
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.isHidden else { return }
            self.reveal()
            self.hide()
        }

        // Status item windows have no frame until the bar has laid them out.
        after(0.4) { [self] in
            Shared.log("started: \(describe())")
            ensureOrder()
            if arrangeFirst { beginArrange(showHint: true) } else { hide() }
        }
    }

    // MARK: Hide / reveal

    func hide() {
        guard !isArranging, !isHidden else { return }
        let widths = NSScreen.screens.map(\.frame.width)
        let narrowest = widths.min() ?? 1440, widest = widths.max() ?? 1440
        // Stay well under the per-item limit, then use as many spacers as it takes to out-span the widest
        // display. Narrower spacers also tile closer to the app menus, which is where macOS 27 puts its
        // own "«" overflow marker.
        let spacer = max(200, min(narrowest / 2 - 40, 400)).rounded(.down)
        let count = Int((widest / spacer).rounded(.up)) + 1

        // The extras go immediately left of the divider: seed them just past its saved position.
        let base = UserDefaults.standard.double(forKey: Self.positionKey(Self.lineName))
        generation = (generation + 1) % 4
        extras = (1..<count).map { index in
            let name = "OruBarSpacer\(index)-\(generation)"
            seed(name, (base > 0 ? base : 2) + Double(index) * 0.001, overwrite: true)
            return makeItem(name, length: 1)
        }
        line.button?.image = nil
        isHidden = true
        // A spacer created at full width has nowhere to go and is left out of the bar entirely, so
        // each one is placed while narrow and widened once the bar has laid it out.
        let current = generation
        after(Self.settleDelay) { [self] in
            guard isHidden, generation == current else { return }
            line.length = spacer
            extras.forEach { $0.length = spacer }
            after(0.5) { [self] in Shared.log("hidden with \(count) × \(Int(spacer)): \(describe())") }
        }
    }

    func reveal() {
        guard isHidden else { return }
        for item in extras {
            let name = item.autosaveName ?? ""
            NSStatusBar.system.removeStatusItem(item)
            UserDefaults.standard.removeObject(forKey: Self.positionKey(name))
        }
        extras.removeAll()
        line.button?.image = Self.dividerImage
        line.length = Self.dividerLength
        isHidden = false
    }

    // MARK: Arrange mode

    func toggleArrange() {
        if isArranging { endArrange() } else { beginArrange(showHint: false) }
    }

    /// Shows every item so the user can ⌘-drag them across the divider. Ends on a click outside the
    /// menu bar, on Esc, or after a period without clicks in the bar.
    func beginArrange(showHint: Bool) {
        guard !isArranging else { return }
        reveal()
        isArranging = true

        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            guard let self else { return }
            if Self.isInMenuBar(NSEvent.mouseLocation) { self.restartTimeout() } else { self.endArrange() }
        }) { monitors.append(m) }
        // Key events from other apps only arrive once Accessibility is granted; harmless without it.
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            if event.keyCode == 53 { self?.endArrange() }
        }) { monitors.append(m) }
        restartTimeout()

        if showHint { after(0.3) { [self] in showHintPopover() } }
    }

    func endArrange() {
        guard isArranging else { return }
        isArranging = false
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        timeout?.cancel()
        timeout = nil
        hint?.close()
        hint = nil
        ensureOrder()
        hide()
    }

    private func restartTimeout() {
        timeout?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.endArrange() }
        timeout = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.arrangeTimeout, execute: work)
    }

    private func showHintPopover() {
        guard isArranging, let button = icon.button else { return }
        let label = NSTextField(wrappingLabelWithString:
            "Everything left of the thin line beside this icon gets hidden.\n\n"
            + "Hold ⌘ and drag the icons you want to keep to the right of the line.\n\n"
            + "Click anywhere else when you're done. ⌥-click this icon to arrange again later.")
        label.preferredMaxLayoutWidth = 260
        label.translatesAutoresizingMaskIntoConstraints = false
        let view = NSView()
        view.addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: view.topAnchor, constant: 14),
            label.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -14),
            label.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            label.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            label.widthAnchor.constraint(equalToConstant: 260),
        ])
        let controller = NSViewController()
        controller.view = view
        let popover = NSPopover()
        popover.contentViewController = controller
        popover.behavior = .applicationDefined
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        hint = popover
    }

    // MARK: Status items

    func popUp(_ menu: NSMenu) {
        icon.menu = menu
        icon.button?.performClick(nil)
        icon.menu = nil
    }

    private static func positionKey(_ name: String) -> String { "NSStatusItem Preferred Position \(name)" }

    /// A new status item appears at the far left unless the system finds a saved position for its
    /// name. Smaller values sit further right, so small seeds start OruBar at the right-hand end,
    /// where a first launch hides everything.
    private func seed(_ name: String, _ position: Double, overwrite: Bool = false) {
        let defaults = UserDefaults.standard
        if overwrite || defaults.object(forKey: Self.positionKey(name)) == nil {
            defaults.set(position, forKey: Self.positionKey(name))
        }
    }

    private func makeItem(_ name: String, length: CGFloat) -> NSStatusItem {
        let item = NSStatusBar.system.statusItem(withLength: length)
        item.autosaveName = name
        item.isVisible = true
        return item
    }

    /// The two permanent items are interchangeable, so if the user drags them out of order the
    /// roles simply swap. The icon is always the right-hand one and can never hide itself.
    /// Only meaningful while revealed: collapsed items report stale frames.
    private func ensureOrder() {
        guard !isHidden,
              let i = icon.button?.window?.frame, let l = line.button?.window?.frame,
              i.width > 0, l.width > 0, l.minX > i.minX else { return }
        Shared.log("divider was right of the icon: swapping roles")
        swap(&icon, &line)
        applyRoles()
    }

    private func applyRoles() {
        icon.length = NSStatusItem.squareLength
        if let button = icon.button {
            let image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: "OruBar")?
                .withSymbolConfiguration(.init(pointSize: 11, weight: .semibold))
            image?.isTemplate = true
            button.image = image
            button.target = self
            button.action = #selector(clicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.toolTip = "OruBar: click to search, ⌥-click to arrange, right-click for options"
            button.setAccessibilityLabel("OruBar")
        }
        line.length = Self.dividerLength
        if let button = line.button {
            button.image = Self.dividerImage
            button.target = nil
            button.action = nil
            button.toolTip = nil
            button.setAccessibilityLabel("OruBar divider")
        }
    }

    @objc private func clicked() {
        let event = NSApp.currentEvent
        onClick?(event?.type ?? .leftMouseUp, event?.modifierFlags ?? [])
    }

    private func describe() -> String {
        let i = icon.button?.window?.frame ?? .zero, l = line.button?.window?.frame ?? .zero
        return "icon x=\(i.minX) w=\(i.width), divider x=\(l.minX) w=\(l.width), extras \(extras.count)"
    }

    private static let dividerImage: NSImage = {
        let image = NSImage(size: NSSize(width: 2, height: 14), flipped: false) { rect in
            NSColor.black.withAlphaComponent(0.45).setFill()
            NSBezierPath(roundedRect: NSRect(x: 0.5, y: 0, width: 1, height: rect.height), xRadius: 0.5, yRadius: 0.5).fill()
            return true
        }
        image.isTemplate = true
        return image
    }()

    /// True when a point (Cocoa screen coordinates) lies in a display's menu bar strip.
    static func isInMenuBar(_ point: NSPoint) -> Bool {
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(point, $0.frame, false) }) else { return false }
        let height = max(NSStatusBar.system.thickness, screen.safeAreaInsets.top)
        return point.y >= screen.frame.maxY - height - 2
    }

    private func after(_ seconds: TimeInterval, _ work: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }
}
