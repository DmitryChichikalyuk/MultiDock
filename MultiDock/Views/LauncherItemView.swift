import AppKit

protocol LauncherItemViewDelegate: AnyObject {
    func launcherItemClicked(_ app: LauncherApp)
    func launcherItemLongPressed(_ app: LauncherApp, view: LauncherItemView)
    func launcherItemDragBegan(_ app: LauncherApp, event: NSEvent, view: LauncherItemView)
}

final class LauncherItemView: NSView {

    weak var delegate: LauncherItemViewDelegate?

    let app: LauncherApp
    private let iconSize: CGFloat = 64
    private let cellWidth: CGFloat = 96
    private let cellHeight: CGFloat = 108
    private let iconImageView: NSImageView
    private let nameLabel: NSTextField
    private var glassBackground: NSView?
    private var isHovered = false
    private var trackingArea: NSTrackingArea?
    private var longPressTimer: Timer?

    var isInDragMode = false {
        didSet {
            alphaValue = isInDragMode ? 0.3 : 1.0
        }
    }

    init(app: LauncherApp) {
        self.app = app
        self.iconImageView = NSImageView()
        self.nameLabel = NSTextField(labelWithString: app.displayName)
        super.init(frame: NSRect(x: 0, y: 0, width: cellWidth, height: cellHeight))
        setupViews()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupViews() {
        wantsLayer = true

        // Icon
        let iconX = (cellWidth - iconSize) / 2
        iconImageView.frame = NSRect(x: iconX, y: cellHeight - iconSize - 4, width: iconSize, height: iconSize)
        iconImageView.image = app.icon
        iconImageView.imageScaling = .scaleProportionallyUpOrDown
        iconImageView.wantsLayer = true
        addSubview(iconImageView)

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

        toolTip = app.displayName
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: - Tracking

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area = trackingArea { removeTrackingArea(area) }
        trackingArea = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways],
            owner: self, userInfo: nil
        )
        addTrackingArea(trackingArea!)
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        showGlassHighlight()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        hideGlassHighlight()
    }

    // MARK: - Glass Highlight

    private func showGlassHighlight() {
        guard glassBackground == nil else { return }
        let iconFrame = iconImageView.frame.insetBy(dx: -4, dy: -4)

        if let glassClass = NSClassFromString("NSGlassEffectView") as? NSView.Type {
            let glass = glassClass.init(frame: iconFrame)
            glass.wantsLayer = true
            glass.layer?.cornerRadius = 14
            addSubview(glass, positioned: .below, relativeTo: iconImageView)
            glassBackground = glass
        } else {
            let bg = NSView(frame: iconFrame)
            bg.wantsLayer = true
            bg.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.12).cgColor
            bg.layer?.cornerRadius = 14
            addSubview(bg, positioned: .below, relativeTo: iconImageView)
            glassBackground = bg
        }
    }

    private func hideGlassHighlight() {
        glassBackground?.removeFromSuperview()
        glassBackground = nil
    }

    // MARK: - Mouse Events

    override func mouseDown(with event: NSEvent) {
        // Visual press feedback
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.1
            iconImageView.animator().frame = iconImageView.frame.insetBy(dx: 2, dy: 2)
        }

        // Start long-press timer for drag
        longPressTimer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: false) { [weak self] _ in
            guard let self = self else { return }
            self.delegate?.launcherItemLongPressed(self.app, view: self)
        }
    }

    override func mouseUp(with event: NSEvent) {
        longPressTimer?.invalidate()
        longPressTimer = nil

        // Restore icon size
        let iconX = (cellWidth - iconSize) / 2
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.1
            iconImageView.animator().frame = NSRect(x: iconX, y: cellHeight - iconSize - 4, width: iconSize, height: iconSize)
        }

        // Check if mouse is still inside
        let location = convert(event.locationInWindow, from: nil)
        if bounds.contains(location) {
            delegate?.launcherItemClicked(app)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        longPressTimer?.invalidate()
        longPressTimer = nil
        delegate?.launcherItemDragBegan(app, event: event, view: self)
    }
}
