import AppKit

protocol LauncherGridViewDelegate: AnyObject {
    func gridView(_ gridView: LauncherGridView, didClickApp app: LauncherApp)
    func gridView(_ gridView: LauncherGridView, didClickFolder folder: LauncherFolder, at point: NSPoint)
    func gridView(_ gridView: LauncherGridView, didMoveItem fromIndex: Int, toIndex: Int)
    func gridView(_ gridView: LauncherGridView, didDropAppOnFolder appIndex: Int, folderIndex: Int)
    func gridView(_ gridView: LauncherGridView, didCreateFolderFrom appIndex1: Int, appIndex2: Int)
    func gridView(_ gridView: LauncherGridView, didReceiveDroppedApp url: URL)
    func gridView(_ gridView: LauncherGridView, didRemoveApp bundleId: String)
}

// Custom pasteboard type for internal drag
extension NSPasteboard.PasteboardType {
    static let launcherItem = NSPasteboard.PasteboardType("com.multidock.launcher.item")
}

final class LauncherGridView: NSView {

    weak var delegate: LauncherGridViewDelegate?

    private var items: [LauncherItem] = []
    private var filteredItems: [LauncherItem] = []
    private var itemViews: [NSView] = []
    private let cellWidth: CGFloat = 96
    private let cellHeight: CGFloat = 108
    private let horizontalSpacing: CGFloat = 8
    private let verticalSpacing: CGFloat = 8
    private let edgePadding: CGFloat = 8
    private var currentPage = 0
    private var totalPages = 1
    private var cols = 7
    private var rows = 4
    private var pageIndicator: PageIndicatorView?
    private var searchFilter: String = ""

    // Drag state
    private var dragSourceIndex: Int?
    private var dragHighlightIndex: Int?
    private var dragHighlightView: NSView?
    private var insertionIndicator: NSView?
    private var removeZoneView: RemoveZoneView?
    private var removeZoneHighlighted = false
    private var pageEdgeTimer: Timer?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        setupDragDestination()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Public

    func configure(items: [LauncherItem], availableSize: NSSize) {
        self.items = items
        applyFilter()
        calculateGrid(availableSize: availableSize)
        currentPage = min(currentPage, max(0, totalPages - 1))
        rebuildPage()
    }

    func filterItems(_ query: String) {
        searchFilter = query.lowercased()
        currentPage = 0
        applyFilter()
        rebuildPage()
    }

    func nextPage() {
        if currentPage < totalPages - 1 {
            currentPage += 1
            rebuildPage()
        }
    }

    func previousPage() {
        if currentPage > 0 {
            currentPage -= 1
            rebuildPage()
        }
    }

    // MARK: - Layout

    private func applyFilter() {
        if searchFilter.isEmpty {
            filteredItems = items
        } else {
            filteredItems = items.filter { item in
                switch item {
                case .app(let app):
                    return app.displayName.lowercased().contains(searchFilter)
                case .folder(let folder):
                    return folder.name.lowercased().contains(searchFilter) ||
                           folder.items.contains(where: { $0.displayName.lowercased().contains(searchFilter) })
                }
            }
        }
    }

    private func calculateGrid(availableSize: NSSize) {
        let usableWidth = availableSize.width - edgePadding * 2
        let usableHeight = availableSize.height - edgePadding * 2 - 40

        cols = max(1, Int(usableWidth / (cellWidth + horizontalSpacing)))
        rows = max(1, Int(usableHeight / (cellHeight + verticalSpacing)))

        let itemsPerPage = cols * rows
        totalPages = max(1, (filteredItems.count + itemsPerPage - 1) / itemsPerPage)
    }

