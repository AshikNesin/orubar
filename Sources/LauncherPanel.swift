import AppKit
import ApplicationServices

/// The Spotlight-style search panel. It is built when opened and released when closed, so it costs
/// nothing while idle. It never activates OruBar: the user's frontmost app stays frontmost, which
/// matters because the next step is a click in that app's menu bar.
final class Launcher: NSObject, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    private enum Layout {
        static let width: CGFloat = 440
        static let searchHeight: CGFloat = 52
        static let rowHeight: CGFloat = 40
        static let footerHeight: CGFloat = 28
        static let listPadding: CGFloat = 6
        static let maxRows = 7
        static let radius: CGFloat = 14
    }

    private struct Row {
        var item: MenuBarItem?
        var title: String
        var detail = ""
        var tag = ""
        var icon: NSImage?
        var selectable = true
    }

    var onActivate: ((MenuBarItem, _ rightClick: Bool) -> Void)?
    var onSettings: (() -> Void)?
    /// Called just before the panel appears. macOS 27 removes hidden items from Accessibility
    /// entirely, so the app shows the bar for as long as the launcher is open.
    var onOpen: (() -> Void)?
    /// `activating` is true when an item was chosen, in which case the bar must stay shown for the click.
    var onClose: ((_ activating: Bool) -> Void)?
    /// Right edge of OruBar's divider; items left of it are hidden.
    var hiddenBoundary: (() -> CGFloat?)?

    private var panel: KeyPanel?
    private var field: NSTextField!
    private var table: LauncherTable!
    private var listHeight: NSLayoutConstraint!
    private var rows: [Row] = []
    private var items: [MenuBarItem] = []
    /// Which items sat left of the divider at the last scan. Kept from the scan, not worked out
    /// live: while the bar is still sliding open the frames are in between two layouts.
    private var hiddenKeys: Set<String> = []
    /// Whether the selection is the user's choice; if not, a refreshed list selects its first row.
    private var userSelected = false
    private var top: CGFloat = 0
    private var closedAt = Date.distantPast
    private var outsideMonitor: Any?
    private var scanID = 0

    var isOpen: Bool { panel != nil }

    /// `anchor` is the control icon's frame when opened by clicking it; nil centres on the cursor's screen.
    func toggle(anchor: NSRect?) {
        if isOpen {
            close()
        } else if Date().timeIntervalSince(closedAt) > 0.25 {
            // Clicking the icon while open first closes the panel (it loses key); don't reopen it.
            open(anchor: anchor)
        }
    }

    func close(activating: Bool = false) {
        guard let panel else { return }
        self.panel = nil
        scanID += 1
        closedAt = Date()
        if let outsideMonitor { NSEvent.removeMonitor(outsideMonitor) }
        outsideMonitor = nil
        panel.delegate = nil
        panel.orderOut(nil)
        field = nil
        table = nil
        listHeight = nil
        rows = []
        onClose?(activating)
    }

    // MARK: Opening

    private func open(anchor: NSRect?) {
        userSelected = false
        onOpen?()
        let panel = buildPanel()
        self.panel = panel
        rebuildRows()
        place(panel, anchor: anchor)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(field)

        outsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Shared.log("click outside the launcher")
            self?.close()
        }

        // Show the last-known list immediately, then replace it once the revealed bar has settled.
        // The second pass catches items that were slow to come back.
        guard AXIsProcessTrusted() else { return }
        scanID += 1
        for delay in [0.3, 0.9] { scan(after: delay, id: scanID) }
    }

    /// Fills the list ahead of the first open, so it never starts empty.
    func prime(completion: @escaping () -> Void) {
        guard AXIsProcessTrusted() else { return completion() }
        MenuBarScanner.scan { [weak self] found in
            if let self, self.items.isEmpty {
                let boundary = self.hiddenBoundary?() ?? .greatestFiniteMagnitude
                self.hiddenKeys = Set(found.filter { $0.frame.minX < boundary }.map(\.key))
                self.items = found
                Shared.log("primed with \(found.count) items")
            }
            completion()
        }
    }

    private func scan(after delay: TimeInterval, id: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.isOpen, self.scanID == id else { return }
            MenuBarScanner.scan { [weak self] found in
                guard let self, self.isOpen, self.scanID == id else { return }
                Shared.log("scan found \(found.count) items: \(found.map { "\($0.name)@\(Int($0.frame.minX))" })")
                // A scan that ran before the bar finished reappearing must not shrink a good list.
                guard found.count >= self.items.count || delay > 0.5 else { return }
                let boundary = self.hiddenBoundary?() ?? .greatestFiniteMagnitude
                self.hiddenKeys = Set(found.filter { $0.frame.minX < boundary }.map(\.key))
                self.items = found
                self.rebuildRows(selecting: self.userSelected ? self.selectedRow?.item?.key : nil)
            }
        }
    }

    private func place(_ panel: NSPanel, anchor: NSRect?) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(anchor?.origin ?? mouse, $0.frame, false) } ?? NSScreen.main
        guard let screen else { return }
        let visible = screen.visibleFrame
        var x = visible.midX - Layout.width / 2
        top = visible.minY + visible.height * 0.78
        if let anchor {
            x = anchor.maxX - Layout.width
            top = anchor.minY - 6
        }
        x = min(max(x, visible.minX + 8), visible.maxX - Layout.width - 8)
        resize(x: x)
    }

    private func resize(x: CGFloat? = nil) {
        guard let panel, let content = panel.contentView else { return }
        let visibleRows = max(1, min(rows.count, Layout.maxRows))
        listHeight.constant = CGFloat(visibleRows) * Layout.rowHeight + Layout.listPadding * 2
        content.layoutSubtreeIfNeeded()
        let height = content.fittingSize.height
        panel.setFrame(NSRect(x: x ?? panel.frame.minX, y: top - height, width: Layout.width, height: height), display: true)
    }

    // MARK: Rows

    private func rebuildRows(selecting key: String? = nil) {
        guard isOpen else { return }
        let query = field.stringValue

        if !AXIsProcessTrusted() {
            rows = [Row(item: nil, title: "Grant Accessibility access…",
                        detail: "Needed to open items",
                        icon: NSImage(systemSymbolName: "lock.shield", accessibilityDescription: nil))]
        } else {
            // Hidden items first; within each group, nearest to the icon first.
            let hidden = items.filter { hiddenKeys.contains($0.key) }
            let visible = items.filter { !hiddenKeys.contains($0.key) }.sorted { $0.frame.minX < $1.frame.minX }
            let ranked = FuzzyMatcher.rank(query, hidden + visible) { $0.searchText }
            rows = ranked.map { item in
                Row(item: item, title: item.name, detail: item.detail,
                    tag: hiddenKeys.contains(item.key) ? "" : "Visible", icon: item.icon)
            }
            if rows.isEmpty {
                rows = [Row(item: nil, title: items.isEmpty ? "Looking for menu bar items…" : "No matches", selectable: false)]
            }
        }

        table.reloadData()
        let index = key.flatMap { key in rows.firstIndex { $0.item?.key == key } } ?? 0
        select(index)
        resize()
    }

    private var selectedRow: Row? {
        guard let table, rows.indices.contains(table.selectedRow) else { return nil }
        return rows[table.selectedRow]
    }

    private func select(_ index: Int) {
        guard rows.indices.contains(index), rows[index].selectable else {
            table.deselectAll(nil)
            return
        }
        table.selectRowIndexes([index], byExtendingSelection: false)
        table.scrollRowToVisible(index)
    }

    private func moveSelection(by delta: Int) {
        guard !rows.isEmpty else { return }
        userSelected = true
        let current = table.selectedRow < 0 ? (delta > 0 ? -1 : rows.count) : table.selectedRow
        select((current + delta + rows.count) % rows.count)
    }

    private func activate(row index: Int, rightClick: Bool) {
        guard rows.indices.contains(index), rows[index].selectable else { return }
        let row = rows[index]
        close(activating: row.item != nil)
        if let item = row.item {
            onActivate?(item, rightClick)
        } else {
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            if !AXIsProcessTrustedWithOptions(options), let url = URL(string: Shared.accessibilitySettings) {
                NSWorkspace.shared.open(url)
            }
        }
    }

    /// Debug only: type a query and choose the first result, as a user would.
    func debugPick(_ query: String) {
        guard isOpen else { return }
        field.stringValue = query
        rebuildRows()
        activate(row: 0, rightClick: false)
    }

    #if DEBUG_TOOLS
    var debugState: String {
        guard let panel else { return "launcher=closed" }
        let list = rows.enumerated().map { "\($0 == table.selectedRow ? "*" : "")\($1.title)\($1.detail.isEmpty ? "" : "/" + $1.detail)\($1.tag.isEmpty ? "" : "[v]")" }
        return "launcher=open key=\(panel.isKeyWindow) frame=\(panel.frame) query='\(field.stringValue)' rows=\(list)"
    }
    #endif

    // MARK: Keyboard

    func controlTextDidChange(_ obj: Notification) {
        Shared.log("query: \(field.stringValue)")
        userSelected = false
        rebuildRows()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveDown(_:)): moveSelection(by: 1)
        case #selector(NSResponder.moveUp(_:)): moveSelection(by: -1)
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertLineBreak(_:)):
            activate(row: table.selectedRow, rightClick: false)
        case #selector(NSResponder.cancelOperation(_:)):
            Shared.log("esc")
            close()
        case #selector(NSResponder.insertTab(_:)): moveSelection(by: 1)
        case #selector(NSResponder.insertBacktab(_:)): moveSelection(by: -1)
        default: return false
        }
        return true
    }

    /// ⌘ shortcuts. OruBar has no main menu while the launcher is key, so editing keys are routed here too.
    private func handleKeyEquivalent(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.contains(.command) else { return false }
        if event.keyCode == 36 || event.keyCode == 76 {
            activate(row: table.selectedRow, rightClick: true)
            return true
        }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case ",":
            close()
            onSettings?()
        case "a": NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: self)
        case "c": NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: self)
        case "x": NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: self)
        case "v": NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: self)
        default: break
        }
        return true
    }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        rows.indices.contains(row) && rows[row].selectable
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { LauncherRowView() }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("row")
        let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? LauncherCell) ?? LauncherCell(identifier: id)
        let data = rows[row]
        cell.configure(title: data.title, detail: data.detail, tag: data.tag, icon: data.icon, dimmed: !data.selectable)
        return cell
    }

    @objc private func rowClicked() { activate(row: table.clickedRow, rightClick: false) }

    func windowDidResignKey(_ notification: Notification) {
        Shared.log("launcher lost key: active=\(NSApp.isActive) keyWindow=\(String(describing: NSApp.keyWindow)) front=\(NSWorkspace.shared.frontmostApplication?.localizedName ?? "?") event=\(String(describing: NSApp.currentEvent?.type.rawValue))")
        close()
    }

    // MARK: Building

    private func buildPanel() -> KeyPanel {
        let panel = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: Layout.width, height: 200),
                             styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
                             backing: .buffered, defer: false)
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isMovable = false
        panel.animationBehavior = .none
        panel.delegate = self
        panel.keyEquivalentHandler = { [weak self] in self?.handleKeyEquivalent($0) ?? false }

        let glass = NSVisualEffectView()
        glass.material = .popover
        glass.blendingMode = .behindWindow
        glass.state = .active
        glass.maskImage = Self.maskImage(radius: Layout.radius)

        // Search row
        let glyph = NSImageView(image: NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil) ?? NSImage())
        glyph.symbolConfiguration = .init(pointSize: 17, weight: .regular)
        glyph.contentTintColor = .secondaryLabelColor
        field = NSTextField()
        field.placeholderString = "Search menu bar apps…"
        field.font = .systemFont(ofSize: 19, weight: .regular)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.delegate = self
        field.cell?.usesSingleLineMode = true
        field.cell?.isScrollable = true
        let search = NSStackView(views: [glyph, field])
        search.spacing = 10
        search.edgeInsets = NSEdgeInsets(top: 0, left: 18, bottom: 0, right: 18)

        // List
        table = LauncherTable()
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("main"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .plain
        table.backgroundColor = .clear
        table.rowHeight = Layout.rowHeight
        table.intercellSpacing = .zero
        table.allowsEmptySelection = true
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(rowClicked)
        table.onRightClick = { [weak self] in self?.activate(row: $0, rightClick: true) }
        table.onHover = { [weak self] in self?.userSelected = true }
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.drawsBackground = false
        // No scroller: with "always show scroll bars" it becomes a permanent dark strip. The selection
        // already shows where you are.
        scroll.hasVerticalScroller = false
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsets(top: Layout.listPadding, left: 0, bottom: Layout.listPadding, right: 0)

        // Footer
        let hints = NSTextField(labelWithString: "↩ Open     ⌘↩ Right-click     ⌘, Settings     esc Close")
        hints.font = .systemFont(ofSize: 11)
        hints.textColor = .secondaryLabelColor
        let footer = NSStackView(views: [hints])
        footer.edgeInsets = NSEdgeInsets(top: 0, left: 18, bottom: 0, right: 18)

        let stack = NSStackView(views: [search, Self.hairline(), scroll, Self.hairline(), footer])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        let border = BorderView(radius: Layout.radius)
        border.translatesAutoresizingMaskIntoConstraints = false
        glass.addSubview(stack)
        glass.addSubview(border)

        listHeight = scroll.heightAnchor.constraint(equalToConstant: Layout.rowHeight)
        var constraints = [
            stack.topAnchor.constraint(equalTo: glass.topAnchor),
            stack.bottomAnchor.constraint(equalTo: glass.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: glass.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: glass.trailingAnchor),
            stack.widthAnchor.constraint(equalToConstant: Layout.width),
            border.topAnchor.constraint(equalTo: glass.topAnchor),
            border.bottomAnchor.constraint(equalTo: glass.bottomAnchor),
            border.leadingAnchor.constraint(equalTo: glass.leadingAnchor),
            border.trailingAnchor.constraint(equalTo: glass.trailingAnchor),
            search.heightAnchor.constraint(equalToConstant: Layout.searchHeight),
            footer.heightAnchor.constraint(equalToConstant: Layout.footerHeight),
            listHeight!,
        ]
        for view in stack.arrangedSubviews {
            constraints.append(view.widthAnchor.constraint(equalTo: stack.widthAnchor))
        }
        NSLayoutConstraint.activate(constraints)

        panel.contentView = glass
        return panel
    }

    private static func hairline() -> NSView {
        let line = NSBox()
        line.boxType = .separator
        return line
    }

    /// Stretchable rounded-rectangle mask, the standard way to round a visual effect view.
    private static func maskImage(radius: CGFloat) -> NSImage {
        let side = radius * 2 + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}

