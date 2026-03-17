import AppKit

/// A folder item shown in the Finder picker
struct FinderFolderItem {
    let name: String
    let url: URL
    let icon: NSImage
    /// If Finder already has a window open at this path, store its AX reference
    var existingWindow: AXUIElement?
}

/// Special picker for Finder: shows a list of favorite folders instead of window thumbnails.
/// If Finder already has a window at that folder — activates it.
/// Otherwise — opens a new Finder window at that folder.
class FinderPickerPanel: NSPanel {

    var onFolderSelected: ((FinderFolderItem) -> Void)?
    var onNewFinderWindow: (() -> Void)?
    var onDismiss: (() -> Void)?

    private var folders: [FinderFolderItem]
    private let rowHeight: CGFloat = 32
    private let panelWidth: CGFloat = 240
    private let itemPadding: CGFloat = 6
    private var localMouseMonitor: Any?
    private var localKeyMonitor: Any?

    init(folders: [FinderFolderItem], anchorPoint: NSPoint, screen: NSScreen) {
        self.folders = folders

        // +1 for "New Finder Window" row at the top + separator
        let contentRows = CGFloat(folders.count + 1)
        let panelHeight = contentRows * rowHeight + itemPadding * 2 + 1 // +1 for separator
        let screenFrame = screen.visibleFrame

        var x = anchorPoint.x - panelWidth / 2
        var y = anchorPoint.y

        // Clamp horizontal
        if x < screenFrame.minX + 4 { x = screenFrame.minX + 4 }
        if x + panelWidth > screenFrame.maxX - 4 { x = screenFrame.maxX - 4 - panelWidth }

        // Clamp vertical
        if y + panelHeight > screenFrame.maxY - 4 { y = screenFrame.maxY - 4 - panelHeight }

        let panelFrame = NSRect(x: x, y: y, width: panelWidth, height: panelHeight)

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

        let contentWidth = panelWidth - itemPadding * 2
        var currentY = itemPadding

        // Folder rows (bottom to top since NSView origin is bottom-left)
        for (index, folder) in folders.enumerated() {
            let row = FinderFolderButton(frame: NSRect(x: itemPadding, y: currentY, width: contentWidth, height: rowHeight))
            row.folderIndex = index
            row.target = self
            row.action = #selector(folderClicked(_:))
            row.setupContent(folder: folder, width: contentWidth, height: rowHeight)
            backgroundView.addSubview(row)
            currentY += rowHeight
        }

        // Separator line
        let separator = NSView(frame: NSRect(x: itemPadding + 8, y: currentY, width: contentWidth - 16, height: 1))
        separator.wantsLayer = true
        separator.layer?.backgroundColor = NSColor.separatorColor.cgColor
        backgroundView.addSubview(separator)
        currentY += 1

        // "New Finder Window" row at the top
        let newWindowRow = FinderFolderButton(frame: NSRect(x: itemPadding, y: currentY, width: contentWidth, height: rowHeight))
        newWindowRow.folderIndex = -1 // special marker
        newWindowRow.target = self
        newWindowRow.action = #selector(newFinderWindowClicked(_:))
        newWindowRow.setupNewWindowContent(width: contentWidth, height: rowHeight)
        backgroundView.addSubview(newWindowRow)

        contentView = backgroundView
    }

    // MARK: - Actions

    @objc private func folderClicked(_ sender: FinderFolderButton) {
        guard sender.folderIndex >= 0 && sender.folderIndex < folders.count else { return }
        let folder = folders[sender.folderIndex]
        onFolderSelected?(folder)
    }

    @objc private func newFinderWindowClicked(_ sender: FinderFolderButton) {
        onNewFinderWindow?()
    }

    // MARK: - Dismiss