    private func rebuildPage() {
        itemViews.forEach { $0.removeFromSuperview() }
        itemViews.removeAll()
        pageIndicator?.removeFromSuperview()

        let itemsPerPage = cols * rows
        let startIndex = currentPage * itemsPerPage
        let endIndex = min(startIndex + itemsPerPage, filteredItems.count)
        let pageItems = Array(filteredItems[startIndex..<endIndex])

        let gridWidth = CGFloat(cols) * cellWidth + CGFloat(cols - 1) * horizontalSpacing
        let gridHeight = CGFloat(rows) * cellHeight + CGFloat(rows - 1) * verticalSpacing
        let gridOriginX = (frame.width - gridWidth) / 2
        let gridOriginY = (frame.height - gridHeight) / 2 + 10

        for (index, item) in pageItems.enumerated() {
            let col = index % cols
            let row = index / cols
            let x = gridOriginX + CGFloat(col) * (cellWidth + horizontalSpacing)
            let y = gridOriginY + gridHeight - CGFloat(row + 1) * (cellHeight + verticalSpacing) + verticalSpacing

            let view: NSView
            switch item {
            case .app(let app):
                let appView = LauncherItemView(app: app)
                appView.delegate = self
                view = appView
            case .folder(let folder):
                let folderView = LauncherFolderView(folder: folder)
                folderView.delegate = self
                view = folderView
            }

            view.frame.origin = NSPoint(x: x, y: y)
            addSubview(view)
            itemViews.append(view)
        }

        // Page indicator
        if totalPages > 1 {
            let indicatorWidth: CGFloat = CGFloat(totalPages) * 12 + 8
            let indicator = PageIndicatorView(
                totalPages: totalPages,
                currentPage: currentPage,
                frame: NSRect(
                    x: (frame.width - indicatorWidth) / 2,
                    y: 8,
                    width: indicatorWidth,
                    height: 16
                )
            )
            addSubview(indicator)
            pageIndicator = indicator
        }
    }

    // MARK: - Drag Destination (both internal and from Finder)

    private func setupDragDestination() {
        registerForDraggedTypes([.fileURL, .launcherItem])
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        // Show remove zone when dragging starts
        if isInternalDrag(sender) {
            showRemoveZone()
            return .move
        }

        if sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) {
            return .copy
        }
        return []
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let location = convert(sender.draggingLocation, from: nil)

        // Check remove zone
        if let removeZone = removeZoneView, removeZone.frame.contains(location) {
            if !removeZoneHighlighted {
                removeZoneHighlighted = true
                removeZone.setHighlighted(true)
            }
            clearDropHighlights()
            cancelPageEdgeTimer()
            return isInternalDrag(sender) ? .move : []
        } else if removeZoneHighlighted {
            removeZoneHighlighted = false
            removeZoneView?.setHighlighted(false)
        }

        if isInternalDrag(sender) {
            updateDropTarget(at: location)
            updatePageEdge(at: location)
            return .move
        }

