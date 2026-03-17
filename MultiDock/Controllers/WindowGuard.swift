import AppKit
import ApplicationServices

/// Monitors window resize events and adjusts windows that overlap the MultiDock panel.
/// Similar approach to uBar, DockX and other third-party docks.
final class WindowGuard {

    private var observers: [pid_t: AXObserver] = [:]
    private var panelHeight: CGFloat = 70
    private var panelBottomMargin: CGFloat = 8
    private var workspaceObservers: [NSObjectProtocol] = []
    private var pollTimer: Timer?

    /// Reserved height at bottom of each screen (panel height + margin)
    var reservedHeight: CGFloat {
        panelHeight + panelBottomMargin
    }

    init() {}

    deinit {
        stop()
    }

    // MARK: - Public

    func start(panelHeight: CGFloat, bottomMargin: CGFloat = 8) {
        self.panelHeight = panelHeight
        self.panelBottomMargin = bottomMargin

        // Watch for new/terminated apps
        let ws = NSWorkspace.shared.notificationCenter

        let launchObs = ws.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            self?.observeApp(app)
        }

        let termObs = ws.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            self?.removeObserver(for: app.processIdentifier)
        }

        workspaceObservers = [launchObs, termObs]

        // Observe all currently running regular apps
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            observeApp(app)
        }

        // Periodic poll as safety net (every 2 seconds) to catch windows that slip through
        pollTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            self?.adjustAllOverlappingWindows()
        }
    }

    func stop() {
        pollTimer?.invalidate()
        pollTimer = nil

        for (_, observer) in observers {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
        }
        observers.removeAll()

        for obs in workspaceObservers {
            NotificationCenter.default.removeObserver(obs)
        }
        workspaceObservers.removeAll()
    }

    func updatePanelHeight(_ height: CGFloat) {
        self.panelHeight = height
    }

    // MARK: - AX Observer

    private func observeApp(_ app: NSRunningApplication) {
        let pid = app.processIdentifier
        guard pid > 0, observers[pid] == nil else { return }

        var observer: AXObserver?
        let result = AXObserverCreate(pid, windowEventCallback, &observer)
        guard result == .success, let observer = observer else { return }

        let axApp = AXUIElementCreateApplication(pid)

        // Watch for window moved, resized, and created events
        let notifications: [String] = [
            kAXWindowResizedNotification,
            kAXWindowMovedNotification,
            kAXWindowCreatedNotification,
        ]

        for notification in notifications {
            AXObserverAddNotification(observer, axApp, notification as CFString, Unmanaged.passUnretained(self).toOpaque())
        }

        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
        observers[pid] = observer
    }

    private func removeObserver(for pid: pid_t) {
        guard let observer = observers.removeValue(forKey: pid) else { return }
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
    }

    // MARK: - Window Adjustment

    fileprivate func handleWindowEvent(_ element: AXUIElement) {
        // Small delay to let the window finish its resize/move animation
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            self?.adjustWindowIfNeeded(element)
        }
    }

    private func adjustWindowIfNeeded(_ axWindow: AXUIElement) {
        // Get window frame
        guard let position = axPointAttribute(axWindow, kAXPositionAttribute),
              let size = axSizeAttribute(axWindow, kAXSizeAttribute) else { return }

        // Skip tiny windows, dialogs, etc.
        guard size.width > 100 && size.height > 100 else { return }

        // Check if fullscreen
        var fullscreenRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(axWindow, "AXFullScreen" as CFString, &fullscreenRef) == .success,
           let isFullScreen = fullscreenRef as? Bool, isFullScreen {
            return
        }

        // Find which screen this window is on
        let mainScreenHeight = NSScreen.screens.first?.frame.height ?? 1080
        let nsWindowBottom = mainScreenHeight - position.y - size.height
        let nsWindowFrame = CGRect(x: position.x, y: nsWindowBottom, width: size.width, height: size.height)

        for screen in NSScreen.screens {
            let screenFrame = screen.frame
            let visibleFrame = screen.visibleFrame

            // Check if window is mostly on this screen
            let intersection = screenFrame.intersection(nsWindowFrame)
            guard !intersection.isNull else { continue }
            let overlap = intersection.width * intersection.height
            let windowArea = nsWindowFrame.width * nsWindowFrame.height
            guard windowArea > 0, overlap / windowArea > 0.3 else { continue }

            // Check if window's bottom edge overlaps with our reserved area
            let reservedBottom = screenFrame.minY + reservedHeight
            if nsWindowBottom < reservedBottom && nsWindowBottom >= screenFrame.minY - 5 {
                // Window overlaps our dock area — check if it looks like a "maximized" window
                // (height close to screen visible height, or bottom at screen bottom)
                let isNearScreenBottom = nsWindowBottom < screenFrame.minY + 20
                let isNearFullHeight = size.height > visibleFrame.height * 0.85

                if isNearScreenBottom || isNearFullHeight {
                    // Adjust: move bottom edge up above our panel
                    let newNsBottom = reservedBottom
                    let heightDelta = newNsBottom - nsWindowBottom
                    let newHeight = size.height - heightDelta

                    guard newHeight > 200 else { return } // Don't make windows too small

                    // Convert back to AX coordinates (top-left origin)
                    let newAXY = mainScreenHeight - (newNsBottom + newHeight)

                    var newPosition = CGPoint(x: position.x, y: newAXY)
                    var newSize = CGSize(width: size.width, height: newHeight)

                    if let axPos = AXValueCreate(.cgPoint, &newPosition) {
                        AXUIElementSetAttributeValue(axWindow, kAXPositionAttribute as CFString, axPos)
                    }
                    if let axSize = AXValueCreate(.cgSize, &newSize) {
                        AXUIElementSetAttributeValue(axWindow, kAXSizeAttribute as CFString, axSize)
                    }
                }
            }

            break // Found the screen, stop
        }
    }

    private func adjustAllOverlappingWindows() {
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            let axApp = AXUIElementCreateApplication(app.processIdentifier)
            var windowsRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &windowsRef) == .success,
                  let axWindows = windowsRef as? [AXUIElement] else { continue }

            for axWindow in axWindows {
                adjustWindowIfNeeded(axWindow)
            }
        }
    }

    // MARK: - AX Helpers

    private func axPointAttribute(_ element: AXUIElement, _ attribute: String) -> CGPoint? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        var point = CGPoint.zero
        AXValueGetValue(value as! AXValue, .cgPoint, &point)
        return point
    }

    private func axSizeAttribute(_ element: AXUIElement, _ attribute: String) -> CGSize? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        var size = CGSize.zero
        AXValueGetValue(value as! AXValue, .cgSize, &size)
        return size
    }
}

// MARK: - C Callback

private func windowEventCallback(
    observer: AXObserver,
    element: AXUIElement,
    notification: CFString,
    refcon: UnsafeMutableRawPointer?
) {
    guard let refcon = refcon else { return }
    let guard_ = Unmanaged<WindowGuard>.fromOpaque(refcon).takeUnretainedValue()
    guard_.handleWindowEvent(element)
}
