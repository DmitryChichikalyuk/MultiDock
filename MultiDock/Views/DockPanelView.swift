import AppKit

protocol DockPanelViewDelegate: AnyObject {
    func panelView(_ panelView: DockPanelView, didClickItem item: DockItem, modifierFlags: NSEvent.ModifierFlags)
    func panelView(_ panelView: DockPanelView, didRightClickItem item: DockItem, at point: NSPoint)
    func panelView(_ panelView: DockPanelView, didDragItem item: DockItem, event: NSEvent)
    func panelView(_ panelView: DockPanelView, didReceiveDroppedApp url: URL, at index: Int)
    func panelView(_ panelView: DockPanelView, didReceiveDroppedFolder url: URL)
    func panelViewDidClickLauncher(_ panelView: DockPanelView)
}

final class DockPanelView: NSView, DockItemViewDelegate {

    weak var delegate: DockPanelViewDelegate?

    private var itemViews: [DockItemView] = []
    private var separatorView: NSView?
    private var launcherButton: LauncherDockButton?
    private var configuration: DockConfiguration
    private var runningBundleIds: Set<String> = []
    private let basePadding: CGFloat = 6
    private let baseSpacing: CGFloat = 1
    private let minSpacing: CGFloat = -2 // items can slightly overlap
    private let minIconSize: CGFloat = 28

    /// Set by DockPanelWindow to allow auto-shrink calculations
    var availableWidth: CGFloat = 0

    init(configuration: DockConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        wantsLayer = true
        setupDragDestination()
        rebuildItems()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: - Public

    func updateRunningApps(_ bundleIds: Set<String>) {
        let changed = runningBundleIds != bundleIds
        runningBundleIds = bundleIds
        if changed && configuration.showRunningApps {
            rebuildItems()
        } else {
            for view in itemViews {
                view.isRunning = bundleIds.contains(view.item.bundleId)
            }
        }
    }

    func rebuildItems() {
        itemViews.forEach { $0.removeFromSuperview() }
        separatorView?.removeFromSuperview()
        separatorView = nil
        launcherButton?.removeFromSuperview()
        launcherButton = nil
        itemViews.removeAll()

        let iconSize = configuration.iconSize

        // Collect all items to display
        var allItems: [(item: DockItem, isRunningOnly: Bool)] = []

        let pinnedBundleIds = Set(configuration.items.map { $0.bundleId })
        for item in configuration.items {
            guard item.isInstalled else { continue }
            allItems.append((item, false))
        }

        var runningItems: [DockItem] = []
        if configuration.showRunningApps {
            let runningOnly = runningBundleIds.filter { !pinnedBundleIds.contains($0) }
            runningItems = runningOnly.compactMap { bundleId -> DockItem? in
                guard let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == bundleId }),
                      app.activationPolicy == .regular,
                      let url = app.bundleURL else { return nil }
                return DockItem(bundleId: bundleId, path: url.path, order: 0)
            }.sorted { $0.displayName < $1.displayName }

            for item in runningItems {
                allItems.append((item, true))
            }
        }

        // Account for launcher icon in item count
        let showLauncher = configuration.showLauncher
        let totalItemCount = allItems.count + (showLauncher ? 1 : 0)

        // Calculate layout with auto-shrink
        let hasSeparator = !runningItems.isEmpty
        let layoutParams = calculateLayout(
            itemCount: totalItemCount,
            hasSeparator: hasSeparator,
            baseIconSize: iconSize,
            availableWidth: availableWidth
        )

        // Determine launcher insertion position
        let launcherPos = configuration.launcherPosition
        // -1 means after all pinned items (before running-only separator)
        let pinnedCount = allItems.filter { !$0.isRunningOnly }.count
        let launcherInsertIndex: Int
        if !showLauncher {
            launcherInsertIndex = -1
        } else if launcherPos < 0 || launcherPos > pinnedCount {
            launcherInsertIndex = pinnedCount
        } else {
            launcherInsertIndex = launcherPos
        }

