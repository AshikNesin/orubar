import AppKit
import ApplicationServices

/// Opens a menu bar item's own menu. A hidden item sits off-screen, where its menu would open
/// off-screen too, so the sequence is: reveal the bar, wait for the item to land on-screen, click it,
/// and hide the bar again once whatever it opened has gone away.
///
/// "Whatever it opened" is found by looking at the window list: any menu, popover or panel that
/// appears after the click and was not there before. This works the same for menus, popovers and
/// system items whose panel belongs to another process, none of which reliably post Accessibility
/// notifications. The list is only checked while such a session is running.
final class MenuBarInvoker {
    /// How long a click may take to show something before the bar hides again anyway.
    private static let openGrace: TimeInterval = 1.5
    private static let pollInterval: TimeInterval = 0.25
    /// Last resort for a panel that never goes away.
    private static let fallbackDelay: TimeInterval = 300

    private struct Window {
        let id: CGWindowID
        let bounds: CGRect
        let description: String
    }

    private let hider: MenuBarHider
    private var session = 0
    private var monitor: Any?
    private var timer: Timer?
    private var baseline: Set<CGWindowID> = []
    private var opened: [Window] = []
    private var sawWindow = false
    private var clickedAt = Date.distantPast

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
        baseline = Set(Self.windows().map(\.id))
        if shouldRehide { watchForDismissal() }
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
        if rightClick || ProcessInfo.processInfo.environment["ORUBAR_DEBUG_SYNTHETIC"] != nil {
            Self.syntheticClick(at: centre, right: rightClick)
            return
        }
        // AXPress can block until the menu closes, so it runs off the main thread with a short timeout.
        // A timeout means the menu is open; only a real refusal falls back to a synthetic click.
        let element = item.element
        DispatchQueue.global(qos: .userInteractive).async {
            AXUIElementSetMessagingTimeout(element, 0.4)
            let result = AXUIElementPerformAction(element, kAXPressAction as CFString)
            Shared.log("press result: \(result.rawValue)")
            let refused: [AXError] = [.actionUnsupported, .notImplemented, .invalidUIElement, .failure, .attributeUnsupported]
            if refused.contains(result) {
                DispatchQueue.main.async { Self.syntheticClick(at: centre, right: false) }
            }
        }
    }

    /// Clicks at a point (global display coordinates) and puts the cursor back where it was.
    /// The pointer has to arrive first and the button has to stay down for a moment: a press and
    /// release posted in the same instant, with no move, is ignored by the menu bar.
    private static func syntheticClick(at point: CGPoint, right: Bool) {
        let saved = CGEvent(source: nil)?.location
        let source = CGEventSource(stateID: .hidSystemState)
        let button: CGMouseButton = right ? .right : .left
        func post(_ type: CGEventType, at location: CGPoint) {
            CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: location, mouseButton: button)?
                .post(tap: .cghidEventTap)
        }
        post(.mouseMoved, at: point)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            post(right ? .rightMouseDown : .leftMouseDown, at: point)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) {
                post(right ? .rightMouseUp : .leftMouseUp, at: point)
                guard let saved else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { CGWarpMouseCursorPosition(saved) }
            }
        }
    }

    // MARK: Re-hiding

    private func watchForDismissal() {
        opened = []
        sawWindow = false
        clickedAt = Date()

        let timer = Timer(timeInterval: Self.pollInterval, repeats: true) { [weak self] _ in self?.check() }
        timer.tolerance = 0.05
        // Common modes: the timer must keep firing while a menu is being tracked.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer

        // A click away from what the item opened (and away from the menu bar, where the user may be
        // going for a neighbouring icon) means they are done.
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self, !MenuBarHider.isInMenuBar(NSEvent.mouseLocation) else { return }
            if let point = CGEvent(source: nil)?.location, self.opened.contains(where: { $0.bounds.contains(point) }) { return }
            // The click may be what closes a popover; let the next check see that, then hide.
            self.sawWindow = true
            self.opened = []
        }
    }

    private func check() {
        let elapsed = Date().timeIntervalSince(clickedAt)
        let now = Self.windows().filter { !baseline.contains($0.id) }
        if !now.isEmpty {
            if !sawWindow || now.map(\.id) != opened.map(\.id) { Shared.log("opened: \(now.map(\.description))") }
            sawWindow = true
            opened = now
            if elapsed > Self.fallbackDelay { finish() }
        } else if sawWindow || elapsed > Self.openGrace {
            finish()
        }
    }

    /// Stops waiting on a menu. Returns true if the bar was being held open for one, in which case
    /// hiding it again is now the caller's job.
    @discardableResult
    func cancel() -> Bool {
        let pending = timer != nil
        session += 1
        stopWatching()
        return pending
    }

    private func finish() {
        guard timer != nil else { return }
        Shared.log("re-hiding")
        stopWatching()
        hider.hide()
    }

    private func stopWatching() {
        timer?.invalidate()
        timer = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        opened = []
    }

    /// On-screen windows above the normal level that belong to other apps: menus, popovers, panels.
    private static func windows() -> [Window] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return [] }
        let me = getpid()
        return list.compactMap { window in
            guard let id = window[kCGWindowNumber as String] as? CGWindowID,
                  let layer = window[kCGWindowLayer as String] as? Int, layer > 0,
                  (window[kCGWindowOwnerPID as String] as? pid_t) != me,
                  (window[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let dictionary = window[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dictionary as CFDictionary),
                  bounds.width >= 40, bounds.height >= 20 else { return nil }
            return Window(id: id, bounds: bounds,
                          description: "\(window[kCGWindowOwnerName as String] as? String ?? "?") layer \(layer) \(Int(bounds.width))×\(Int(bounds.height))")
        }
    }
}