/// Borderless panels refuse key status by default; this one needs it for typing.
private final class KeyPanel: NSPanel {
    var keyEquivalentHandler: ((NSEvent) -> Bool)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        keyEquivalentHandler?(event) == true || super.performKeyEquivalent(with: event)
    }
}

/// Follows the mouse with the selection and reports right-clicks. Never takes focus from the search field.
private final class LauncherTable: NSTableView {
    var onRightClick: ((Int) -> Void)?
    var onHover: (() -> Void)?
    private var tracking: NSTrackingArea?

    override var acceptsFirstResponder: Bool { false }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    /// Where the pointer was when the panel appeared. A panel that opens under a resting pointer
    /// must not let it pick a row; only real movement counts.
    var restingPointer = NSEvent.mouseLocation

    override func mouseMoved(with event: NSEvent) {
        let pointer = NSEvent.mouseLocation
        guard abs(pointer.x - restingPointer.x) > 2 || abs(pointer.y - restingPointer.y) > 2 else { return }
        restingPointer = NSPoint(x: -10_000, y: -10_000)
        let index = row(at: convert(event.locationInWindow, from: nil))
        guard index >= 0, index != selectedRow, delegate?.tableView?(self, shouldSelectRow: index) != false else { return }
        selectRowIndexes([index], byExtendingSelection: false)
        onHover?()
    }