        var x = basePadding
        var separatorInserted = false
        var currentIndex = 0

        for entry in allItems {
            // Insert launcher before this item if position matches
            if showLauncher && currentIndex == launcherInsertIndex && !entry.isRunningOnly {
                x = insertLauncherButton(at: x, iconSize: layoutParams.iconSize, spacing: layoutParams.spacing)
            }

            if entry.isRunningOnly && !separatorInserted {
                separatorInserted = true

                // Insert launcher at end of pinned items if not yet inserted
                if showLauncher && launcherButton == nil {
                    x = insertLauncherButton(at: x, iconSize: layoutParams.iconSize, spacing: layoutParams.spacing)
                }

                let itemHeight = DockItemView.heightForIconSize(layoutParams.iconSize)
                let sep = NSView(frame: NSRect(x: x + 2, y: 8, width: 1, height: itemHeight - 16))
                sep.wantsLayer = true
                sep.layer?.backgroundColor = NSColor.separatorColor.cgColor
                addSubview(sep)
                separatorView = sep
                x += 7
            }

            let itemView = DockItemView(item: entry.item, iconSize: layoutParams.iconSize)
            itemView.delegate = self
            itemView.isRunning = entry.isRunningOnly || runningBundleIds.contains(entry.item.bundleId)
            itemView.frame.origin = NSPoint(x: x, y: 0)
            addSubview(itemView)
            itemViews.append(itemView)
            x += itemView.frame.width + layoutParams.spacing
            currentIndex += 1
        }

        // Launcher at the very end if not yet inserted
        if showLauncher && launcherButton == nil {
            x = insertLauncherButton(at: x, iconSize: layoutParams.iconSize, spacing: layoutParams.spacing)
        }

        x += basePadding - layoutParams.spacing

