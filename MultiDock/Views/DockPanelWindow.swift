import AppKit
import ApplicationServices

class DockPanelWindow: NSPanel {

    private(set) var targetScreen: NSScreen
    private var panelView: DockPanelView
    private var configuration: DockConfiguration
    private var windowMover: WindowMover?
    private var appLauncher: AppLauncher?
    var launcherManager: LauncherManager?
    private var windowPickerPanel: WindowPickerPanel?
    private var finderPickerPanel: FinderPickerPanel?
    private var pickerBundleId: String?
    /// Tracks the click cycle state per bundleId: "shown" → "maximized" → minimize
    private var clickState: [String: ClickState] = [:]

    enum ClickState {
        case shown      // Window was just shown/moved to screen
        case maximized  // Window was maximized
    }

    init(screen: NSScreen, configuration: DockConfiguration, appLauncher: AppLauncher) {
        self.targetScreen = screen
        self.configuration = configuration
        self.appLauncher = appLauncher
        self.panelView = DockPanelView(configuration: configuration)

        // Set available width for auto-shrink before first layout
        panelView.availableWidth = screen.visibleFrame.width
        panelView.rebuildItems()

        let panelFrame = Self.calculateFrame(for: screen, panelSize: panelView.frame.size)

        super.init(
            contentRect: panelFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        self.windowMover = WindowMover()
        self.windowMover?.dockPanelHeight = panelView.frame.height + 8

        configureWindow()
        setupContentView()
        panelView.delegate = self

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(configurationChanged),
            name: .dockConfigurationChanged,
            object: configuration
        )
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Configuration

    private func configureWindow() {
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isFloatingPanel = true
        hidesOnDeactivate = false
        hasShadow = true
        isOpaque = false
        backgroundColor = .clear
        isMovableByWindowBackground = false
        becomesKeyOnlyIfNeeded = true
        acceptsMouseMovedEvents = true
        ignoresMouseEvents = false
    }

    private func setupContentView() {
        let size = panelView.frame.size
        let backgroundView: NSView

        // Use Liquid Glass on macOS 26+
        if let glassClass = NSClassFromString("NSGlassEffectView") as? NSView.Type {
            let glassView = glassClass.init(frame: NSRect(origin: .zero, size: size))
            glassView.wantsLayer = true
            backgroundView = glassView
        } else {
            let effectView = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
            effectView.material = .hudWindow
            effectView.blendingMode = .behindWindow
            effectView.state = .active
            effectView.wantsLayer = true
            effectView.layer?.cornerRadius = 16
            effectView.layer?.masksToBounds = true
            backgroundView = effectView
        }

        panelView.frame.origin = .zero
        backgroundView.addSubview(panelView)

        contentView = backgroundView
    }

    // MARK: - Positioning

    static func calculateFrame(for screen: NSScreen, panelSize: NSSize) -> NSRect {
        let visibleFrame = screen.visibleFrame
        let x = visibleFrame.midX - panelSize.width / 2
        let y = visibleFrame.minY + 8
        return NSRect(x: x, y: y, width: panelSize.width, height: panelSize.height)
    }

    func repositionOnScreen() {
        let newFrame = Self.calculateFrame(for: targetScreen, panelSize: panelView.frame.size)
        setFrame(newFrame, display: true, animate: false)
    }

    // MARK: - Running Apps Update

    func updateRunningApps(_ bundleIds: Set<String>) {
        panelView.availableWidth = targetScreen.visibleFrame.width
        panelView.updateRunningApps(bundleIds)
        resizeToFitPanelView()
    }

    // MARK: - Config Change

    @objc private func configurationChanged() {
        panelView.availableWidth = targetScreen.visibleFrame.width
        panelView.rebuildItems()
        resizeToFitPanelView()
    }

    private func resizeToFitPanelView() {
        if let bgView = contentView {
            bgView.frame.size = panelView.frame.size
        }
        windowMover?.dockPanelHeight = panelView.frame.height + 8
        repositionOnScreen()
    }

    // Allow mouse events but don't steal app activation (nonactivatingPanel handles this)
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown {
            debugLog("Window.sendEvent: leftMouseDown at \(event.locationInWindow)")
        }
        super.sendEvent(event)
    }
}

// MARK: - DockPanelViewDelegate

extension DockPanelWindow: DockPanelViewDelegate {

