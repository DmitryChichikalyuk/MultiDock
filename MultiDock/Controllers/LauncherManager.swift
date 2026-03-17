import AppKit

final class LauncherManager {

    let configuration: LauncherConfiguration
    private var activePanels: [LauncherPanel] = []
    private var folderPopup: LauncherFolderPopup?
    private var isVisible = false

    init(configuration: LauncherConfiguration) {
        self.configuration = configuration
    }

    // MARK: - Public

    var isOpen: Bool { isVisible }

    func toggle(on screen: NSScreen) {
        if isVisible {
            close()
        } else {
            open(on: screen)
        }
    }

    func open(on screen: NSScreen) {
        guard !isVisible else { return }
        isVisible = true

        // Scan for new apps on each open
        configuration.scanAndMerge()

        let panel = LauncherPanel(screen: screen)
        panel.launcherDelegate = self
        panel.configure(items: configuration.items)
        panel.showAnimated()
        activePanels.append(panel)

        debugLog("LauncherManager: opened on screen \(screen.localizedName)")
    }

    func close() {
        guard isVisible else { return }
        isVisible = false

        dismissFolderPopup()
        for panel in activePanels {
            panel.dismiss()
        }
        // Panels remove themselves via delegate callback
        debugLog("LauncherManager: closed")
    }

    // MARK: - Folder Popup

    private func showFolderPopup(folder: LauncherFolder, at point: NSPoint, parentPanel: LauncherPanel) {
        dismissFolderPopup()

        guard let screen = parentPanel.screen else { return }
        let popup = LauncherFolderPopup(folder: folder, anchorPoint: point, screen: screen)

        popup.onAppSelected = { [weak self] app in
            self?.launchApp(app)
            self?.close()
        }

        popup.onFolderRenamed = { [weak self] newName in
            guard let self = self else { return }
            if let idx = self.configuration.items.firstIndex(where: { $0.id == folder.id }) {
                self.configuration.renameFolder(folderIndex: idx, newName: newName)
            }
        }

        popup.onDismiss = { [weak self] in
            self?.dismissFolderPopup()
        }

        popup.orderFront(nil)
        parentPanel.addChildWindow(popup, ordered: .above)
        folderPopup = popup
    }

    private func dismissFolderPopup() {
        folderPopup?.close()
        folderPopup = nil
    }

    // MARK: - App Launch

    private func launchApp(_ app: LauncherApp) {
        let url = app.appURL
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: config) { _, error in
            if let error = error {
                debugLog("LauncherManager: failed to launch \(app.displayName): \(error)")
            }
        }
        debugLog("LauncherManager: launching \(app.displayName)")
    }
}

// MARK: - LauncherPanelDelegate

extension LauncherManager: LauncherPanelDelegate {

    func launcherPanelDidDismiss(_ panel: LauncherPanel) {
        activePanels.removeAll { $0 === panel }
        if activePanels.isEmpty {
            isVisible = false
            dismissFolderPopup()
        }
    }

    func launcherPanel(_ panel: LauncherPanel, didLaunchApp app: LauncherApp) {
        launchApp(app)
    }

    func launcherPanel(_ panel: LauncherPanel, didOpenFolder folder: LauncherFolder, at point: NSPoint) {
        showFolderPopup(folder: folder, at: point, parentPanel: panel)
    }

    func launcherPanel(_ panel: LauncherPanel, didMoveItem fromIndex: Int, toIndex: Int) {
        configuration.moveItem(from: fromIndex, to: toIndex)
        refreshAllPanels()
    }

    func launcherPanel(_ panel: LauncherPanel, didDropAppOnFolder appIndex: Int, folderIndex: Int) {
        configuration.addAppToFolder(appIndex: appIndex, folderIndex: folderIndex)
        refreshAllPanels()
    }

    func launcherPanel(_ panel: LauncherPanel, didCreateFolderFrom appIndex1: Int, appIndex2: Int) {
        configuration.createFolder(appIndex1: appIndex1, appIndex2: appIndex2)
        refreshAllPanels()
    }

    func launcherPanel(_ panel: LauncherPanel, didRemoveApp bundleId: String) {
        configuration.removeApp(bundleId: bundleId)
        refreshAllPanels()
    }

    func launcherPanel(_ panel: LauncherPanel, didReceiveDroppedApp url: URL) {
        guard let app = LauncherApp.from(appURL: url) else { return }
        // Check duplicates
        let existing = configuration.items.flatMap { item -> [String] in
            switch item {
            case .app(let a): return [a.bundleId]
            case .folder(let f): return f.items.map(\.bundleId)
            }
        }
        guard !existing.contains(app.bundleId) else { return }

        var items = configuration.items
        var newApp = app
        newApp.order = items.count
        items.append(.app(newApp))
        configuration.items = items
        refreshAllPanels()
    }

    private func refreshAllPanels() {
        let items = configuration.items
        for panel in activePanels {
            panel.configure(items: items)
        }
    }
}

extension Notification.Name {
    static let launcherToggle = Notification.Name("launcherToggle")
}
