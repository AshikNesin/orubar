import AppKit
import ApplicationServices

/// Opens a menu bar item's own menu. A hidden item sits off-screen, where its menu would open
/// off-screen too, so the sequence is: reveal the bar, wait for the item to land on-screen, click it,
/// and hide the bar again once its menu has closed.
///
/// Nothing here polls while a menu is open. The re-hide is driven by an Accessibility notification
/// from the owning app, by the next click elsewhere, or by a one-shot fallback timer.
final class MenuBarInvoker {
    private static let fallbackDelay: TimeInterval = 60

    private let hider: MenuBarHider
    private var session = 0
    private var observer: AXObserver?
    private var monitor: Any?
    private var fallback: DispatchWorkItem?
    private var openMenus = 0

    init(hider: MenuBarHider) { self.hider = hider }

    /// `rehide` says the bar is only shown for this activation and should collapse again afterwards.
    func activate(_ item: MenuBarItem, rightClick: Bool, rehide: Bool) {
        stopWatching()
        session += 1
        let current = session
        AXUIElementSetMessagingTimeout(item.element, 0.25)
        let shouldRehide = rehide || hider.isHidden
        hider.reveal()

        // Give the bar a moment to lay out; until then items report where they used to be, or nothing.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.waitUntilOnScreen(item.element, attemptsLeft: 12, previous: nil) { frame in
                guard let self, self.session == current else { return }
                if frame != nil {
                    return self.proceed(item, frame: frame, session: current, rightClick: rightClick, shouldRehide: shouldRehide)
                }
                // The reference came from an earlier scan and went stale while the item was hidden.
                MenuBarScanner.scan { found in
                    let fresh = found.first { $0.key == item.key }
                    let frame = fresh.flatMap { AX.frame($0.element) }.flatMap { AX.isOnScreen($0) ? $0 : nil }
                    self.proceed(fresh ?? item, frame: frame, session: current, rightClick: rightClick, shouldRehide: shouldRehide)
                }
            }
        }
    }

    private func proceed(_ item: MenuBarItem, frame: CGRect?, session current: Int, rightClick: Bool, shouldRehide: Bool) {
        guard session == current else { return }
        guard let frame else {
            // Usually too many items to fit, so this one stayed behind the notch or off the edge.
            Shared.log("could not bring \(item.name) on-screen")
            NSSound.beep()
            if shouldRehide { hider.hide() }
            return
        }
        Shared.log("clicking \(item.name) at \(frame)")
        if shouldRehide { watchForDismissal(pid: item.pid) }
        click(item, at: frame, rightClick: rightClick)
    }

    /// Calls back once the item reports the same on-screen frame twice in a row, or nil on timeout.
    private func waitUntilOnScreen(_ element: AXUIElement, attemptsLeft: Int, previous: CGRect?,
                                   completion: @escaping (CGRect?) -> Void) {
        let frame = AX.frame(element)
        if let frame, AX.isOnScreen(frame), frame == previous {
            completion(frame)
            return
        }
        guard attemptsLeft > 0 else {
            completion(nil)
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { [weak self] in
            self?.waitUntilOnScreen(element, attemptsLeft: attemptsLeft - 1, previous: frame, completion: completion)
        }
    }

    // MARK: Clicking

    private func click(_ item: MenuBarItem, at frame: CGRect, rightClick: Bool) {
        let centre = CGPoint(x: frame.midX, y: frame.midY)
        if rightClick {
            Self.syntheticClick(at: centre, right: true)
            return
        }
        // AXPress can block until the menu closes, so it runs off the main thread with a short timeout.
        // A timeout means the menu is open; only a real refusal falls back to a synthetic click.
        let element = item.element
        DispatchQueue.global(qos: .userInteractive).async {
            AXUIElementSetMessagingTimeout(element, 0.4)
            let result = AXUIElementPerformAction(element, kAXPressAction as CFString)
            let refused: [AXError] = [.actionUnsupported, .notImplemented, .invalidUIElement, .failure, .attributeUnsupported]
            if refused.contains(result) {
                DispatchQueue.main.async { Self.syntheticClick(at: centre, right: false) }
            }
        }
    }

    /// Clicks at a point (global display coordinates) and puts the cursor back where it was.
    private static func syntheticClick(at point: CGPoint, right: Bool) {
        let saved = CGEvent(source: nil)?.location
        let source = CGEventSource(stateID: .hidSystemState)
        let button: CGMouseButton = right ? .right : .left
        let down = CGEvent(mouseEventSource: source, mouseType: right ? .rightMouseDown : .leftMouseDown,
                           mouseCursorPosition: point, mouseButton: button)
        let up = CGEvent(mouseEventSource: source, mouseType: right ? .rightMouseUp : .leftMouseUp,
                         mouseCursorPosition: point, mouseButton: button)
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
        if let saved {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                CGWarpMouseCursorPosition(saved)
                CGAssociateMouseAndMouseCursorPosition(1)
            }
        }
    }

    // MARK: Re-hiding

    private func watchForDismissal(pid: pid_t) {
        openMenus = 0

        // 1. The owning app says its menu closed. Counting opens and closes keeps a closing submenu
        //    from being mistaken for the whole menu.
        var created: AXObserver?
        let callback: AXObserverCallback = { _, _, notification, refcon in
            guard let refcon else { return }
            let me = Unmanaged<MenuBarInvoker>.fromOpaque(refcon).takeUnretainedValue()
            me.menuEvent(opened: (notification as String) == (kAXMenuOpenedNotification as String))
        }
        if AXObserverCreate(pid, callback, &created) == .success, let created {
            let app = AXUIElementCreateApplication(pid)
            let refcon = Unmanaged.passUnretained(self).toOpaque()
            AXObserverAddNotification(created, app, kAXMenuOpenedNotification as CFString, refcon)
            AXObserverAddNotification(created, app, kAXMenuClosedNotification as CFString, refcon)
            CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .commonModes)
            observer = created
        }

        // 2. A click that is neither in the menu bar nor in one of the app's own windows (its menu or
        //    popover). Covers items that show a popover or window and never post a menu notification.
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self, !MenuBarHider.isInMenuBar(NSEvent.mouseLocation) else { return }
            if let point = CGEvent(source: nil)?.location, Self.point(point, isInWindowOf: pid) { return }
            self.finish()
        }

        // 3. Whatever happens, do not leave the bar revealed.
        let work = DispatchWorkItem { [weak self] in self?.finish() }
        fallback = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.fallbackDelay, execute: work)
    }

    private func menuEvent(opened: Bool) {
        Shared.log("menu \(opened ? "opened" : "closed")")
        openMenus += opened ? 1 : -1
        if openMenus <= 0 { finish() }
    }

    private func finish() {
        guard observer != nil || monitor != nil || fallback != nil else { return }
        Shared.log("re-hiding")
        stopWatching()
        // Let the menu finish closing before the bar shifts under it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [hider] in hider.hide() }
    }

    private func stopWatching() {
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        observer = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        fallback?.cancel()
        fallback = nil
    }

    private static func point(_ point: CGPoint, isInWindowOf pid: pid_t) -> Bool {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let windows = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return false }
        return windows.contains { window in
            guard (window[kCGWindowOwnerPID as String] as? pid_t) == pid,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { return false }
            return rect.contains(point)
        }
    }
}