    func panelView(_ panelView: DockPanelView, didClickItem item: DockItem, modifierFlags: NSEvent.ModifierFlags) {
        debugLog("Window.didClickItem: \(item.bundleId), pickerBundleId=\(pickerBundleId ?? "nil"), pickerPanel=\(windowPickerPanel != nil)")

        // If any picker is showing for this app, dismiss it and stop
        if pickerBundleId == item.bundleId && (windowPickerPanel != nil || finderPickerPanel != nil) {
            dismissWindowPicker()
            return
        }

        // If picker is showing for a different app, dismiss it first
        if windowPickerPanel != nil || finderPickerPanel != nil {
            dismissWindowPicker()
        }

        guard let appLauncher = appLauncher else { return }

        // Special handling for Finder — always show folder picker
        if item.bundleId == "com.apple.finder" {
            showFinderPicker(for: item)
            return
        }

        let isRunning = appLauncher.isRunning(bundleId: item.bundleId)

        if !isRunning {
            appLauncher.launch(item: item) { [weak self] in
                guard let self = self else { return }
                self.windowMover?.moveFirstWindow(bundleId: item.bundleId, to: self.targetScreen)
            }
            return
        }

        guard let windowMover = windowMover else { return }
        let windows = windowMover.getWindows(for: item.bundleId)

        if windows.isEmpty {
            // App is running but no standard windows (e.g. TextEdit file open dialog)
            // Use NSWorkspace.shared.open to bring it to front — works better than activate on macOS 26
            debugLog("  0 windows, opening app URL to bring to front")
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.openApplication(at: item.appURL, configuration: config)
            return
        }

        let optionPressed = modifierFlags.contains(.option)

        if windows.count == 1 || optionPressed {
            let win = windows[0]
            let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == item.bundleId })
            let onScreen = isWindowOnScreen(win, screen: targetScreen)

            debugLog("  single-window: minimized=\(win.isMinimized), active=\(app?.isActive ?? false), onScreen=\(onScreen), clickState=\(String(describing: clickState[item.bundleId])), title='\(win.title)'")

