import AppKit
import ServiceManagement
import UniformTypeIdentifiers

final class SettingsWindowController: NSWindowController {

    private let configuration: DockConfiguration
    private let systemDockManager: SystemDockManager
    private var appTableView: NSTableView!
    private var folderTableView: NSTableView!
    private var tabView: NSTabView!

    init(configuration: DockConfiguration, systemDockManager: SystemDockManager) {
        self.configuration = configuration
        self.systemDockManager = systemDockManager

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 460),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "MultiDock Settings"
        window.center()

        super.init(window: window)
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - UI Setup

    private func setupUI() {
        guard let contentView = window?.contentView else { return }
        contentView.wantsLayer = true

        tabView = NSTabView()
        tabView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(tabView)

        NSLayoutConstraint.activate([
            tabView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 8),
            tabView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 12),
            tabView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -12),
            tabView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -12),
        ])

        // Tab 1: General
        let generalTab = NSTabViewItem(identifier: "general")
        generalTab.label = "General"
        generalTab.view = createGeneralTab()
        tabView.addTabViewItem(generalTab)

        // Tab 2: Applications
        let appsTab = NSTabViewItem(identifier: "apps")
        appsTab.label = "Applications"
        appsTab.view = createAppsTab()
        tabView.addTabViewItem(appsTab)

        // Tab 3: Finder
        let finderTab = NSTabViewItem(identifier: "finder")
        finderTab.label = "Finder"
        finderTab.view = createFinderTab()
        tabView.addTabViewItem(finderTab)
    }

    // MARK: - General Tab

    private func createGeneralTab() -> NSView {
        let container = NSView()

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 16),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
        ])

        // Icon Size
        let sizeLabel = createSectionLabel("Icon Size")
        let sizeControl = NSSegmentedControl(labels: ["Small (36)", "Medium (48)", "Large (64)"], trackingMode: .selectOne, target: self, action: #selector(iconSizeChanged(_:)))
        switch Int(configuration.iconSize) {
        case 36: sizeControl.selectedSegment = 0
        case 64: sizeControl.selectedSegment = 2
        default: sizeControl.selectedSegment = 1
        }

        stack.addArrangedSubview(sizeLabel)
        stack.addArrangedSubview(sizeControl)

        // Separator
        stack.addArrangedSubview(createSeparator())

        // Checkboxes
        let loginCheck = NSButton(checkboxWithTitle: "Launch at login", target: self, action: #selector(launchAtLoginChanged(_:)))
        if #available(macOS 13.0, *) {
            loginCheck.state = SMAppService.mainApp.status == .enabled ? .on : .off
        }
        stack.addArrangedSubview(loginCheck)

        let runningCheck = NSButton(checkboxWithTitle: "Show running applications", target: self, action: #selector(showRunningAppsChanged(_:)))
        runningCheck.state = configuration.showRunningApps ? .on : .off
        stack.addArrangedSubview(runningCheck)

        let shrinkSpacingCheck = NSButton(checkboxWithTitle: "Auto-shrink spacing when out of room", target: self, action: #selector(autoShrinkSpacingChanged(_:)))
        shrinkSpacingCheck.state = configuration.autoShrinkSpacing ? .on : .off
        stack.addArrangedSubview(shrinkSpacingCheck)

        let shrinkIconsCheck = NSButton(checkboxWithTitle: "Auto-shrink icons when out of room", target: self, action: #selector(autoShrinkIconsChanged(_:)))
        shrinkIconsCheck.state = configuration.autoShrinkIcons ? .on : .off
        stack.addArrangedSubview(shrinkIconsCheck)

        let launcherCheck = NSButton(checkboxWithTitle: "Show Launchpad in dock", target: self, action: #selector(showLauncherChanged(_:)))
        launcherCheck.state = configuration.showLauncher ? .on : .off
        stack.addArrangedSubview(launcherCheck)

        // Separator
        stack.addArrangedSubview(createSeparator())

        // System Dock controls
        let dockLabel = createSectionLabel("System Dock")

        let showDock = NSButton(title: "Show System Dock", target: self, action: #selector(showSystemDock))
        let hideDock = NSButton(title: "Hide System Dock", target: self, action: #selector(hideSystemDock))
        showDock.bezelStyle = .rounded
        hideDock.bezelStyle = .rounded

        let dockStack = NSStackView(views: [showDock, hideDock])
        dockStack.spacing = 8

        stack.addArrangedSubview(dockLabel)
        stack.addArrangedSubview(dockStack)

        return container
    }

    // MARK: - Applications Tab

    private func createAppsTab() -> NSView {
        let container = NSView()

        // Table
        appTableView = NSTableView()
        appTableView.headerView = nil
        appTableView.rowHeight = 32

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("app"))
        column.title = "Application"
        appTableView.addTableColumn(column)

        appTableView.delegate = self
        appTableView.dataSource = self
        appTableView.registerForDraggedTypes([.string, .fileURL])
        appTableView.draggingDestinationFeedbackStyle = .gap

        let scrollView = NSScrollView()
        scrollView.documentView = appTableView
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .bezelBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(scrollView)

        // Buttons
        let addBtn = createSmallButton(title: "+", action: #selector(addApp))
        let removeBtn = createSmallButton(title: "\u{2212}", action: #selector(removeApp))
        let upBtn = createSmallButton(systemSymbol: "chevron.up", action: #selector(moveAppUp))
        let downBtn = createSmallButton(systemSymbol: "chevron.down", action: #selector(moveAppDown))

        let spacer = NSView()
        spacer.translatesAutoresizingMaskIntoConstraints = false

        let importBtn = NSButton(title: "Import System Dock", target: self, action: #selector(importSystemDock))
        importBtn.bezelStyle = .rounded
        importBtn.controlSize = .small

        let buttonStack = NSStackView(views: [addBtn, removeBtn, upBtn, downBtn, spacer, importBtn])
        buttonStack.spacing = 4
        buttonStack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(buttonStack)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: container.topAnchor, constant: 12),
            scrollView.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            scrollView.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
            scrollView.bottomAnchor.constraint(equalTo: buttonStack.topAnchor, constant: -6),

            buttonStack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            buttonStack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
            buttonStack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -12),
            buttonStack.heightAnchor.constraint(equalToConstant: 24),
        ])

        return container
    }

    // MARK: - Finder Tab

    private func createFinderTab() -> NSView {
        let container = NSView()

        // Table
        folderTableView = NSTableView()
        folderTableView.headerView = nil
        folderTableView.rowHeight = 36

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("folder"))
        column.title = "Folder"
        folderTableView.addTableColumn(column)

        folderTableView.delegate = self
        folderTableView.dataSource = self
        folderTableView.registerForDraggedTypes([.string, .fileURL])
        folderTableView.draggingDestinationFeedbackStyle = .gap

        let scrollView = NSScrollView()
        scrollView.documentView = folderTableView
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .bezelBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(scrollView)

        // Buttons
        let addBtn = createSmallButton(title: "+", action: #selector(addFolder))
        let removeBtn = createSmallButton(title: "\u{2212}", action: #selector(removeFolder))
        let upBtn = createSmallButton(systemSymbol: "chevron.up", action: #selector(moveFolderUp))
        let downBtn = createSmallButton(systemSymbol: "chevron.down", action: #selector(moveFolderDown))

        let spacer = NSView()
        spacer.translatesAutoresizingMaskIntoConstraints = false

        let resetBtn = NSButton(title: "Reset to Defaults", target: self, action: #selector(resetFolders))
        resetBtn.bezelStyle = .rounded
        resetBtn.controlSize = .small

        let buttonStack = NSStackView(views: [addBtn, removeBtn, upBtn, downBtn, spacer, resetBtn])
        buttonStack.spacing = 4
        buttonStack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(buttonStack)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: container.topAnchor, constant: 12),
            scrollView.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            scrollView.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
            scrollView.bottomAnchor.constraint(equalTo: buttonStack.topAnchor, constant: -6),

            buttonStack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            buttonStack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
            buttonStack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -12),
            buttonStack.heightAnchor.constraint(equalToConstant: 24),
        ])

        return container
    }

    // MARK: - Helpers

    private func createSectionLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        return label
    }

    private func createSeparator() -> NSBox {
        let sep = NSBox()
        sep.boxType = .separator
        return sep
    }

    private func createSmallButton(title: String, action: Selector) -> NSButton {
        let btn = NSButton(title: title, target: self, action: action)
        btn.bezelStyle = .smallSquare
        btn.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([btn.widthAnchor.constraint(equalToConstant: 26)])
        return btn
    }

    private func createSmallButton(systemSymbol: String, action: Selector) -> NSButton {
        let btn: NSButton
        if let image = NSImage(systemSymbolName: systemSymbol, accessibilityDescription: nil) {
            btn = NSButton(image: image, target: self, action: action)
        } else {
            let fallback = systemSymbol == "chevron.up" ? "\u{25B2}" : "\u{25BC}"
            btn = NSButton(title: fallback, target: self, action: action)
        }
        btn.bezelStyle = .smallSquare
        btn.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([btn.widthAnchor.constraint(equalToConstant: 26)])
        return btn
    }

    // MARK: - General Actions

    @objc private func iconSizeChanged(_ sender: NSSegmentedControl) {
        let sizes: [CGFloat] = [36, 48, 64]
        configuration.iconSize = sizes[sender.selectedSegment]
    }

    @objc private func launchAtLoginChanged(_ sender: NSButton) {
        if #available(macOS 13.0, *) {
            do {
                if sender.state == .on {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
            } catch {
                let alert = NSAlert()
                alert.messageText = "Error"
                alert.informativeText = "Failed to change launch at login setting: \(error.localizedDescription)"
                alert.runModal()
                sender.state = sender.state == .on ? .off : .on
            }
        }
    }

    @objc private func showRunningAppsChanged(_ sender: NSButton) {
        configuration.showRunningApps = sender.state == .on
    }

    @objc private func autoShrinkSpacingChanged(_ sender: NSButton) {
        configuration.autoShrinkSpacing = sender.state == .on
    }

    @objc private func autoShrinkIconsChanged(_ sender: NSButton) {
        configuration.autoShrinkIcons = sender.state == .on
    }

    @objc private func showLauncherChanged(_ sender: NSButton) {
        configuration.showLauncher = sender.state == .on
    }

    @objc private func showSystemDock() {
        systemDockManager.restoreDock()
    }

    @objc private func hideSystemDock() {
        systemDockManager.saveDockSettings()
        systemDockManager.hideDock()
    }

    // MARK: - App Actions

    @objc private func addApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = false

        panel.beginSheetModal(for: window!) { response in
            guard response == .OK, let url = panel.url else { return }
            guard let item = DockItem.from(appURL: url) else { return }
            guard !self.configuration.items.contains(where: { $0.bundleId == item.bundleId }) else { return }
            self.configuration.addItem(item)
            self.appTableView.reloadData()
        }
    }

    @objc private func removeApp() {
        let row = appTableView.selectedRow
        guard row >= 0, row < configuration.items.count else { return }
        let item = configuration.items[row]
        configuration.removeItem(bundleId: item.bundleId)
        appTableView.reloadData()
    }

    @objc private func moveAppUp() {
        let row = appTableView.selectedRow
        guard row > 0 else { return }
        configuration.moveItem(from: row, to: row - 1)
        appTableView.reloadData()
        appTableView.selectRowIndexes(IndexSet(integer: row - 1), byExtendingSelection: false)
    }

    @objc private func moveAppDown() {
        let row = appTableView.selectedRow
        guard row >= 0, row < configuration.items.count - 1 else { return }
        configuration.moveItem(from: row, to: row + 1)
        appTableView.reloadData()
        appTableView.selectRowIndexes(IndexSet(integer: row + 1), byExtendingSelection: false)
    }

    @objc private func importSystemDock() {
        configuration.importSystemDock()
        appTableView.reloadData()
    }

    // MARK: - Folder Actions

    @objc private func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser

        panel.beginSheetModal(for: window!) { response in
            guard response == .OK, let url = panel.url else { return }
            let name = url.lastPathComponent
            let folder = DockConfiguration.FinderFolder(name: name, path: url.path)
            guard !self.configuration.finderFolders.contains(where: { $0.path == folder.path }) else { return }
            var folders = self.configuration.finderFolders
            folders.append(folder)
            self.configuration.finderFolders = folders
            self.folderTableView.reloadData()
        }
    }

    @objc private func removeFolder() {
        let row = folderTableView.selectedRow
        guard row >= 0, row < configuration.finderFolders.count else { return }
        var folders = configuration.finderFolders
        folders.remove(at: row)
        configuration.finderFolders = folders
        folderTableView.reloadData()
    }

    @objc private func moveFolderUp() {
        let row = folderTableView.selectedRow
        guard row > 0 else { return }
        var folders = configuration.finderFolders
        folders.swapAt(row, row - 1)
        configuration.finderFolders = folders
        folderTableView.reloadData()
        folderTableView.selectRowIndexes(IndexSet(integer: row - 1), byExtendingSelection: false)
    }

    @objc private func moveFolderDown() {
        let row = folderTableView.selectedRow
        guard row >= 0, row < configuration.finderFolders.count - 1 else { return }
        var folders = configuration.finderFolders
        folders.swapAt(row, row + 1)
        configuration.finderFolders = folders
        folderTableView.reloadData()
        folderTableView.selectRowIndexes(IndexSet(integer: row + 1), byExtendingSelection: false)
    }

    @objc private func resetFolders() {
        configuration.resetFinderFoldersToDefault()
        folderTableView.reloadData()
    }
}

// MARK: - NSTableViewDataSource & Delegate

extension SettingsWindowController: NSTableViewDataSource, NSTableViewDelegate {

    func numberOfRows(in tableView: NSTableView) -> Int {
        if tableView === folderTableView {
            return configuration.finderFolders.count
        }
        return configuration.items.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        if tableView === folderTableView {
            return createFolderCell(for: row)
        }
        return createAppCell(for: row)
    }

    // MARK: - Drag & Drop

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? {
        NSString(string: "\(row)")
    }

    func tableView(_ tableView: NSTableView, validateDrop info: any NSDraggingInfo, proposedRow row: Int, proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
        guard dropOperation == .above else { return [] }

        // Internal reorder
        if info.draggingSource as? NSTableView === tableView {
            return .move
        }

        // External drop from Finder
        guard let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL],
              !urls.isEmpty else { return [] }

        if tableView === appTableView {
            // Accept only .app bundles
            let hasApps = urls.contains { $0.pathExtension.lowercased() == "app" }
            return hasApps ? .copy : []
        } else if tableView === folderTableView {
            // Accept only directories
            var isDir: ObjCBool = false
            let hasFolders = urls.contains {
                FileManager.default.fileExists(atPath: $0.path, isDirectory: &isDir) && isDir.boolValue && $0.pathExtension.lowercased() != "app"
            }
            return hasFolders ? .copy : []
        }

        return []
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: any NSDraggingInfo, row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
        // Internal reorder
        if info.draggingSource as? NSTableView === tableView {
            guard let str = info.draggingPasteboard.string(forType: .string),
                  let sourceRow = Int(str) else { return false }

            let destRow = sourceRow < row ? row - 1 : row

            if tableView === folderTableView {
                guard sourceRow >= 0, sourceRow < configuration.finderFolders.count else { return false }
                var folders = configuration.finderFolders
                let item = folders.remove(at: sourceRow)
                folders.insert(item, at: destRow)
                configuration.finderFolders = folders
                folderTableView.reloadData()
                folderTableView.selectRowIndexes(IndexSet(integer: destRow), byExtendingSelection: false)
            } else {
                guard sourceRow >= 0, sourceRow < configuration.items.count else { return false }
                configuration.moveItem(from: sourceRow, to: destRow)
                appTableView.reloadData()
                appTableView.selectRowIndexes(IndexSet(integer: destRow), byExtendingSelection: false)
            }

            return true
        }

        // External drop from Finder
        guard let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL] else { return false }

        if tableView === appTableView {
            var added = false
            for url in urls where url.pathExtension.lowercased() == "app" {
                guard let item = DockItem.from(appURL: url) else { continue }
                guard !configuration.items.contains(where: { $0.bundleId == item.bundleId }) else { continue }
                configuration.addItem(item)
                added = true
            }
            if added { appTableView.reloadData() }
            return added
        } else if tableView === folderTableView {
            var added = false
            for url in urls {
                var isDir: ObjCBool = false
                guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir),
                      isDir.boolValue,
                      url.pathExtension.lowercased() != "app" else { continue }
                let folder = DockConfiguration.FinderFolder(name: url.lastPathComponent, path: url.path)
                guard !configuration.finderFolders.contains(where: { $0.path == folder.path }) else { continue }
                var folders = configuration.finderFolders
                folders.append(folder)
                configuration.finderFolders = folders
                added = true
            }
            if added { folderTableView.reloadData() }
            return added
        }

        return false
    }

    private func createAppCell(for row: Int) -> NSView {
        let item = configuration.items[row]

        let cell = NSTableCellView()
        let imageView = NSImageView()
        imageView.image = item.icon
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.translatesAutoresizingMaskIntoConstraints = false

        let textField = NSTextField(labelWithString: item.displayName)
        textField.translatesAutoresizingMaskIntoConstraints = false

        cell.addSubview(imageView)
        cell.addSubview(textField)

        NSLayoutConstraint.activate([
            imageView.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
            imageView.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            imageView.widthAnchor.constraint(equalToConstant: 24),
            imageView.heightAnchor.constraint(equalToConstant: 24),
            textField.leadingAnchor.constraint(equalTo: imageView.trailingAnchor, constant: 8),
            textField.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            textField.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -4),
        ])

        return cell
    }

    private func createFolderCell(for row: Int) -> NSView {
        let folder = configuration.finderFolders[row]

        let cell = NSTableCellView()
        let imageView = NSImageView()
        let icon = NSWorkspace.shared.icon(forFile: folder.path)
        icon.size = NSSize(width: 20, height: 20)
        imageView.image = icon
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.translatesAutoresizingMaskIntoConstraints = false

        let textField = NSTextField(labelWithString: folder.name)
        textField.translatesAutoresizingMaskIntoConstraints = false

        let pathField = NSTextField(labelWithString: folder.path)
        pathField.font = .systemFont(ofSize: 10)
        pathField.textColor = .secondaryLabelColor
        pathField.lineBreakMode = .byTruncatingMiddle
        pathField.translatesAutoresizingMaskIntoConstraints = false

        cell.addSubview(imageView)
        cell.addSubview(textField)
        cell.addSubview(pathField)

        NSLayoutConstraint.activate([
            imageView.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
            imageView.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            imageView.widthAnchor.constraint(equalToConstant: 20),
            imageView.heightAnchor.constraint(equalToConstant: 20),
            textField.leadingAnchor.constraint(equalTo: imageView.trailingAnchor, constant: 8),
            textField.topAnchor.constraint(equalTo: cell.topAnchor, constant: 4),
            textField.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -4),
            pathField.leadingAnchor.constraint(equalTo: textField.leadingAnchor),
            pathField.topAnchor.constraint(equalTo: textField.bottomAnchor, constant: 0),
            pathField.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -4),
        ])

        return cell
    }
}