        return sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) ? .copy : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        clearDropHighlights()
        hideRemoveZone()
        cancelPageEdgeTimer()
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        clearDropHighlights()
        hideRemoveZone()
        cancelPageEdgeTimer()
        dragSourceIndex = nil
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let location = convert(sender.draggingLocation, from: nil)
        defer {
            clearDropHighlights()
            hideRemoveZone()
            cancelPageEdgeTimer()
        }

        // Internal drag
        if isInternalDrag(sender), let sourceGlobalIndex = dragSourceIndex {
            // Check remove zone
            if let removeZone = removeZoneView, removeZone.frame.contains(location) {
                if case .app(let app) = filteredItems[safe: sourceGlobalIndex] {
                    delegate?.gridView(self, didRemoveApp: app.bundleId)
                }
                dragSourceIndex = nil
                return true
            }

            // Find drop target
            if let targetLocalIndex = localItemIndex(at: location) {
                let targetGlobalIndex = globalIndex(for: targetLocalIndex)
                let targetItem = filteredItems[targetGlobalIndex]

                if sourceGlobalIndex == targetGlobalIndex {
                    dragSourceIndex = nil
                    return false
                }

                // Drop app on folder → add to folder
                if case .folder = targetItem, case .app = filteredItems[sourceGlobalIndex] {
                    delegate?.gridView(self, didDropAppOnFolder: sourceGlobalIndex, folderIndex: targetGlobalIndex)
                    dragSourceIndex = nil
                    return true
                }

                // Drop app on app → create folder
                if case .app = filteredItems[sourceGlobalIndex], case .app = targetItem {
                    delegate?.gridView(self, didCreateFolderFrom: sourceGlobalIndex, appIndex2: targetGlobalIndex)
                    dragSourceIndex = nil
                    return true
                }

                // Otherwise reorder
                delegate?.gridView(self, didMoveItem: sourceGlobalIndex, toIndex: targetGlobalIndex)
                dragSourceIndex = nil
                return true
            }

            // Dropped on empty space — move to end of page
            let lastIndex = min(filteredItems.count - 1, globalIndex(for: itemViews.count - 1))
            if sourceGlobalIndex != lastIndex {
                delegate?.gridView(self, didMoveItem: sourceGlobalIndex, toIndex: lastIndex)
            }
            dragSourceIndex = nil
            return true
        }

        // External drag from Finder
        guard let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [
            .urlReadingFileURLsOnly: true
        ]) as? [URL] else { return false }

        var added = false
        for url in urls {
            if url.pathExtension == "app" {
                delegate?.gridView(self, didReceiveDroppedApp: url)
                added = true
            }
        }
        return added
    }

    // MARK: - Internal Drag Helpers

    private func isInternalDrag(_ sender: NSDraggingInfo) -> Bool {
        return sender.draggingPasteboard.types?.contains(.launcherItem) == true
    }

    private func updateDropTarget(at location: NSPoint) {
        guard let targetLocalIndex = localItemIndex(at: location) else {
            clearDropHighlights()
            return
        }

        let targetGlobalIndex = globalIndex(for: targetLocalIndex)
        guard targetGlobalIndex != dragHighlightIndex else { return }

        clearDropHighlights()
        dragHighlightIndex = targetGlobalIndex

        guard targetLocalIndex < itemViews.count else { return }
        let targetView = itemViews[targetLocalIndex]

        // Show highlight on the target
        let highlight = NSView(frame: targetView.frame.insetBy(dx: -3, dy: -3))
        highlight.wantsLayer = true
        highlight.layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.7).cgColor
        highlight.layer?.borderWidth = 2
        highlight.layer?.cornerRadius = 14
        addSubview(highlight)
        dragHighlightView = highlight
    }

    private func clearDropHighlights() {
        dragHighlightView?.removeFromSuperview()
        dragHighlightView = nil
        insertionIndicator?.removeFromSuperview()
        insertionIndicator = nil
        dragHighlightIndex = nil
    }

    private func localItemIndex(at point: NSPoint) -> Int? {
        for (index, view) in itemViews.enumerated() {
            if view.frame.contains(point) {
                return index
            }
        }
        return nil
    }

    // MARK: - Page Edge Auto-scroll

    private func updatePageEdge(at location: NSPoint) {
        let edgeZone: CGFloat = 60
        if location.x < edgeZone && currentPage > 0 {
            startPageEdgeTimer(direction: -1)
        } else if location.x > frame.width - edgeZone && currentPage < totalPages - 1 {
            startPageEdgeTimer(direction: 1)
        } else {
            cancelPageEdgeTimer()
        }
    }

    private func startPageEdgeTimer(direction: Int) {
        guard pageEdgeTimer == nil else { return }
        pageEdgeTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { [weak self] _ in
            guard let self = self else { return }
            if direction > 0 { self.nextPage() }
            else { self.previousPage() }
            self.pageEdgeTimer = nil
        }
    }

    private func cancelPageEdgeTimer() {
        pageEdgeTimer?.invalidate()
        pageEdgeTimer = nil
    }

    // MARK: - Remove Zone

    private func showRemoveZone() {
        guard removeZoneView == nil else { return }
        let zoneWidth: CGFloat = 160
        let zoneHeight: CGFloat = 40
        let zone = RemoveZoneView(frame: NSRect(
            x: (frame.width - zoneWidth) / 2,
            y: 28,
            width: zoneWidth,
            height: zoneHeight
        ))
        addSubview(zone)
        removeZoneView = zone

        // Animate in
        zone.alphaValue = 0
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.2
            zone.animator().alphaValue = 1
        }
    }

    private func hideRemoveZone() {
        guard let zone = removeZoneView else { return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.15
            zone.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            zone.removeFromSuperview()
            if self?.removeZoneView === zone {
                self?.removeZoneView = nil
            }
        })
        removeZoneHighlighted = false
    }

    // MARK: - Keyboard Navigation

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 123: previousPage()
        case 124: nextPage()
        default: super.keyDown(with: event)
        }
    }

    // MARK: - Scroll to page

    override func scrollWheel(with event: NSEvent) {
        if abs(event.deltaX) > abs(event.deltaY) {
            if event.deltaX > 2 { previousPage() }
            else if event.deltaX < -2 { nextPage() }
        }
    }

    // MARK: - Index mapping

    private func globalIndex(for localIndex: Int) -> Int {
        let itemsPerPage = cols * rows
        return currentPage * itemsPerPage + localIndex
    }

    private func localViewIndex(for view: NSView) -> Int? {
        return itemViews.firstIndex(where: { $0 === view })
    }
}

// MARK: - Collection safe subscript

private extension Collection {
    subscript(safe index: Index) -> Element? {
        return indices.contains(index) ? self[index] : nil
    }
}

// MARK: - LauncherItemViewDelegate

extension LauncherGridView: LauncherItemViewDelegate {
    func launcherItemClicked(_ app: LauncherApp) {
        delegate?.gridView(self, didClickApp: app)
    }

    func launcherItemLongPressed(_ app: LauncherApp, view: LauncherItemView) {
        // Could implement jiggle mode here in the future
    }

