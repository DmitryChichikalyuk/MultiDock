import AppKit

protocol LauncherPanelDelegate: AnyObject {
    func launcherPanelDidDismiss(_ panel: LauncherPanel)
    func launcherPanel(_ panel: LauncherPanel, didLaunchApp app: LauncherApp)
    func launcherPanel(_ panel: LauncherPanel, didOpenFolder folder: LauncherFolder, at point: NSPoint)
    func launcherPanel(_ panel: LauncherPanel, didMoveItem fromIndex: Int, toIndex: Int)
    func launcherPanel(_ panel: LauncherPanel, didDropAppOnFolder appIndex: Int, folderIndex: Int)
    func launcherPanel(_ panel: LauncherPanel, didCreateFolderFrom appIndex1: Int, appIndex2: Int)
    func launcherPanel(_ panel: LauncherPanel, didReceiveDroppedApp url: URL)
    func launcherPanel(_ panel: LauncherPanel, didRemoveApp bundleId: String)
}

final class LauncherPanel: NSPanel {

    weak var launcherDelegate: LauncherPanelDelegate?

    private let targetScreen: NSScreen
    private var gridView: LauncherGridView!
    private var searchField: NSSearchField!
    private var searchContainer: NSView?
    private var backgroundView: NSView!
    private var containerView: NSView!
    private var localMouseMonitor: Any?
    private var localKeyMonitor: Any?
    private var globalMouseMonitor: Any?

    // Layout constants
    private let cellWidth: CGFloat = 96
    private let cellHeight: CGFloat = 108
    private let cellHSpacing: CGFloat = 8
    private let cellVSpacing: CGFloat = 8
    private let sidePadding: CGFloat = 48
    private let topPadding: CGFloat = 100   // search field + top margin
    private let bottomPadding: CGFloat = 56  // page indicator + bottom margin
    private let cornerRadius: CGFloat = 24
    private let maxColsLimit = 10
    private let maxRowsLimit = 6
    private let preferredCols = 7

