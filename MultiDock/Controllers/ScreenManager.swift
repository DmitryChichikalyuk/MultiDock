import AppKit

final class ScreenManager: NSObject {

    let configuration: DockConfiguration
    private let appLauncher: AppLauncher
    private let launcherManager: LauncherManager?
    private var panels: [String: DockPanelWindow] = [:]
    private var runningAppsObserver: NSObjectProtocol?

    init(configuration: DockConfiguration, appLauncher: AppLauncher, launcherManager: LauncherManager? = nil) {
        self.configuration = configuration
        self.appLauncher = appLauncher
        self.launcherManager = launcherManager
        super.init()

        // Observe screen changes
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screenParametersChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )

        // Observe running apps changes
        runningAppsObserver = NotificationCenter.default.addObserver(
            forName: .runningAppsChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.updateRunningIndicators()
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        if let observer = runningAppsObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    // MARK: - Public

    func setupPanels() {
        rebuildPanels()
        updateRunningIndicators()
    }

    // MARK: - Private

    private func rebuildPanels() {
        for (_, panel) in panels {
            panel.close()
        }
        panels.removeAll()

        for screen in NSScreen.screens {
            let key = screenKey(for: screen)
            let panel = DockPanelWindow(screen: screen, configuration: configuration, appLauncher: appLauncher)
            panel.launcherManager = launcherManager
            panel.orderFront(nil)
            panels[key] = panel
        }
    }

    @objc private func screenParametersChanged() {
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(doRebuild), object: nil)
        perform(#selector(doRebuild), with: nil, afterDelay: 0.5)
    }

    @objc private func doRebuild() {
        rebuildPanels()
        updateRunningIndicators()
    }

    private func updateRunningIndicators() {
        let bundleIds = appLauncher.runningBundleIds
        for (_, panel) in panels {
            panel.updateRunningApps(bundleIds)
        }
    }

    private func screenKey(for screen: NSScreen) -> String {
        let screenNumber = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0
        return "\(screenNumber)"
    }
}