        let itemHeight = itemViews.first?.frame.height ?? DockItemView.heightForIconSize(layoutParams.iconSize)
        frame.size = NSSize(width: max(x, 40), height: itemHeight)
    }

    private func insertLauncherButton(at x: CGFloat, iconSize: CGFloat, spacing: CGFloat) -> CGFloat {
        let button = LauncherDockButton(iconSize: iconSize)
        button.target = self
        button.action = #selector(launcherButtonClicked)
        button.frame.origin = NSPoint(x: x, y: 0)
        addSubview(button)
        launcherButton = button
        return x + button.frame.width + spacing
    }

    @objc private func launcherButtonClicked() {
        delegate?.panelViewDidClickLauncher(self)
    }

    func frameForLauncher() -> NSRect? {
        guard let button = launcherButton else { return nil }
        return convert(button.frame, to: nil)
    }

    func frameForItem(bundleId: String) -> NSRect? {
        guard let itemView = itemViews.first(where: { $0.item.bundleId == bundleId }) else {
            return nil
        }
        return convert(itemView.frame, to: nil)
    }

    // MARK: - Auto-shrink Layout

    struct LayoutParams {
        var iconSize: CGFloat
        var spacing: CGFloat
    }

    private func calculateLayout(itemCount: Int, hasSeparator: Bool, baseIconSize: CGFloat, availableWidth: CGFloat) -> LayoutParams {
        guard availableWidth > 0, itemCount > 0 else {
            return LayoutParams(iconSize: baseIconSize, spacing: baseSpacing)
        }

        let separatorWidth: CGFloat = hasSeparator ? 7 : 0

        func totalWidth(iconSz: CGFloat, spacing: CGFloat) -> CGFloat {
            let itemWidth = DockItemView.widthForIconSize(iconSz)
            return basePadding * 2 + CGFloat(itemCount) * itemWidth + CGFloat(itemCount - 1) * spacing + separatorWidth
        }

        // Binary search helper: find largest value in [lo, hi] where totalWidth fits
        func bestFit(iconSz: CGFloat, spacingLo: CGFloat, spacingHi: CGFloat) -> CGFloat {
            var lo = spacingLo, hi = spacingHi
            while hi - lo > 0.25 {
                let mid = (lo + hi) / 2
                if totalWidth(iconSz: iconSz, spacing: mid) <= maxWidth { lo = mid } else { hi = mid }
            }
            return lo
        }

        let maxWidth = availableWidth - 32

        // Step 1: Fits with default params
        if totalWidth(iconSz: baseIconSize, spacing: baseSpacing) <= maxWidth {
            return LayoutParams(iconSize: baseIconSize, spacing: baseSpacing)
        }

        // Step 2: Shrink spacing all the way to minSpacing first (keeping base icon size)
        if configuration.autoShrinkSpacing {
            if totalWidth(iconSz: baseIconSize, spacing: minSpacing) <= maxWidth {
                // Fits at some spacing between min and base
                let sp = bestFit(iconSz: baseIconSize, spacingLo: minSpacing, spacingHi: baseSpacing)
                return LayoutParams(iconSize: baseIconSize, spacing: sp)
            }
            // Even at minSpacing, doesn't fit — continue to icon shrinking
        }

        // Step 3: Shrink icons (spacing already at minimum if autoShrinkSpacing enabled)
        if configuration.autoShrinkIcons {
            let fixedSpacing = configuration.autoShrinkSpacing ? minSpacing : baseSpacing

            if totalWidth(iconSz: minIconSize, spacing: fixedSpacing) <= maxWidth {
                // Find best icon size
                var lo = minIconSize, hi = baseIconSize
                while hi - lo > 0.25 {
                    let mid = (lo + hi) / 2
                    if totalWidth(iconSz: mid, spacing: fixedSpacing) <= maxWidth { lo = mid } else { hi = mid }
                }
                return LayoutParams(iconSize: lo, spacing: fixedSpacing)
            }

            // Even at min icon size doesn't fit — return minimum everything
            return LayoutParams(iconSize: minIconSize, spacing: fixedSpacing)
        }

        // Neither shrink option fully resolved it — return best effort
        let sp = configuration.autoShrinkSpacing ? minSpacing : baseSpacing
        return LayoutParams(iconSize: baseIconSize, spacing: sp)
    }

    // MARK: - DockItemViewDelegate

    func dockItemClicked(_ item: DockItem, modifierFlags: NSEvent.ModifierFlags) {
        debugLog("PanelView.dockItemClicked: \(item.displayName) delegate=\(delegate != nil)")
        delegate?.panelView(self, didClickItem: item, modifierFlags: modifierFlags)
    }

    func dockItemRightClicked(_ item: DockItem, at point: NSPoint) {
        delegate?.panelView(self, didRightClickItem: item, at: point)
    }

    func dockItemDragged(_ item: DockItem, event: NSEvent) {
        delegate?.panelView(self, didDragItem: item, event: event)
    }

    // MARK: - Drag Destination (for dropping .app files and folders)

    private func setupDragDestination() {
        registerForDraggedTypes([.fileURL])
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        // Accept any file URL drag — we'll sort out apps vs folders in performDragOperation
        if sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) {
            return .copy
        }
        return []
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [
            .urlReadingFileURLsOnly: true
        ]) as? [URL], let url = urls.first else {
            return false
        }

        // Check if it's an .app bundle
        if url.pathExtension == "app" {
            let dropPoint = convert(sender.draggingLocation, from: nil)
            let index = insertionIndex(at: dropPoint)
            delegate?.panelView(self, didReceiveDroppedApp: url, at: index)
            return true
        }

        // Check if it's a directory (folder)
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
            delegate?.panelView(self, didReceiveDroppedFolder: url)
            return true
        }

        return false
    }

    private func insertionIndex(at point: NSPoint) -> Int {
        for (index, view) in itemViews.enumerated() {
            if point.x < view.frame.midX {
                return index
            }
        }
        return itemViews.count
    }
}