            if win.isMinimized {
                // Window is minimized -> restore it and move to this screen
                AXUIElementSetAttributeValue(win.axWindow, kAXMinimizedAttribute as CFString, false as CFTypeRef)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                    guard let self = self else { return }
                    self.windowMover?.moveWindow(win.axWindow, to: self.targetScreen)
                    appLauncher.activate(bundleId: item.bundleId)
                }
                clickState[item.bundleId] = .shown
            } else if app?.isActive == true && onScreen {
                // App is active and window is on this screen — use click cycle
                let state = clickState[item.bundleId]
                let alreadyMaximized = isWindowMaximized(win, screen: targetScreen)

                if state == .maximized || (state == .shown && alreadyMaximized) {
                    // 3rd click (or 2nd if already maximized) -> minimize
                    AXUIElementSetAttributeValue(win.axWindow, kAXMinimizedAttribute as CFString, true as CFTypeRef)
                    clickState.removeValue(forKey: item.bundleId)
                } else if state == .shown {
                    // 2nd click -> maximize
                    maximizeWindow(win.axWindow, on: targetScreen)
                    clickState[item.bundleId] = .maximized
                } else {
                    // Already visible and active but no tracked state — treat as "shown", next click will maximize
                    if alreadyMaximized {
                        // Already maximized → minimize
                        AXUIElementSetAttributeValue(win.axWindow, kAXMinimizedAttribute as CFString, true as CFTypeRef)
                        clickState.removeValue(forKey: item.bundleId)
                    } else {
                        clickState[item.bundleId] = .shown
                        // Just re-activate to be safe
                        appLauncher.activate(bundleId: item.bundleId)
                    }
                }
            } else {
                // Window is not on this screen or app is not active -> show it
                for w in windows {
                    windowMover.moveWindow(w.axWindow, to: targetScreen)
                }
                appLauncher.activate(bundleId: item.bundleId)
                clickState[item.bundleId] = .shown
            }
        } else {
            showWindowPicker(for: item, windows: windows)
        }
    }

    private func isWindowOnScreen(_ window: WindowInfo, screen: NSScreen) -> Bool {
        // Convert AX frame (origin top-left) to NS coordinates (origin bottom-left)
        let mainScreenHeight = NSScreen.screens.first?.frame.height ?? 1080
        let nsOriginY = mainScreenHeight - window.frame.origin.y - window.frame.height
        let nsFrame = CGRect(x: window.frame.origin.x, y: nsOriginY, width: window.frame.width, height: window.frame.height)

        let screenFrame = screen.frame
        let intersection = screenFrame.intersection(nsFrame)
        if intersection.isNull { return false }
        let overlap = intersection.width * intersection.height
        let windowArea = nsFrame.width * nsFrame.height
        return windowArea > 0 && overlap / windowArea > 0.5
    }

    // MARK: - Window Maximize/Check Helpers

    private func isWindowMaximized(_ window: WindowInfo, screen: NSScreen) -> Bool {
        let mainScreenHeight = NSScreen.screens.first?.frame.height ?? 1080
        let nsOriginY = mainScreenHeight - window.frame.origin.y - window.frame.height
        let nsFrame = CGRect(x: window.frame.origin.x, y: nsOriginY, width: window.frame.width, height: window.frame.height)

        let screenFrame = screen.frame
        let visibleFrame = screen.visibleFrame
        // Available area = visible frame but also subtract our dock panel height
        let dockHeight = self.frame.height + 8 // panel height + bottom margin
        let availableMinY = screenFrame.minY + dockHeight
        let availableHeight = visibleFrame.maxY - availableMinY
        let availableRect = CGRect(x: visibleFrame.minX, y: availableMinY, width: visibleFrame.width, height: availableHeight)

        // Consider "maximized" if window covers >90% of available area
        let intersection = availableRect.intersection(nsFrame)
        guard !intersection.isNull else { return false }
        let coverageRatio = (intersection.width * intersection.height) / (availableRect.width * availableRect.height)
        return coverageRatio > 0.9
    }

    private func maximizeWindow(_ axWindow: AXUIElement, on screen: NSScreen) {
        let mainScreenHeight = NSScreen.screens.first?.frame.height ?? 1080
        let screenFrame = screen.frame
        let visibleFrame = screen.visibleFrame
        let dockHeight = self.frame.height + 8
        let availableMinY = screenFrame.minY + dockHeight
        let availableHeight = visibleFrame.maxY - availableMinY

        // AX coordinates: top-left origin
        let axY = mainScreenHeight - (availableMinY + availableHeight)
        var newPosition = CGPoint(x: visibleFrame.minX, y: axY)
        var newSize = CGSize(width: visibleFrame.width, height: availableHeight)

        if let axPos = AXValueCreate(.cgPoint, &newPosition) {
            AXUIElementSetAttributeValue(axWindow, kAXPositionAttribute as CFString, axPos)
        }
        if let axSize = AXValueCreate(.cgSize, &newSize) {
            AXUIElementSetAttributeValue(axWindow, kAXSizeAttribute as CFString, axSize)
        }
    }

    func panelView(_ panelView: DockPanelView, didRightClickItem item: DockItem, at point: NSPoint) {
        let menu = NSMenu()

        let isRunning = appLauncher?.isRunning(bundleId: item.bundleId) ?? false

        if isRunning {
            let quitItem = NSMenuItem(title: "Quit", action: #selector(quitApp(_:)), keyEquivalent: "")
            quitItem.representedObject = item
            quitItem.target = self
            menu.addItem(quitItem)
        }

        let locationInWindow = NSPoint(x: point.x, y: point.y)
        menu.popUp(positioning: nil, at: locationInWindow, in: contentView)
    }

    func panelView(_ panelView: DockPanelView, didDragItem item: DockItem, event: NSEvent) {
        // Drag to reorder or remove will be handled in Phase 4
    }

    func panelView(_ panelView: DockPanelView, didReceiveDroppedApp url: URL, at index: Int) {
        guard let newItem = DockItem.from(appURL: url) else { return }
        // Don't add duplicates
        guard !configuration.items.contains(where: { $0.bundleId == newItem.bundleId }) else { return }

        var newItems = configuration.items
        var itemToInsert = newItem
        itemToInsert.order = index
        newItems.insert(itemToInsert, at: min(index, newItems.count))
        configuration.items = newItems
    }

    func panelView(_ panelView: DockPanelView, didReceiveDroppedFolder url: URL) {
        let name = url.lastPathComponent
        let folder = DockConfiguration.FinderFolder(name: name, path: url.path)
        // Don't add duplicates
        guard !configuration.finderFolders.contains(where: { $0.path == folder.path }) else { return }
        var folders = configuration.finderFolders
        folders.append(folder)
        configuration.finderFolders = folders
        debugLog("Added folder to Finder picker: \(name) at \(url.path)")
    }

    // MARK: - Window Picker

    private func showWindowPicker(for item: DockItem, windows: [WindowInfo]) {
        dismissWindowPicker()

        guard let itemFrame = panelView.frameForItem(bundleId: item.bundleId) else { return }
        let itemFrameInScreen = convertToScreen(itemFrame)

        pickerBundleId = item.bundleId

        let picker = WindowPickerPanel(
            windows: windows,
            anchorPoint: NSPoint(x: itemFrameInScreen.midX, y: itemFrameInScreen.maxY + 8),
            screen: targetScreen
        )
        picker.onWindowSelected = { [weak self] windowInfo in
            guard let self = self else { return }
            self.windowMover?.moveWindow(windowInfo.axWindow, to: self.targetScreen)
            self.appLauncher?.activate(bundleId: item.bundleId)
            self.dismissWindowPicker()
        }
        picker.onWindowMaximize = { [weak self] windowInfo in
            guard let self = self else { return }
            self.windowMover?.moveWindow(windowInfo.axWindow, to: self.targetScreen)
            self.maximizeWindow(windowInfo.axWindow, on: self.targetScreen)
            self.appLauncher?.activate(bundleId: item.bundleId)
            self.dismissWindowPicker()
        }
        picker.onDismiss = { [weak self] in
            self?.dismissWindowPicker()
        }
        picker.orderFront(nil)
        addChildWindow(picker, ordered: .above)
        windowPickerPanel = picker

        // Resolve window IDs async, then load thumbnails
        windowMover?.resolveWindowIds(for: item.bundleId, windows: windows) { [weak picker] updatedWindows in
            picker?.updateWindows(updatedWindows)
        }
    }

    // MARK: - Finder Picker

    private func showFinderPicker(for item: DockItem) {
        dismissWindowPicker()

        guard let itemFrame = panelView.frameForItem(bundleId: item.bundleId) else { return }
        let itemFrameInScreen = convertToScreen(itemFrame)

        pickerBundleId = item.bundleId

        // Get existing Finder windows
        let finderWindows = windowMover?.getWindows(for: "com.apple.finder") ?? []
        let folders = FinderPickerPanel.buildFolderList(finderWindows: finderWindows, configuration: configuration)

        let picker = FinderPickerPanel(
            folders: folders,
            anchorPoint: NSPoint(x: itemFrameInScreen.midX, y: itemFrameInScreen.maxY + 8),
            screen: targetScreen
        )

        picker.onFolderSelected = { [weak self] folder in
            guard let self = self else { return }
            if let existingWindow = folder.existingWindow {
                // Finder already has this folder open — move it here and activate
                self.windowMover?.moveWindow(existingWindow, to: self.targetScreen)
                self.appLauncher?.activate(bundleId: "com.apple.finder")
            } else {
                // Open new Finder window at this folder
                self.openFinderAtFolder(folder.url)
            }
            self.dismissWindowPicker()
        }

        picker.onNewFinderWindow = { [weak self] in
            guard let self = self else { return }
            self.openNewFinderWindow()
            self.dismissWindowPicker()
        }

        picker.onDismiss = { [weak self] in
            self?.dismissWindowPicker()
        }

        picker.orderFront(nil)
        addChildWindow(picker, ordered: .above)
        finderPickerPanel = picker
    }

    private func openFinderAtFolder(_ url: URL) {
        NSWorkspace.shared.open(url)
        // Move the newly opened window to this screen after a short delay
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self = self else { return }
            self.windowMover?.moveFirstWindow(bundleId: "com.apple.finder", to: self.targetScreen)
        }
    }

    private func openNewFinderWindow() {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        config.createsNewApplicationInstance = false
        NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser, configuration: config) { [weak self] _, _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                guard let self = self else { return }
                self.windowMover?.moveFirstWindow(bundleId: "com.apple.finder", to: self.targetScreen)
            }
        }
    }

    private func dismissWindowPicker() {
        windowPickerPanel?.close()
        windowPickerPanel = nil
        finderPickerPanel?.close()
        finderPickerPanel = nil
        pickerBundleId = nil
    }

    // MARK: - Launcher

    func panelViewDidClickLauncher(_ panelView: DockPanelView) {
        debugLog("Window.didClickLauncher on screen \(targetScreen.localizedName)")
        dismissWindowPicker()
        launcherManager?.toggle(on: targetScreen)
    }

    // MARK: - Context Menu Actions

    @objc private func quitApp(_ sender: NSMenuItem) {
        guard let item = sender.representedObject as? DockItem else { return }
        if let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == item.bundleId }) {
            app.terminate()
        }
    }
}

extension Notification.Name {
    static let openMultiDockSettings = Notification.Name("openMultiDockSettings")
}