    private func setupDismissMonitors() {
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self = self else { return event }

            if event.window == self {
                let locationInPanel = self.contentView?.convert(event.locationInWindow, from: nil) ?? .zero
                if self.contentView?.bounds.contains(locationInPanel) ?? false {
                    return event
                }
            }

            if let parent = self.parent, event.window == parent {
                return event
            }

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

    // MARK: - Build Folder List

    /// Build the list of favorite folders, checking which ones Finder already has open
    static func buildFolderList(finderWindows: [WindowInfo], configuration: DockConfiguration) -> [FinderFolderItem] {
        let folders = configuration.finderFolders

        var items: [FinderFolderItem] = []

        for folder in folders {
            let url = URL(fileURLWithPath: folder.path)

            // Skip if path doesn't exist (except Recents which is a special search)
            if folder.name != "Recents" && !FileManager.default.fileExists(atPath: folder.path) {
                continue
            }

            let icon = NSWorkspace.shared.icon(forFile: folder.path)
            icon.size = NSSize(width: 20, height: 20)

            // Check if Finder already has this folder open
            let existingWindow = finderWindows.first(where: { windowMatchesFolder($0, name: folder.name, url: url) })

            items.append(FinderFolderItem(
                name: folder.name,
                url: url,
                icon: icon,
                existingWindow: existingWindow?.axWindow
            ))
        }

        return items
    }

    /// Check if a Finder window title matches a folder
    private static func windowMatchesFolder(_ window: WindowInfo, name: String, url: URL) -> Bool {
        let title = window.title
        if title.isEmpty { return false }

        // Direct name match
        if title == name { return true }

        // Last path component match
        if title == url.lastPathComponent { return true }

        // Home folder shows as username
        if name == "Home" && title == NSFullUserName() { return true }
        if name == "Home" && title == NSUserName() { return true }

        // iCloud Drive
        if name == "iCloud Drive" && title == "iCloud Drive" { return true }

        return false
    }
}

// MARK: - FinderFolderButton

private final class FinderFolderButton: NSControl {
    var folderIndex: Int = 0

    func setupContent(folder: FinderFolderItem, width: CGFloat, height: CGFloat) {
        wantsLayer = true
        layer?.cornerRadius = 6

        let iconView = NSImageView(frame: NSRect(x: 8, y: (height - 20) / 2, width: 20, height: 20))
        iconView.image = folder.icon
        iconView.imageScaling = .scaleProportionallyUpOrDown
        addSubview(iconView)

        let labelX: CGFloat = 36
        let labelWidth = width - labelX - 8
        let label = NSTextField(labelWithString: folder.name)
        label.frame = NSRect(x: labelX, y: (height - 16) / 2, width: labelWidth, height: 16)
        label.font = .systemFont(ofSize: 13)
        label.textColor = .labelColor
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)

        // Show indicator if Finder already has this folder open
        if folder.existingWindow != nil {
            let dot = NSView(frame: NSRect(x: width - 14, y: (height - 6) / 2, width: 6, height: 6))
            dot.wantsLayer = true
            dot.layer?.cornerRadius = 3
            dot.layer?.backgroundColor = NSColor.systemBlue.cgColor
            addSubview(dot)
        }
    }

    func setupNewWindowContent(width: CGFloat, height: CGFloat) {
        wantsLayer = true
        layer?.cornerRadius = 6

        let iconView = NSImageView(frame: NSRect(x: 8, y: (height - 20) / 2, width: 20, height: 20))
        if let finderIcon = NSWorkspace.shared.icon(forFile: "/System/Library/CoreServices/Finder.app") as NSImage? {
            finderIcon.size = NSSize(width: 20, height: 20)
            iconView.image = finderIcon
        }
        iconView.imageScaling = .scaleProportionallyUpOrDown
        addSubview(iconView)

        let labelX: CGFloat = 36
        let labelWidth = width - labelX - 8
        let label = NSTextField(labelWithString: "New Finder Window")
        label.frame = NSRect(x: labelX, y: (height - 16) / 2, width: labelWidth, height: 16)
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = .labelColor
        label.lineBreakMode = .byTruncatingTail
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
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways],
            owner: self,
            userInfo: nil
        ))
    }
}
