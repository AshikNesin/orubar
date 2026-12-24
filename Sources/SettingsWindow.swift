import AppKit
import ApplicationServices
import Carbon.HIToolbox
import ServiceManagement

/// The one-pane settings window. Built when shown, released when closed.
final class SettingsWindow: NSObject, NSWindowDelegate {
    var onArrange: (() -> Void)?
    var onHotKeyChange: ((HotKey) -> Void)?
    /// Called while the recorder is listening, so the current shortcut doesn't fire mid-recording.
    var onRecording: ((Bool) -> Void)?

    private var window: NSWindow?
    private var loginBox: NSButton!
    private var accessLabel: NSTextField!
    private var accessButton: NSButton!
    private var accessButtons: NSStackView!
    private var refreshTimer: Timer?

    func show() {
        if window == nil { build() }
        refresh()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        refreshTimer?.invalidate()
        refreshTimer = nil
        window = nil
    }

    #if DEBUG_TOOLS
    var debugState: String {
        guard let window else { return "closed" }
        return "open frame=\(window.frame) key=\(window.isKeyWindow) access='\(accessLabel.stringValue)'"
    }
    #endif

    // MARK: UI

    private func build() {
        loginBox = NSButton(checkboxWithTitle: "Launch OruBar at login", target: self, action: #selector(toggleLogin))

        let recorder = ShortcutRecorder(hotKey: .load())
        recorder.onChange = { [weak self] in self?.onHotKeyChange?($0) }
        recorder.onRecording = { [weak self] in self?.onRecording?($0) }
        let shortcut = row("Launcher shortcut", recorder)

        accessLabel = NSTextField(labelWithString: "")
        accessButton = NSButton(title: "Open Accessibility Settings…", target: self, action: #selector(openAccessibility))
        accessButton.bezelStyle = .rounded
        accessButton.controlSize = .small
        // macOS does not always tell a running app that it has just been trusted.
        let relaunchButton = NSButton(title: "Relaunch OruBar", target: self, action: #selector(relaunch))
        relaunchButton.bezelStyle = .rounded
        relaunchButton.controlSize = .small
        relaunchButton.toolTip = "Use this if Accessibility is already turned on for OruBar"
        accessButtons = NSStackView(views: [accessButton, relaunchButton])
        accessButtons.spacing = 8
        let access = row("Accessibility", accessLabel)

        let arrange = NSButton(title: "Arrange Menu Bar Items…", target: self, action: #selector(arrangeItems))
        arrange.bezelStyle = .rounded
        let note = NSTextField(wrappingLabelWithString:
            "Everything left of the thin line beside OruBar's icon is hidden. Hold ⌘ and drag an icon to the right "
            + "of the line to keep it visible. You can also ⌥-click OruBar's icon to arrange.")
        note.textColor = .secondaryLabelColor
        note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        note.preferredMaxLayoutWidth = 340

        let footer = LinkButton(title: "Built by Nesin Technologies LLP", url: URL(string: Shared.website)!)

        let stack = NSStackView(views: [loginBox, shortcut, access, accessButtons, arrange, note, footer])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        stack.setCustomSpacing(8, after: access)
        stack.setCustomSpacing(18, after: accessButtons)
        stack.setCustomSpacing(8, after: arrange)
        stack.setCustomSpacing(16, after: note)
        for view in [shortcut, access] {
            view.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -40).isActive = true
        }

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: 10),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "OruBar"
        window.isReleasedWhenClosed = false
        window.contentView = stack
        window.delegate = self
        window.center()
        self.window = window

        // Picks up the permission as soon as it is granted in System Settings. Only runs while open.
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
    }

    private func row(_ title: String, _ trailing: NSView) -> NSStackView {
        let label = NSTextField(labelWithString: title)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let row = NSStackView(views: [label, spacer, trailing])
        row.spacing = 8
        return row
    }

    private func refresh() {
        let status = SMAppService.mainApp.status
        loginBox.state = (status == .enabled || status == .requiresApproval) ? .on : .off
        let trusted = AXIsProcessTrusted()
        accessLabel.stringValue = trusted ? "✓ Granted" : "Needed for the launcher"
        accessLabel.textColor = trusted ? .secondaryLabelColor : .systemOrange
        accessButtons.isHidden = trusted
    }

    // MARK: Actions

    @objc private func toggleLogin() {
        do {
            if loginBox.state == .on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSAlert(error: error).runModal()
        }
        refresh()
    }

    @objc private func openAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        if let url = URL(string: Shared.accessibilitySettings) { NSWorkspace.shared.open(url) }
    }

    @objc private func relaunch() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "sleep 0.6; /usr/bin/open \"$0\"", Bundle.main.bundlePath]
        try? task.run()
        NSApp.terminate(nil)
    }

    @objc private func arrangeItems() {
        window?.close()
        onArrange?()
    }
}

/// Click, then press a key combination. Esc cancels.
private final class ShortcutRecorder: NSButton {
    var onChange: ((HotKey) -> Void)?
    var onRecording: ((Bool) -> Void)?
    private var hotKey: HotKey
    private var recording = false

    init(hotKey: HotKey) {
        self.hotKey = hotKey
        super.init(frame: .zero)
        bezelStyle = .rounded
        setButtonType(.momentaryPushIn)
        target = self
        action = #selector(begin)
        title = hotKey.displayString
        widthAnchor.constraint(greaterThanOrEqualToConstant: 120).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var acceptsFirstResponder: Bool { true }

    @objc private func begin() {
        guard !recording else { return }
        recording = true
        title = "Type shortcut…"
        window?.makeFirstResponder(self)
        onRecording?(true)
    }

    private func end() {
        guard recording else { return }
        recording = false
        title = hotKey.displayString
        onRecording?(false)
    }

    override func resignFirstResponder() -> Bool {
        end()
        return super.resignFirstResponder()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard recording else { return super.performKeyEquivalent(with: event) }
        capture(event)
        return true
    }

    override func keyDown(with event: NSEvent) {
        if recording { capture(event) } else { super.keyDown(with: event) }
    }

    private func capture(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if event.keyCode == UInt16(kVK_Escape) && flags.isEmpty {
            end()
            return
        }
        // A bare key or Shift+key would swallow normal typing everywhere.
        guard !flags.intersection([.command, .option, .control]).isEmpty else {
            NSSound.beep()
            return
        }
        hotKey = HotKey(keyCode: UInt32(event.keyCode), modifiers: HotKey.carbonModifiers(flags))
        hotKey.save()
        end()
        onChange?(hotKey)
    }
}

/// Small secondary-coloured text link: pointing-hand cursor and underline on hover.
private final class LinkButton: NSButton {
    private let url: URL

    init(title: String, url: URL) {
        self.url = url
        super.init(frame: .zero)
        isBordered = false
        setButtonType(.momentaryChange)
        target = self
        action = #selector(openURL)
        toolTip = url.absoluteString
        setTitle(title, underlined: false)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // Borderless buttons pad their title; align the text with the labels above.
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets(top: 0, left: 2.5, bottom: 0, right: 2.5) }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    override func mouseEntered(with event: NSEvent) { setTitle(title, underlined: true) }
    override func mouseExited(with event: NSEvent) { setTitle(title, underlined: false) }

    private func setTitle(_ text: String, underlined: Bool) {
        attributedTitle = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
            .foregroundColor: NSColor.secondaryLabelColor,
            .underlineStyle: underlined ? NSUnderlineStyle.single.rawValue : 0,
        ])
    }

    @objc private func openURL() { NSWorkspace.shared.open(url) }
}
