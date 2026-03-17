import AppKit

class WindowPickerPanel: NSPanel {

    var onWindowSelected: ((WindowInfo) -> Void)?
    var onWindowMaximize: ((WindowInfo) -> Void)?
    var onDismiss: (() -> Void)?

    private var windows: [WindowInfo]
    private let thumbnailSize = NSSize(width: 320, height: 200)
    private let itemPadding: CGFloat = 8
    private var localMouseMonitor: Any?
    private var localKeyMonitor: Any?
    private var imageViews: [Int: NSImageView] = [:] // windowIndex -> imageView

    init(windows: [WindowInfo], anchorPoint: NSPoint, screen: NSScreen) {
        self.windows = windows

        let itemWidth = thumbnailSize.width + itemPadding * 2
        let screenFrame = screen.visibleFrame
        let totalWidth = min(
            CGFloat(windows.count) * itemWidth + itemPadding,
            screenFrame.width * 0.9
        )
        let panelHeight: CGFloat = thumbnailSize.height + 40 + itemPadding * 2

        // Center on anchor, then clamp to screen
        var x = anchorPoint.x - totalWidth / 2
        var y = anchorPoint.y

        // Clamp horizontal
        if x < screenFrame.minX + 4 {
            x = screenFrame.minX + 4
        }
        if x + totalWidth > screenFrame.maxX - 4 {
            x = screenFrame.maxX - 4 - totalWidth
        }

        // Clamp vertical (if goes above screen top, place below anchor)
        if y + panelHeight > screenFrame.maxY - 4 {
            y = screenFrame.maxY - 4 - panelHeight
        }

        let panelFrame = NSRect(x: x, y: y, width: totalWidth, height: panelHeight)

        super.init(
            contentRect: panelFrame,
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
            effectView.layer?.cornerRadius = 12
            effectView.layer?.masksToBounds = true
            backgroundView = effectView
        }

        // Scroll view for horizontal scrolling
        let scrollView = NSScrollView(frame: backgroundView.bounds.insetBy(dx: itemPadding, dy: itemPadding))
        scrollView.hasHorizontalScroller = windows.count > 3
        scrollView.hasVerticalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false

        let documentWidth = CGFloat(windows.count) * (thumbnailSize.width + itemPadding * 2)
        let documentView = NSView(frame: NSRect(x: 0, y: 0, width: documentWidth, height: scrollView.frame.height))

        var x: CGFloat = 0
        for windowInfo in windows {
            let itemView = createWindowItemView(windowInfo: windowInfo, at: NSPoint(x: x, y: 0))
            documentView.addSubview(itemView)
            x += thumbnailSize.width + itemPadding * 2
        }

        scrollView.documentView = documentView
        backgroundView.addSubview(scrollView)
        contentView = backgroundView
    }

    private func createWindowItemView(windowInfo: WindowInfo, at origin: NSPoint) -> NSView {
        let containerWidth = thumbnailSize.width + itemPadding * 2
        let containerHeight = thumbnailSize.height + 30
        let container = WindowItemButton(frame: NSRect(x: origin.x, y: origin.y, width: containerWidth, height: containerHeight))
        container.windowInfo = windowInfo
        container.target = self
        container.action = #selector(windowItemClicked(_:))

        // Thumbnail - start with placeholder, load async
        let imageView = NSImageView(frame: NSRect(x: itemPadding, y: 26, width: thumbnailSize.width, height: thumbnailSize.height))
        imageView.image = placeholderImage()
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.wantsLayer = true
        imageView.layer?.cornerRadius = 6
        imageView.layer?.masksToBounds = true
        imageView.layer?.borderColor = NSColor.separatorColor.cgColor
        imageView.layer?.borderWidth = 0.5
        container.addSubview(imageView)

        // Maximize button (green, like macOS traffic light)
        let maximizeBtn = WindowActionButton(frame: NSRect(x: itemPadding + 6, y: 26 + thumbnailSize.height - 6 - 14, width: 14, height: 14))
        maximizeBtn.windowInfo = windowInfo
        maximizeBtn.target = self
        maximizeBtn.action = #selector(maximizeButtonClicked(_:))
        maximizeBtn.toolTip = "Maximize"
        container.addSubview(maximizeBtn)

        // Store reference for async update
        if let idx = windows.firstIndex(where: { $0.title == windowInfo.title && $0.frame == windowInfo.frame }) {
            imageViews[idx] = imageView
        }

        // Title
        let titleField = NSTextField(labelWithString: windowInfo.title.isEmpty ? "Untitled" : windowInfo.title)
        titleField.frame = NSRect(x: itemPadding, y: 4, width: thumbnailSize.width, height: 18)
        titleField.font = .systemFont(ofSize: 11)
        titleField.textColor = .labelColor
        titleField.lineBreakMode = .byTruncatingTail
        titleField.alignment = .center
        container.addSubview(titleField)

        return container
    }

