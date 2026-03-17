import AppKit
import ApplicationServices

final class AppLauncher {

    private(set) var runningBundleIds: Set<String> = []
    private var observers: [NSObjectProtocol] = []

    init() {
        updateRunningApps()
        setupObservers()
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    // MARK: - Public

    func isRunning(bundleId: String) -> Bool {
        runningBundleIds.contains(bundleId)
    }

    func launch(item: DockItem, completion: (() -> Void)? = nil) {
        let url = item.appURL
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true

        NSWorkspace.shared.openApplication(at: url, configuration: config) { runningApp, error in
            guard error == nil, let app = runningApp else { return }

            // Wait for the app window to appear, then call completion
            guard let completion = completion else { return }

            DispatchQueue.main.async {
                self.waitForWindow(app: app, timeout: 5.0, completion: completion)
            }
        }
    }

    func activate(bundleId: String) {
        guard let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == bundleId }) else {
            return
        }
        app.activate()
    }

    func runningApplication(for bundleId: String) -> NSRunningApplication? {
        NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == bundleId }
    }

    // MARK: - Private

    private func setupObservers() {
        let workspace = NSWorkspace.shared.notificationCenter

        let launchObserver = workspace.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.updateRunningApps()
        }

        let terminateObserver = workspace.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.updateRunningApps()
        }

        observers = [launchObserver, terminateObserver]
    }

    private func updateRunningApps() {
        let newSet = Set(
            NSWorkspace.shared.runningApplications
                .compactMap { $0.bundleIdentifier }
        )
        runningBundleIds = newSet
        NotificationCenter.default.post(name: .runningAppsChanged, object: self)
    }

    private func waitForWindow(app: NSRunningApplication, timeout: TimeInterval, completion: @escaping () -> Void) {
        let startTime = Date()
        let pid = app.processIdentifier
        let timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { timer in
            // Check if app has windows via Accessibility API
            let axApp = AXUIElementCreateApplication(pid)
            var windowsRef: CFTypeRef?
            let result = AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &windowsRef)
            let hasWindows = (result == .success) && ((windowsRef as? [AXUIElement])?.isEmpty == false)

            if hasWindows {
                timer.invalidate()
                completion()
                return
            }

            if Date().timeIntervalSince(startTime) > timeout {
                timer.invalidate()
                completion()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
    }
}

extension Notification.Name {
    static let runningAppsChanged = Notification.Name("runningAppsChanged")
}
