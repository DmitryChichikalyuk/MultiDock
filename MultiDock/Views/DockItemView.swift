import AppKit

protocol DockItemViewDelegate: AnyObject {
    func dockItemClicked(_ item: DockItem, modifierFlags: NSEvent.ModifierFlags)
    func dockItemRightClicked(_ item: DockItem, at point: NSPoint)
    func dockItemDragged(_ item: DockItem, event: NSEvent)
}

final class DockItemView: NSView {

    weak var delegate: DockItemViewDelegate?

    let item: DockItem
    private let iconSize: CGFloat
    private let iconImageView: NSImageView
    private let runningIndicator: NSView
    private var isHovered = false
    private var trackingArea: NSTrackingArea?

    var isRunning: Bool = false {
        didSet {
            runningIndicator.isHidden = !isRunning
        }
    }

    init(item: DockItem, iconSize: CGFloat) {
        self.item = item
        self.iconSize = iconSize
        self.iconImageView = NSImageView()
        self.runningIndicator = NSView()
        super.init(frame: .zero)
        setupViews()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Setup

    private func setupViews() {
        let padding: CGFloat = 4
        let indicatorHeight: CGFloat = 4
        let totalHeight = padding + iconSize + 4 + indicatorHeight + padding
        let totalWidth = padding + iconSize + padding

        frame = NSRect(x: 0, y: 0, width: totalWidth, height: totalHeight)

        // Icon
        iconImageView.image = item.icon
        iconImageView.imageScaling = .scaleProportionallyUpOrDown
        iconImageView.frame = NSRect(x: padding, y: padding + indicatorHeight + 4, width: iconSize, height: iconSize)
        iconImageView.wantsLayer = true
        addSubview(iconImageView)

        // Running indicator (small dot)
        let dotSize: CGFloat = 6
        runningIndicator.frame = NSRect(
            x: (totalWidth - dotSize) / 2,
            y: padding,
            width: dotSize,
            height: dotSize
        )
        runningIndicator.wantsLayer = true
        runningIndicator.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        runningIndicator.layer?.cornerRadius = dotSize / 2
        runningIndicator.isHidden = true
        addSubview(runningIndicator)

        // Tooltip
        toolTip = item.displayName

        // Layer for hover highlight
        wantsLayer = true
        layer?.cornerRadius = 8
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: - Tracking

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea = trackingArea {
            removeTrackingArea(trackingArea)
        }
        trackingArea = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(trackingArea!)
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.15).cgColor
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        layer?.backgroundColor = nil
    }

    // MARK: - Click Handling

    override func mouseDown(with event: NSEvent) {
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.25).cgColor

        // Handle click immediately in mouseDown since panel is non-activating
        debugLog("ItemView.mouseDown: \(item.displayName) delegate=\(delegate != nil)")
        delegate?.dockItemClicked(item, modifierFlags: event.modifierFlags)

        // Reset highlight after a short delay
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self = self else { return }
            self.layer?.backgroundColor = self.isHovered ? NSColor.white.withAlphaComponent(0.15).cgColor : nil
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        let locationInWindow = event.locationInWindow
        delegate?.dockItemRightClicked(item, at: locationInWindow)
    }

    // MARK: - Drag Source

    override func mouseDragged(with event: NSEvent) {
        delegate?.dockItemDragged(item, event: event)
    }

    // MARK: - Size Helpers

    static func widthForIconSize(_ size: CGFloat) -> CGFloat {
        let padding: CGFloat = 4
        return padding + size + padding
    }

    static func heightForIconSize(_ size: CGFloat) -> CGFloat {
        let padding: CGFloat = 4
        let indicatorHeight: CGFloat = 4
        return padding + size + 4 + indicatorHeight + padding
    }

}