    init(screen: NSScreen) {
        self.targetScreen = screen

        // Start with a placeholder frame; will be resized in configure()
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        level = .floating + 1
        isFloatingPanel = true
        hidesOnDeactivate = false
        hasShadow = true
        isOpaque = false
        backgroundColor = .clear
        becomesKeyOnlyIfNeeded = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        ignoresMouseEvents = false

        setupContent(size: NSSize(width: 400, height: 300))
        setupDismissMonitors()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        removeDismissMonitors()
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    // MARK: - Public

    func configure(items: [LauncherItem]) {
        let panelSize = calculatePanelSize(itemCount: items.count)
        let screenFrame = targetScreen.visibleFrame

        // Center on screen
        let panelX = screenFrame.midX - panelSize.width / 2
        let panelY = screenFrame.midY - panelSize.height / 2
        setFrame(NSRect(x: panelX, y: panelY, width: panelSize.width, height: panelSize.height), display: false)

        // Update all subview frames
        updateSubviewFrames(panelSize: panelSize)

        // Configure grid
        let gridSize = NSSize(
            width: panelSize.width - sidePadding * 2,
            height: panelSize.height - topPadding - bottomPadding
        )
        gridView.configure(items: items, availableSize: gridSize)
    }

    // MARK: - Size Calculation

    private func calculatePanelSize(itemCount: Int) -> NSSize {
        let screenFrame = targetScreen.visibleFrame
        let maxPanelWidth = screenFrame.width * 0.88
        let maxPanelHeight = screenFrame.height * 0.82

        // Available space for grid inside the panel
        let maxGridWidth = maxPanelWidth - sidePadding * 2
        let maxGridHeight = maxPanelHeight - topPadding - bottomPadding

        // Max cols/rows that fit on screen
        let maxCols = min(maxColsLimit, max(1, Int(maxGridWidth / (cellWidth + cellHSpacing))))
        let maxRows = min(maxRowsLimit, max(1, Int(maxGridHeight / (cellHeight + cellVSpacing))))
        let itemsPerPage = maxCols * maxRows

        // Choose cols: at most maxCols, at least enough for one row (or item count if small)
        let cols: Int
        if itemCount <= maxCols {
            cols = max(4, itemCount) // at least 4 cols for aesthetics
        } else {
            cols = min(maxCols, max(preferredCols, Int(ceil(sqrt(Double(itemCount) * 1.6)))))
        }

        // Choose rows: enough for one page, capped at maxRows
        let rows: Int
        if itemCount <= cols {
            rows = 1
        } else {
            let neededRows = Int(ceil(Double(min(itemCount, itemsPerPage)) / Double(cols)))
            rows = min(maxRows, max(1, neededRows))
        }

        // Calculate panel size from grid
        let gridWidth = CGFloat(cols) * cellWidth + CGFloat(max(0, cols - 1)) * cellHSpacing
        let gridHeight = CGFloat(rows) * cellHeight + CGFloat(max(0, rows - 1)) * cellVSpacing

        let panelWidth = gridWidth + sidePadding * 2
        let panelHeight = gridHeight + topPadding + bottomPadding

        // Ensure minimum size
        let minWidth: CGFloat = 500
        let minHeight: CGFloat = 360

        return NSSize(
            width: max(minWidth, min(maxPanelWidth, panelWidth)),
            height: max(minHeight, min(maxPanelHeight, panelHeight))
        )
    }

    // MARK: - Setup

    private func setupContent(size: NSSize) {
        containerView = NSView(frame: NSRect(origin: .zero, size: size))
        containerView.wantsLayer = true

        // Translucent background with rounded corners
        if let glassClass = NSClassFromString("NSGlassEffectView") as? NSView.Type {
            backgroundView = glassClass.init(frame: containerView.bounds)
            backgroundView.wantsLayer = true
            backgroundView.layer?.cornerRadius = cornerRadius
            backgroundView.layer?.masksToBounds = true
        } else {
            let effectView = NSVisualEffectView(frame: containerView.bounds)
            effectView.material = .hudWindow
            effectView.blendingMode = .behindWindow
            effectView.state = .active
            effectView.wantsLayer = true
            effectView.layer?.cornerRadius = cornerRadius
            effectView.layer?.masksToBounds = true
            backgroundView = effectView
        }
        containerView.addSubview(backgroundView)

        // Search field at the top
        let searchWidth: CGFloat = 280
        let searchX = (size.width - searchWidth) / 2
        searchField = NSSearchField(frame: NSRect(x: searchX, y: size.height - 64, width: searchWidth, height: 28))
        searchField.placeholderString = "Search"
        searchField.font = .systemFont(ofSize: 14)
        searchField.target = self
        searchField.action = #selector(searchChanged(_:))
        searchField.focusRingType = .none
        searchField.sendsSearchStringImmediately = true
        searchField.sendsWholeSearchString = false

        // Use glass container for search field
        if let containerClass = NSClassFromString("NSGlassEffectContainerView") as? NSView.Type {
            let sc = containerClass.init(frame: searchField.frame.insetBy(dx: -8, dy: -4))
            sc.wantsLayer = true
            searchField.frame.origin = NSPoint(x: 8, y: 4)
            sc.addSubview(searchField)
            containerView.addSubview(sc)
            searchContainer = sc
        } else {
            containerView.addSubview(searchField)
            searchContainer = nil
        }

        // Grid view
        let gridFrame = NSRect(
            x: sidePadding,
            y: bottomPadding,
            width: size.width - sidePadding * 2,
            height: size.height - topPadding - bottomPadding
        )
        gridView = LauncherGridView(frame: gridFrame)
        gridView.delegate = self
        containerView.addSubview(gridView)

        contentView = containerView
    }

    private func updateSubviewFrames(panelSize: NSSize) {
        containerView.frame = NSRect(origin: .zero, size: panelSize)
        backgroundView.frame = containerView.bounds

        let searchWidth: CGFloat = 280
        let searchX = (panelSize.width - searchWidth) / 2
        let searchY = panelSize.height - 64

        if let sc = searchContainer {
            sc.frame = NSRect(x: searchX - 8, y: searchY - 4, width: searchWidth + 16, height: 36)
            searchField.frame = NSRect(x: 8, y: 4, width: searchWidth, height: 28)
        } else {
            searchField.frame = NSRect(x: searchX, y: searchY, width: searchWidth, height: 28)
        }

        gridView.frame = NSRect(
            x: sidePadding,
            y: bottomPadding,
            width: panelSize.width - sidePadding * 2,
            height: panelSize.height - topPadding - bottomPadding
        )
    }

    @objc private func searchChanged(_ sender: NSSearchField) {
        gridView.filterItems(sender.stringValue)
    }

    // MARK: - Dismiss

    func dismiss() {
        removeDismissMonitors()
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.2
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            self.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            guard let self = self else { return }
            self.close()
            self.launcherDelegate?.launcherPanelDidDismiss(self)
        })
    }

    func showAnimated() {
        alphaValue = 0
        orderFront(nil)
        makeKey()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.25
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            self.animator().alphaValue = 1
        }
    }

    private func setupDismissMonitors() {
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self = self else { return event }

            if event.keyCode == 53 { // Escape
                self.dismiss()
                return nil
            }

            // Let search field handle other keys
            return event
        }

        // Dismiss on click outside the panel
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.dismiss()
        }
    }

    private func removeDismissMonitors() {
        if let m = localKeyMonitor { NSEvent.removeMonitor(m); localKeyMonitor = nil }
        if let m = localMouseMonitor { NSEvent.removeMonitor(m); localMouseMonitor = nil }
        if let m = globalMouseMonitor { NSEvent.removeMonitor(m); globalMouseMonitor = nil }
    }

    override func close() {
        removeDismissMonitors()
        super.close()
    }

    // Handle clicks on empty area to dismiss
    override func mouseDown(with event: NSEvent) {
        let location = event.locationInWindow
        // Check if click is on the background (not on grid items)
        let gridLocation = gridView.convert(location, from: nil)
        if !gridView.bounds.contains(gridLocation) {
            // Check if click is on the search field area
            if let sc = searchContainer {
                let searchLocation = sc.convert(location, from: nil)
                if sc.bounds.contains(searchLocation) {
                    super.mouseDown(with: event)
                    return
                }
            }
            dismiss()
            return
        }

        // Check if click hit any subview of grid
        let hitView = gridView.hitTest(gridLocation)
        if hitView === gridView {
            // Clicked empty area of grid
            dismiss()
        }
        // Otherwise let the event propagate
        super.mouseDown(with: event)
    }
}

