import AppKit

final class LauncherFolderPopup: NSPanel {

    var onAppSelected: ((LauncherApp) -> Void)?
    var onAppRemovedFromFolder: ((String) -> Void)?
    var onFolderRenamed: ((String) -> Void)?
    var onDismiss: (() -> Void)?

    private let folder: LauncherFolder
    private let maxCols = 4
    private let miniIconSize: CGFloat = 56
    private let miniCellSize: CGFloat = 80
    private let miniCellHeight: CGFloat = 96
    private let padding: CGFloat = 16
    private var localMouseMonitor: Any?
    private var localKeyMonitor: Any?

    init(folder: LauncherFolder, anchorPoint: NSPoint, screen: NSScreen) {
        self.folder = folder

        let cols = min(folder.items.count, 4)
        let rows = max(1, (folder.items.count + cols - 1) / cols)
        let contentWidth = CGFloat(cols) * 80 + 32
        let contentHeight = CGFloat(rows) * 96 + 60 // +60 for title

        var x = anchorPoint.x - contentWidth / 2
        var y = anchorPoint.y + 8

        // Clamp to screen
        let sf = screen.visibleFrame
        if x < sf.minX + 8 { x = sf.minX + 8 }
        if x + contentWidth > sf.maxX - 8 { x = sf.maxX - 8 - contentWidth }
        if y + contentHeight > sf.maxY - 8 { y = sf.maxY - 8 - contentHeight }

        super.init(
            contentRect: NSRect(x: x, y: y, width: contentWidth, height: contentHeight),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        level = .floating + 2
        isFloatingPanel = true
        hidesOnDeactivate = false
        hasShadow = true
        isOpaque = false
        backgroundColor = .clear
        becomesKeyOnlyIfNeeded = true

        setupContent()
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

    // MARK: - Content

    private func setupContent() {
        let backgroundView: NSView
        if let glassClass = NSClassFromString("NSGlassEffectView") as? NSView.Type {
            backgroundView = glassClass.init(frame: NSRect(origin: .zero, size: frame.size))
            backgroundView.wantsLayer = true
        } else {
            let effectView = NSVisualEffectView(frame: NSRect(origin: .zero, size: frame.size))
            effectView.material = .hudWindow
            effectView.blendingMode = .behindWindow
            effectView.state = .active
            effectView.wantsLayer = true
            effectView.layer?.cornerRadius = 20
            effectView.layer?.masksToBounds = true
            backgroundView = effectView
        }

        // Title (editable)
        let titleField = NSTextField(string: folder.name)
        titleField.font = .systemFont(ofSize: 16, weight: .semibold)
        titleField.textColor = .labelColor
        titleField.alignment = .center
        titleField.isBezeled = false
        titleField.drawsBackground = false
        titleField.isEditable = true
        titleField.focusRingType = .none
        titleField.target = self
        titleField.action = #selector(titleChanged(_:))
        titleField.frame = NSRect(x: padding, y: frame.height - 40, width: frame.width - padding * 2, height: 28)
        backgroundView.addSubview(titleField)

        // Grid of apps
        let cols = min(folder.items.count, maxCols)
        let gridWidth = CGFloat(cols) * miniCellSize
        let gridOriginX = (frame.width - gridWidth) / 2
        var gridY = frame.height - 52

        for (index, app) in folder.items.enumerated() {
            let col = index % cols
            let row = index / cols
            _ = row

            if col == 0 && index > 0 {
                gridY -= miniCellHeight
            }

            let x = gridOriginX + CGFloat(col) * miniCellSize
            let y = gridY - miniCellHeight

            let itemView = FolderAppItemView(app: app)
            itemView.frame.origin = NSPoint(x: x, y: y)
            itemView.target = self
            itemView.action = #selector(appClicked(_:))
            backgroundView.addSubview(itemView)
        }

        contentView = backgroundView
    }

    @objc private func titleChanged(_ sender: NSTextField) {
        let newName = sender.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !newName.isEmpty {
            onFolderRenamed?(newName)
        }
    }

    @objc private func appClicked(_ sender: FolderAppItemView) {
        onAppSelected?(sender.app)
    }

    // MARK: - Dismiss

    private func setupDismissMonitors() {
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self = self else { return event }
            if event.window == self { return event }
            if let parent = self.parent, event.window == parent { return event }
            self.onDismiss?()
            return event
        }

        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 {
                self?.onDismiss?()
                return nil
            }
            return event
        }
    }

    private func removeDismissMonitors() {
        if let m = localMouseMonitor { NSEvent.removeMonitor(m); localMouseMonitor = nil }
        if let m = localKeyMonitor { NSEvent.removeMonitor(m); localKeyMonitor = nil }
    }

    override func close() {
        removeDismissMonitors()
        super.close()
    }
}

// MARK: - FolderAppItemView

private final class FolderAppItemView: NSControl {
    let app: LauncherApp
    private let iconSize: CGFloat = 56
    private let cellSize: CGFloat = 80
    private let cellHeight: CGFloat = 96
    private var trackingArea: NSTrackingArea?

    init(app: LauncherApp) {
        self.app = app
        super.init(frame: NSRect(x: 0, y: 0, width: 80, height: 96))
        setupViews()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupViews() {
        wantsLayer = true
        layer?.cornerRadius = 10

        let iconX = (cellSize - iconSize) / 2
        let imageView = NSImageView(frame: NSRect(x: iconX, y: cellHeight - iconSize - 4, width: iconSize, height: iconSize))
        imageView.image = app.icon
        imageView.imageScaling = .scaleProportionallyUpOrDown
        addSubview(imageView)

        let label = NSTextField(labelWithString: app.displayName)
        label.font = .systemFont(ofSize: 10)
        label.textColor = .labelColor
        label.alignment = .center
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        label.frame = NSRect(x: 0, y: 2, width: cellSize, height: 14)
        addSubview(label)
    }

    override func mouseUp(with event: NSEvent) {
        let location = convert(event.locationInWindow, from: nil)
        guard bounds.contains(location) else { return }
        sendAction(action, to: target)
    }

    override func mouseEntered(with event: NSEvent) {
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.1).cgColor
    }

    override func mouseExited(with event: NSEvent) {
        layer?.backgroundColor = nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(
            rect: bounds, options: [.mouseEnteredAndExited, .activeAlways],
            owner: self, userInfo: nil
        ))
    }
}
