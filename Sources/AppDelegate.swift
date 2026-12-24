import AppKit

/// Wires the pieces together. Everything here is event-driven: after launch the app does nothing
/// until the shortcut fires or its icon is clicked.
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let hider = MenuBarHider()
    private lazy var invoker = MenuBarInvoker(hider: hider)
    private let launcher = Launcher()
    private let hotKeys = HotKeyManager()
    private let settings = SettingsWindow()
    /// True while the bar is shown only because the launcher is open.
    private var revealedForLauncher = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        // A second copy would add a second divider and fight over the shortcut.
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: Shared.bundleID)
            .filter { $0.processIdentifier != getpid() }
        if !others.isEmpty {
            NSApp.terminate(nil)
            return
        }

        buildMainMenu()
        Shared.log("accessibility trusted: \(AXIsProcessTrusted())")

        hider.onClick = { [weak self] type, flags in self?.iconClicked(type, flags) }
        launcher.hiddenBoundary = { [weak self] in self?.hider.boundary }
        hider.whileShown = { [weak self] done in
            guard let self else { return done() }
            self.launcher.prime(completion: done)
        }
        launcher.onOpen = { [weak self] in
            guard let self else { return }
            // Whatever was holding the bar open before, the launcher takes over and hides it on close.
            if self.hider.isArranging { self.hider.endArrange() }
            let pending = self.invoker.cancel()
            self.revealedForLauncher = self.hider.isHidden || pending
            self.hider.reveal()
        }
        launcher.onClose = { [weak self] activating in
            guard let self, !activating, self.revealedForLauncher else { return }
            self.hider.hide()
        }
        launcher.onActivate = { [weak self] item, rightClick in
            guard let self else { return }
            self.invoker.activate(item, rightClick: rightClick, rehide: self.revealedForLauncher)
        }
        launcher.onSettings = { [weak self] in self?.settings.show() }
        settings.onArrange = { [weak self] in self?.hider.beginArrange(showHint: false) }
        settings.onHotKeyChange = { [weak self] in self?.hotKeys.register($0) }
        settings.onRecording = { [weak self] recording in
            if recording { self?.hotKeys.unregister() } else { self?.hotKeys.register(.load()) }
        }

        hotKeys.handler = { [weak self] in self?.launcher.toggle(anchor: nil) }
        if Shared.debug { installDebugSignals() }
        #if DEBUG_TOOLS
        DebugTools.install { [weak self] in self?.debugCommand($0) }
        #endif
        hotKeys.register(.load())

        // First launch: show everything once and explain how to keep items visible.
        let defaults = UserDefaults.standard
        let firstRun = !defaults.bool(forKey: Shared.Key.didFirstRun)
        defaults.set(true, forKey: Shared.Key.didFirstRun)
        hider.start(arrangeFirst: firstRun)
    }

    /// Opening the app again (Finder, Spotlight) while it runs shows Settings.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        settings.show()
        return false
    }

    private func iconClicked(_ type: NSEvent.EventType, _ flags: NSEvent.ModifierFlags) {
        if type == .rightMouseUp || flags.contains(.control) {
            launcher.close()
            hider.popUp(statusMenu())
        } else if flags.contains(.option) {
            launcher.close()
            hider.toggleArrange()
        } else {
            if hider.isArranging { hider.endArrange() }
            launcher.toggle(anchor: hider.controlFrame)
        }
    }

    /// With ORUBAR_DEBUG set, `kill -USR1` toggles the launcher and `kill -USR2` toggles arrange mode,
    /// so the UI can be driven from a script without Accessibility permission.
    private var debugSources: [DispatchSourceSignal] = []
    private func installDebugSignals() {
        for (number, action) in [(SIGUSR1, { [weak self] in
            self?.launcher.toggle(anchor: nil)
            // ORUBAR_DEBUG_PICK=<query> then chooses the first match, to exercise the click path.
            guard let query = ProcessInfo.processInfo.environment["ORUBAR_DEBUG_PICK"] else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self?.launcher.debugPick(query) }
        } as () -> Void),
                                 (SIGUSR2, { [weak self] in self?.hider.toggleArrange() })] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler(handler: action)
            source.resume()
            debugSources.append(source)
        }
    }

    #if DEBUG_TOOLS
    private func debugCommand(_ parts: [String]) {
        let argument = parts.count > 1 ? parts[1] : ""
        switch parts.first ?? "" {
        case "hotkey":
            let hotKey = HotKey.load()
            DebugTools.key(CGKeyCode(hotKey.keyCode), flags: CGEventFlags(rawValue: UInt64(hotKey.cocoaModifiers.rawValue)))
        case "key":
            let words = argument.split(separator: " ")
            DebugTools.key(CGKeyCode(words.first.flatMap { UInt16($0) } ?? 0), flags: DebugTools.flags(argument))
        // Typing is only sent while the launcher has the keyboard, so a test can never type into
        // whatever app the person at the machine is using.
        case "type", "enter":
            guard launcher.debugState.contains("key=true") else { return Shared.log("skipped: launcher is not key") }
            if parts[0] == "type" { DebugTools.type(argument) } else { DebugTools.key(36, flags: DebugTools.flags(argument)) }
        case "click":
            if let point = DebugTools.point(argument) {
                DebugTools.click(point, right: argument.contains("right"), flags: DebugTools.flags(argument))
            }
        case "move": if let point = DebugTools.point(argument) { DebugTools.move(point) }
        case "icon":
            // Cocoa frame → global display coordinates.
            guard let frame = hider.controlFrame, let primary = NSScreen.screens.first else { return }
            DebugTools.click(CGPoint(x: frame.midX, y: primary.frame.maxY - frame.midY),
                             right: argument.contains("right"), flags: DebugTools.flags(argument))
        case "settings": settings.show()
        case "state":
            Shared.log("state: hidden=\(hider.isHidden) arranging=\(hider.isArranging) \(launcher.debugState) settings=\(settings.debugState)")
        default: Shared.log("unknown debug command")
        }
    }
    #endif

    // MARK: Menus

    private func statusMenu() -> NSMenu {
        let menu = NSMenu()
        let hotKey = HotKey.load()
        let open = menu.addItem(withTitle: "Open Launcher", action: #selector(openLauncher), keyEquivalent: hotKey.menuKeyEquivalent ?? "")
        open.keyEquivalentModifierMask = hotKey.menuKeyEquivalent == nil ? [] : hotKey.cocoaModifiers
        menu.addItem(withTitle: hider.isArranging ? "Hide Items Again" : "Temporarily Show All",
                     action: #selector(toggleArrange), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit OruBar", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        for item in menu.items where item.action != #selector(NSApplication.terminate(_:)) { item.target = self }
        return menu
    }

    /// Hidden main menu so ⌘W and the editing shortcuts work in the settings window.
    private func buildMainMenu() {
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let root = NSMenuItem()
        root.submenu = appMenu
        let main = NSMenu()
        main.addItem(root)
        NSApp.mainMenu = main
    }

    @objc private func openLauncher() { launcher.toggle(anchor: hider.controlFrame) }
    @objc private func toggleArrange() { hider.toggleArrange() }
    @objc private func openSettings() { settings.show() }
}