    private func placeholderImage() -> NSImage {
        let image = NSImage(size: thumbnailSize)
        image.lockFocus()
        NSColor.windowBackgroundColor.withAlphaComponent(0.5).setFill()
        NSBezierPath(roundedRect: NSRect(origin: .zero, size: thumbnailSize), xRadius: 6, yRadius: 6).fill()

        let text = "No Preview" as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13),
            .foregroundColor: NSColor.secondaryLabelColor
        ]
        let textSize = text.size(withAttributes: attrs)
        let textPoint = NSPoint(
            x: (thumbnailSize.width - textSize.width) / 2,
            y: (thumbnailSize.height - textSize.height) / 2
        )
        text.draw(at: textPoint, withAttributes: attrs)
        image.unlockFocus()
        return image
    }

    // MARK: - Async Thumbnail Loading

    func updateWindows(_ updatedWindows: [WindowInfo]) {
        self.windows = updatedWindows
        // Update button references too
        if let bgView = contentView, let scrollView = bgView.subviews.first as? NSScrollView,
           let docView = scrollView.documentView {
            for subview in docView.subviews {
                if let button = subview as? WindowItemButton, let info = button.windowInfo {
                    // Match by title+frame and update windowId
                    if let updated = updatedWindows.first(where: { $0.title == info.title && $0.frame == info.frame }) {
                        button.windowInfo = updated
                    }
                }
            }
        }

        // Load thumbnails async
        let maxSize = thumbnailSize
        for (idx, win) in updatedWindows.enumerated() {
            guard win.windowId != 0, let imageView = imageViews[idx] else { continue }
            Task {
                if let image = await WindowThumbnail.captureAsync(windowId: win.windowId, maxSize: maxSize) {
                    await MainActor.run {
                        imageView.image = image
                    }
                }
            }
        }
    }

    // MARK: - Actions

    @objc private func windowItemClicked(_ sender: WindowItemButton) {
        guard let windowInfo = sender.windowInfo else { return }
        onWindowSelected?(windowInfo)
    }

    @objc private func maximizeButtonClicked(_ sender: WindowActionButton) {
        guard let windowInfo = sender.windowInfo else { return }
        onWindowMaximize?(windowInfo)
    }

    // MARK: - Dismiss

    private func setupDismissMonitors() {
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self = self else { return event }

            // If click is on the picker itself, let it through
            if event.window == self {
                let locationInPanel = self.contentView?.convert(event.locationInWindow, from: nil) ?? .zero
                if self.contentView?.bounds.contains(locationInPanel) ?? false {
                    return event
                }
            }

            // If click is on the parent dock panel, DON'T dismiss here — let the dock panel handle it
            if let parent = self.parent, event.window == parent {
                return event
            }

            // Click somewhere else -> dismiss
            self.onDismiss?()
            return event
        }

        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { // Escape
                self?.onDismiss?()
                return nil
            }
            return event
        }
    }

    private func removeDismissMonitors() {
        if let monitor = localMouseMonitor {
            NSEvent.removeMonitor(monitor)
            localMouseMonitor = nil
        }
        if let monitor = localKeyMonitor {
            NSEvent.removeMonitor(monitor)
            localKeyMonitor = nil
        }
    }

    override func close() {
        removeDismissMonitors()
        super.close()
    }
}

// MARK: - WindowItemButton

private final class WindowItemButton: NSControl {
    var windowInfo: WindowInfo?

    override func mouseUp(with event: NSEvent) {
        let location = convert(event.locationInWindow, from: nil)
        guard bounds.contains(location) else { return }
        // Don't trigger if click was on the maximize button
        for subview in subviews {
            if subview is WindowActionButton {
                let locInSub = subview.convert(event.locationInWindow, from: nil)
                if subview.bounds.contains(locInSub) { return }
            }
        }
        sendAction(action, to: target)
    }

    override func mouseEntered(with event: NSEvent) {
        wantsLayer = true
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.1).cgColor
        layer?.cornerRadius = 8
    }

    override func mouseExited(with event: NSEvent) {
        layer?.backgroundColor = nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways],
            owner: self,
            userInfo: nil
        ))
    }
}

// MARK: - WindowActionButton (green maximize button, macOS traffic-light style)

private final class WindowActionButton: NSControl {
    var windowInfo: WindowInfo?
    private var isHovered = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = frame.width / 2
        layer?.backgroundColor = NSColor.systemGreen.withAlphaComponent(0.85).cgColor
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        // Draw expand arrows icon when hovered
        guard isHovered else { return }
        let ctx = NSGraphicsContext.current?.cgContext
        ctx?.saveGState()

        let color = NSColor.white.withAlphaComponent(0.9)
        color.setStroke()
        ctx?.setLineWidth(1.5)
        ctx?.setLineCap(.round)

        // Draw diagonal expand arrows (↗ ↙)
        let inset: CGFloat = 3.5
        let r = bounds.insetBy(dx: inset, dy: inset)

        // Top-right arrow
        ctx?.move(to: CGPoint(x: r.midX, y: r.maxY))
        ctx?.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        ctx?.addLine(to: CGPoint(x: r.maxX, y: r.midY))
        ctx?.strokePath()

        // Bottom-left arrow
        ctx?.move(to: CGPoint(x: r.midX, y: r.minY))
        ctx?.addLine(to: CGPoint(x: r.minX, y: r.minY))
        ctx?.addLine(to: CGPoint(x: r.minX, y: r.midY))
        ctx?.strokePath()

        ctx?.restoreGState()
    }

    override func mouseUp(with event: NSEvent) {
        let location = convert(event.locationInWindow, from: nil)
        guard bounds.contains(location) else { return }
        sendAction(action, to: target)
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        layer?.backgroundColor = NSColor.systemGreen.cgColor
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        layer?.backgroundColor = NSColor.systemGreen.withAlphaComponent(0.85).cgColor
        needsDisplay = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways],
            owner: self,
            userInfo: nil
        ))
    }
}