    func launcherItemDragBegan(_ app: LauncherApp, event: NSEvent, view: LauncherItemView) {
        guard let localIdx = localViewIndex(for: view) else { return }
        dragSourceIndex = globalIndex(for: localIdx)

        let pasteboardItem = NSPasteboardItem()
        pasteboardItem.setString(app.bundleId, forType: .launcherItem)
        pasteboardItem.setString(app.bundleId, forType: .string)

        let draggingItem = NSDraggingItem(pasteboardWriter: pasteboardItem)
        let iconImage = app.icon
        iconImage.size = NSSize(width: 48, height: 48)
        draggingItem.setDraggingFrame(view.bounds, contents: iconImage)

        view.beginDraggingSession(with: [draggingItem], event: event, source: self)
    }
}

// MARK: - LauncherFolderViewDelegate

extension LauncherGridView: LauncherFolderViewDelegate {
    func launcherFolderClicked(_ folder: LauncherFolder, view: LauncherFolderView) {
        let pointInWindow = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.maxY), to: nil)
        let pointInScreen = window?.convertPoint(toScreen: pointInWindow) ?? pointInWindow
        delegate?.gridView(self, didClickFolder: folder, at: pointInScreen)
    }

    func launcherFolderDragBegan(_ folder: LauncherFolder, event: NSEvent, view: LauncherFolderView) {
        guard let localIdx = localViewIndex(for: view) else { return }
        dragSourceIndex = globalIndex(for: localIdx)

        let pasteboardItem = NSPasteboardItem()
        pasteboardItem.setString("folder:\(folder.id)", forType: .launcherItem)

        let draggingItem = NSDraggingItem(pasteboardWriter: pasteboardItem)
        let image = NSImage(size: NSSize(width: 48, height: 48))
        image.lockFocus()
        NSColor.controlAccentColor.withAlphaComponent(0.5).setFill()
        NSBezierPath(roundedRect: NSRect(origin: .zero, size: image.size), xRadius: 10, yRadius: 10).fill()
        image.unlockFocus()
        draggingItem.setDraggingFrame(view.bounds, contents: image)

        view.beginDraggingSession(with: [draggingItem], event: event, source: self)
    }
}

// MARK: - NSDraggingSource

extension LauncherGridView: NSDraggingSource {
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        return context == .withinApplication ? .move : []
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        clearDropHighlights()
        hideRemoveZone()
        cancelPageEdgeTimer()
        dragSourceIndex = nil
    }
}

// MARK: - Remove Zone View

private final class RemoveZoneView: NSView {

    private let label: NSTextField
    private var backgroundLayer: CALayer?

    override init(frame frameRect: NSRect) {
        label = NSTextField(labelWithString: "\u{2715}  Remove")
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.borderColor = NSColor.systemRed.withAlphaComponent(0.4).cgColor
        layer?.borderWidth = 1
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.3).cgColor

        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = .secondaryLabelColor
        label.alignment = .center
        label.sizeToFit()
        label.frame.origin = NSPoint(
            x: (frame.width - label.frame.width) / 2,
            y: (frame.height - label.frame.height) / 2
        )
        addSubview(label)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setHighlighted(_ highlighted: Bool) {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            if highlighted {
                layer?.backgroundColor = NSColor.systemRed.withAlphaComponent(0.35).cgColor
                layer?.borderColor = NSColor.systemRed.withAlphaComponent(0.8).cgColor
                label.textColor = .white
            } else {
                layer?.backgroundColor = NSColor.black.withAlphaComponent(0.3).cgColor
                layer?.borderColor = NSColor.systemRed.withAlphaComponent(0.4).cgColor
                label.textColor = .secondaryLabelColor
            }
        }
    }
}

// MARK: - Page Indicator

private final class PageIndicatorView: NSView {
    private let totalPages: Int
    private let currentPage: Int

    init(totalPages: Int, currentPage: Int, frame: NSRect) {
        self.totalPages = totalPages
        self.currentPage = currentPage
        super.init(frame: frame)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let dotSize: CGFloat = 6
        let spacing: CGFloat = 6
        let totalWidth = CGFloat(totalPages) * dotSize + CGFloat(totalPages - 1) * spacing
        var x = (bounds.width - totalWidth) / 2
        let y = (bounds.height - dotSize) / 2

        for page in 0..<totalPages {
            let rect = NSRect(x: x, y: y, width: dotSize, height: dotSize)
            let color = page == currentPage ? NSColor.controlAccentColor : NSColor.secondaryLabelColor.withAlphaComponent(0.4)
            color.setFill()
            NSBezierPath(ovalIn: rect).fill()
            x += dotSize + spacing
        }
    }
}