// MARK: - LauncherGridViewDelegate

extension LauncherPanel: LauncherGridViewDelegate {
    func gridView(_ gridView: LauncherGridView, didClickApp app: LauncherApp) {
        launcherDelegate?.launcherPanel(self, didLaunchApp: app)
        dismiss()
    }

    func gridView(_ gridView: LauncherGridView, didClickFolder folder: LauncherFolder, at point: NSPoint) {
        launcherDelegate?.launcherPanel(self, didOpenFolder: folder, at: point)
    }

    func gridView(_ gridView: LauncherGridView, didMoveItem fromIndex: Int, toIndex: Int) {
        launcherDelegate?.launcherPanel(self, didMoveItem: fromIndex, toIndex: toIndex)
    }

    func gridView(_ gridView: LauncherGridView, didDropAppOnFolder appIndex: Int, folderIndex: Int) {
        launcherDelegate?.launcherPanel(self, didDropAppOnFolder: appIndex, folderIndex: folderIndex)
    }

    func gridView(_ gridView: LauncherGridView, didCreateFolderFrom appIndex1: Int, appIndex2: Int) {
        launcherDelegate?.launcherPanel(self, didCreateFolderFrom: appIndex1, appIndex2: appIndex2)
    }

    func gridView(_ gridView: LauncherGridView, didReceiveDroppedApp url: URL) {
        launcherDelegate?.launcherPanel(self, didReceiveDroppedApp: url)
    }

    func gridView(_ gridView: LauncherGridView, didRemoveApp bundleId: String) {
        launcherDelegate?.launcherPanel(self, didRemoveApp: bundleId)
    }
}