    override func rightMouseDown(with event: NSEvent) {
        let index = row(at: convert(event.locationInWindow, from: nil))
        if index >= 0 { onRightClick?(index) }
    }
}

private final class LauncherRowView: NSTableRowView {
    override var isEmphasized: Bool { get { false } set {} }
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
    override func drawSelection(in dirtyRect: NSRect) {
        NSColor.labelColor.withAlphaComponent(0.1).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 8, dy: 1), xRadius: 8, yRadius: 8).fill()
    }
}

private final class LauncherCell: NSTableCellView {
    private let icon = NSImageView()
    private let title = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")
    private let tagLabel = NSTextField(labelWithString: "")

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        icon.imageScaling = .scaleProportionallyUpOrDown
        title.font = .systemFont(ofSize: 14)
        title.lineBreakMode = .byTruncatingTail
        detail.font = .systemFont(ofSize: 12)
        detail.textColor = .secondaryLabelColor
        detail.lineBreakMode = .byTruncatingTail
        tagLabel.font = .systemFont(ofSize: 11)
        tagLabel.textColor = .tertiaryLabelColor
        title.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        detail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        tagLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        tagLabel.setContentHuggingPriority(.required, for: .horizontal)
        title.setContentHuggingPriority(.defaultHigh, for: .horizontal)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let stack = NSStackView(views: [icon, title, detail, spacer, tagLabel])
        stack.spacing = 10
        stack.alignment = .centerY
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 22),
            icon.heightAnchor.constraint(equalToConstant: 22),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func configure(title: String, detail: String, tag: String, icon image: NSImage?, dimmed: Bool) {
        self.title.stringValue = title
        self.title.textColor = dimmed ? .secondaryLabelColor : .labelColor
        self.detail.stringValue = detail
        self.detail.isHidden = detail.isEmpty
        tagLabel.stringValue = tag
        tagLabel.isHidden = tag.isEmpty
        icon.image = image
        icon.isHidden = image == nil
        icon.contentTintColor = .secondaryLabelColor
    }
}

/// 1px inner hairline that adapts to light and dark appearance.
private final class BorderView: NSView {
    private let radius: CGFloat
    init(radius: CGFloat) {
        self.radius = radius
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.labelColor.withAlphaComponent(0.12).setStroke()
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
        path.lineWidth = 1
        path.stroke()
    }
}
