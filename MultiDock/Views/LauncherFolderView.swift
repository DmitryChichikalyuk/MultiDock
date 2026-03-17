import AppKit

protocol LauncherFolderViewDelegate: AnyObject {
    func launcherFolderClicked(_ folder: LauncherFolder, view: LauncherFolderView)
    func launcherFolderDragBegan(_ folder: LauncherFolder, event: NSEvent, view: LauncherFolderView)
}

final class LauncherFolderView: NSView {

    weak var delegate: LauncherFolderViewDelegate?

    let folder: LauncherFolder
    private let cellWidth: CGFloat = 96
    private let cellHeight: CGFloat = 108
    private let iconSize: CGFloat = 64
    private let nameLabel: NSTextField
    private let folderContainer: NSView
    private var glassBackground: NSView?
    private var isHovered = false
    private var trackingArea: NSTrackingArea?

    init(folder: LauncherFolder) {
        self.folder = folder
        self.nameLabel = NSTextField(labelWithString: folder.name)
        self.folderContainer = NSView()
        super.init(frame: NSRect(x: 0, y: 0, width: cellWidth, height: cellHeight))
        setupViews()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupViews() {
        wantsLayer = true

        // Folder icon container (glass background with mini icons)
        let containerX = (cellWidth - iconSize) / 2
        let containerY = cellHeight - iconSize - 4
        folderContainer.frame = NSRect(x: containerX, y: containerY, width: iconSize, height: iconSize)
        folderContainer.wantsLayer = true

        // Glass or fallback background for the folder icon
        if let glassClass = NSClassFromString("NSGlassEffectView") as? NSView.Type {
            let glass = glassClass.init(frame: NSRect(origin: .zero, size: NSSize(width: iconSize, height: iconSize)))
            glass.wantsLayer = true
            glass.layer?.cornerRadius = 14
            folderContainer.addSubview(glass)
        } else {
            folderContainer.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.15).cgColor
            folderContainer.layer?.cornerRadius = 14
        }

        // Mini icons grid (up to 4 icons, 2x2)
        let miniSize: CGFloat = 24
        let miniSpacing: CGFloat = 4
        let gridSize = miniSize * 2 + miniSpacing
        let gridOriginX = (iconSize - gridSize) / 2
        let gridOriginY = (iconSize - gridSize) / 2

        let displayItems = Array(folder.items.prefix(4))
        for (index, app) in displayItems.enumerated() {
            let col = index % 2
            let row = 1 - index / 2 // top-to-bottom in flipped coord
            let x = gridOriginX + CGFloat(col) * (miniSize + miniSpacing)
            let y = gridOriginY + CGFloat(row) * (miniSize + miniSpacing)

            let miniIcon = NSImageView(frame: NSRect(x: x, y: y, width: miniSize, height: miniSize))
            miniIcon.image = app.icon
            miniIcon.imageScaling = .scaleProportionallyUpOrDown
            folderContainer.addSubview(miniIcon)
        }

        addSubview(folderContainer)

        // Name label
        nameLabel.font = .systemFont(ofSize: 11)
        nameLabel.textColor = .labelColor
        nameLabel.alignment = .center
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.maximumNumberOfLines = 2
        nameLabel.cell?.wraps = true
        nameLabel.cell?.truncatesLastVisibleLine = true
        nameLabel.frame = NSRect(x: 0, y: 0, width: cellWidth, height: 32)
        addSubview(nameLabel)

        toolTip = folder.name
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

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
        showHighlight()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        hideHighlight()
    }

    private func showHighlight() {
        guard glassBackground == nil else { return }
        let highlightFrame = folderContainer.frame.insetBy(dx: -4, dy: -4)

        if let glassClass = NSClassFromString("NSGlassEffectView") as? NSView.Type {
            let glass = glassClass.init(frame: highlightFrame)
            glass.wantsLayer = true
            glass.layer?.cornerRadius = 18
            addSubview(glass, positioned: .below, relativeTo: folderContainer)
            glassBackground = glass
        } else {
            let bg = NSView(frame: highlightFrame)
            bg.wantsLayer = true
            bg.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.12).cgColor
            bg.layer?.cornerRadius = 18
            addSubview(bg, positioned: .below, relativeTo: folderContainer)
            glassBackground = bg
        }
    }

    private func hideHighlight() {
        glassBackground?.removeFromSuperview()
        glassBackground = nil
    }

    // MARK: - Mouse Events

    override func mouseDown(with event: NSEvent) {
        // Press feedback
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.1
            folderContainer.animator().alphaValue = 0.8
        }
    }

    override func mouseUp(with event: NSEvent) {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.1
            folderContainer.animator().alphaValue = 1.0
        }

        let location = convert(event.locationInWindow, from: nil)
        if bounds.contains(location) {
            delegate?.launcherFolderClicked(folder, view: self)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        delegate?.launcherFolderDragBegan(folder, event: event, view: self)
    }
}