// MARK: - LauncherDockButton (grid icon for App Launcher in the dock)

final class LauncherDockButton: NSControl {

    private let iconSize: CGFloat
    private var isHovered = false
    private var trackingArea: NSTrackingArea?

    init(iconSize: CGFloat) {
        self.iconSize = iconSize
        let padding: CGFloat = 4
        let indicatorHeight: CGFloat = 4
        let totalHeight = padding + iconSize + 4 + indicatorHeight + padding
        let totalWidth = padding + iconSize + padding
        super.init(frame: NSRect(x: 0, y: 0, width: totalWidth, height: totalHeight))
        wantsLayer = true
        layer?.cornerRadius = 8
        toolTip = "Launchpad"
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // Colorful dot colors (3x3 grid, reminiscent of mini app icons)
    private static let dotColors: [NSColor] = [
        NSColor(red: 0.35, green: 0.78, blue: 0.98, alpha: 1.0), // light blue
        NSColor(red: 0.95, green: 0.55, blue: 0.25, alpha: 1.0), // orange
        NSColor(red: 0.55, green: 0.82, blue: 0.35, alpha: 1.0), // green
        NSColor(red: 0.98, green: 0.36, blue: 0.35, alpha: 1.0), // red
        NSColor(red: 0.68, green: 0.52, blue: 0.95, alpha: 1.0), // purple
        NSColor(red: 0.98, green: 0.80, blue: 0.28, alpha: 1.0), // yellow
        NSColor(red: 0.35, green: 0.60, blue: 0.95, alpha: 1.0), // blue
        NSColor(red: 0.95, green: 0.45, blue: 0.65, alpha: 1.0), // pink
        NSColor(red: 0.40, green: 0.85, blue: 0.75, alpha: 1.0), // teal
    ]

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        let padding: CGFloat = 4
        let indicatorHeight: CGFloat = 4
        let iconRect = NSRect(x: padding, y: padding + indicatorHeight + 4, width: iconSize, height: iconSize)

        // Draw 3x3 colorful rounded-square dots (like mini app icons)
        let gridSize = 3
        let dotInset: CGFloat = iconSize * 0.12
        let usable = iconSize - dotInset * 2
        let dotSize = usable / CGFloat(gridSize + 1)
        let spacing = (usable - dotSize * CGFloat(gridSize)) / CGFloat(gridSize - 1)
        let alpha: CGFloat = isHovered ? 1.0 : 0.8

        for row in 0..<gridSize {
            for col in 0..<gridSize {
                let idx = row * gridSize + col
                let x = iconRect.minX + dotInset + CGFloat(col) * (dotSize + spacing)
                let y = iconRect.minY + dotInset + CGFloat(row) * (dotSize + spacing)
                let dotRect = NSRect(x: x, y: y, width: dotSize, height: dotSize)
                let radius = dotSize * 0.28
                let color = Self.dotColors[idx].withAlphaComponent(alpha)
                color.setFill()
                NSBezierPath(roundedRect: dotRect, xRadius: radius, yRadius: radius).fill()
            }
        }
    }

    // MARK: - Mouse Events

    override func mouseDown(with event: NSEvent) {
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.25).cgColor
        sendAction(action, to: target)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self = self else { return }
            self.layer?.backgroundColor = self.isHovered ? NSColor.white.withAlphaComponent(0.15).cgColor : nil
        }
    }

    // MARK: - Tracking

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area = trackingArea { removeTrackingArea(area) }
        trackingArea = NSTrackingArea(
            rect: bounds, options: [.mouseEnteredAndExited, .activeAlways],
            owner: self, userInfo: nil
        )
        addTrackingArea(trackingArea!)
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.15).cgColor
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        layer?.backgroundColor = nil
        needsDisplay = true
    }
}
