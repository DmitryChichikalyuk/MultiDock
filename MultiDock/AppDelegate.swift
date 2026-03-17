import AppKit
import ApplicationServices

final class AppDelegate: NSObject, NSApplicationDelegate {

    private var screenManager: ScreenManager!
    private var appLauncher: AppLauncher!
    private var launcherManager: LauncherManager!
    private var systemDockManager: SystemDockManager!
    private var windowGuard: WindowGuard!
    private var statusItem: NSStatusItem?
    private var settingsWindowController: SettingsWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Set app icon explicitly (LSUIElement apps don't auto-set it)
        if let icon = NSImage(named: "AppIcon") {
            NSApp.applicationIconImage = icon
        }

        // Check for orphaned dock backup from previous crash
        systemDockManager = SystemDockManager()
        systemDockManager.checkOrphanedBackup()

        // Check Accessibility permission
        checkAccessibilityPermission()

        // Initialize components
        let configuration = DockConfiguration.load()
        let launcherConfiguration = LauncherConfiguration.load()
        appLauncher = AppLauncher()
        launcherManager = LauncherManager(configuration: launcherConfiguration)
        screenManager = ScreenManager(configuration: configuration, appLauncher: appLauncher, launcherManager: launcherManager)
        screenManager.setupPanels()

        // Hide system dock
        systemDockManager.saveDockSettings()
        systemDockManager.hideDock()

        // Start window guard to prevent windows from overlapping our dock
        windowGuard = WindowGuard()
        // Panel height = icon size + padding*2 + indicator + margins (padding=4, indicator=4, gap=4)
        let panelHeight = configuration.iconSize + 12 + 8
        windowGuard.start(panelHeight: panelHeight, bottomMargin: 8)

        // Setup menu bar status item
        setupStatusItem()

        // Register signal handlers for safe dock restoration
        setupSignalHandlers()
    }

    func applicationWillTerminate(_ notification: Notification) {
        windowGuard?.stop()
        systemDockManager.restoreDock()
    }

    // MARK: - Accessibility

    private func checkAccessibilityPermission() {
        let trusted = AXIsProcessTrusted()
        if !trusted {
            let alert = NSAlert()
            alert.messageText = "Accessibility Permission Required"
            alert.informativeText = "MultiDock uses Accessibility API to move windows between monitors.\n\nOpen System Settings → Privacy & Security → Accessibility and add MultiDock."
            alert.alertStyle = .warning
            alert.addButton(withTitle: "Open Settings")
            alert.addButton(withTitle: "Later")

            let response = alert.runModal()
            if response == .alertFirstButtonReturn {
                let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
                NSWorkspace.shared.open(url)
            }
        }
    }

    // MARK: - Status Item

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

        if let button = statusItem?.button {
            button.image = NSImage(systemSymbolName: "dock.rectangle", accessibilityDescription: "MultiDock")
        }

        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "MultiDock Settings\u{2026}", action: #selector(openSettings), keyEquivalent: ","))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Show System Dock", action: #selector(showSystemDock), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Hide System Dock", action: #selector(hideSystemDock), keyEquivalent: ""))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(quitApp), keyEquivalent: "q"))

        for item in menu.items {
            item.target = self
        }

        statusItem?.menu = menu
    }

    @objc private func openSettings() {
        if settingsWindowController == nil {
            settingsWindowController = SettingsWindowController(
                configuration: screenManager.configuration,
                systemDockManager: systemDockManager
            )
        }
        settingsWindowController?.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func showSystemDock() {
        systemDockManager.restoreDock()
    }

    @objc private func hideSystemDock() {
        systemDockManager.saveDockSettings()
        systemDockManager.hideDock()
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    // MARK: - Signal Handlers

    private func setupSignalHandlers() {
        let handler: @convention(c) (Int32) -> Void = { signal in
            SystemDockManager().restoreDock()
            exit(signal)
        }
        signal(SIGTERM, handler)
        signal(SIGINT, handler)
    }
}
