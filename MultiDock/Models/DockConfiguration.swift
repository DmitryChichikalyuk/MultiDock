import AppKit

final class DockConfiguration {

    /// A folder entry for the Finder picker
    struct FinderFolder: Codable, Equatable {
        var name: String
        var path: String
    }

    struct Data: Codable {
        var version: Int = 1
        var iconSize: CGFloat = 48
        var showRunningApps: Bool = true
        var autoShrinkSpacing: Bool = true
        var autoShrinkIcons: Bool = true
        var showLauncher: Bool = false
        var launcherPosition: Int = -1  // -1 = last (after all items)
        var items: [DockItem] = []
        var finderFolders: [FinderFolder]?  // nil = use defaults

        init(version: Int = 1, iconSize: CGFloat = 48, showRunningApps: Bool = true,
             autoShrinkSpacing: Bool = true, autoShrinkIcons: Bool = true,
             showLauncher: Bool = false, launcherPosition: Int = -1,
             items: [DockItem] = [], finderFolders: [FinderFolder]? = nil) {
            self.version = version
            self.iconSize = iconSize
            self.showRunningApps = showRunningApps
            self.autoShrinkSpacing = autoShrinkSpacing
            self.autoShrinkIcons = autoShrinkIcons
            self.showLauncher = showLauncher
            self.launcherPosition = launcherPosition
            self.items = items
            self.finderFolders = finderFolders
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
            iconSize = try container.decodeIfPresent(CGFloat.self, forKey: .iconSize) ?? 48
            showRunningApps = try container.decodeIfPresent(Bool.self, forKey: .showRunningApps) ?? true
            autoShrinkSpacing = try container.decodeIfPresent(Bool.self, forKey: .autoShrinkSpacing) ?? true
            autoShrinkIcons = try container.decodeIfPresent(Bool.self, forKey: .autoShrinkIcons) ?? true
            showLauncher = try container.decodeIfPresent(Bool.self, forKey: .showLauncher) ?? false
            launcherPosition = try container.decodeIfPresent(Int.self, forKey: .launcherPosition) ?? -1
            items = try container.decodeIfPresent([DockItem].self, forKey: .items) ?? []
            finderFolders = try container.decodeIfPresent([FinderFolder].self, forKey: .finderFolders)
        }
    }

    private(set) var data: Data
    private var saveDebounceTimer: Timer?

    var items: [DockItem] {
        get { data.items.sorted { $0.order < $1.order } }
        set {
            data.items = newValue.enumerated().map { index, item in
                var item = item
                item.order = index
                return item
            }
            scheduleSave()
            NotificationCenter.default.post(name: .dockConfigurationChanged, object: self)
        }
    }

    var iconSize: CGFloat {
        get { data.iconSize }
        set {
            data.iconSize = newValue
            scheduleSave()
            NotificationCenter.default.post(name: .dockConfigurationChanged, object: self)
        }
    }

    var showRunningApps: Bool {
        get { data.showRunningApps }
        set {
            data.showRunningApps = newValue
            scheduleSave()
            NotificationCenter.default.post(name: .dockConfigurationChanged, object: self)
        }
    }

    var autoShrinkSpacing: Bool {
        get { data.autoShrinkSpacing }
        set {
            data.autoShrinkSpacing = newValue
            scheduleSave()
            NotificationCenter.default.post(name: .dockConfigurationChanged, object: self)
        }
    }

    var autoShrinkIcons: Bool {
        get { data.autoShrinkIcons }
        set {
            data.autoShrinkIcons = newValue
            scheduleSave()
            NotificationCenter.default.post(name: .dockConfigurationChanged, object: self)
        }
    }

    var showLauncher: Bool {
        get { data.showLauncher }
        set {
            data.showLauncher = newValue
            scheduleSave()
            NotificationCenter.default.post(name: .dockConfigurationChanged, object: self)
        }
    }

    var launcherPosition: Int {
        get { data.launcherPosition }
        set {
            data.launcherPosition = newValue
            scheduleSave()
            NotificationCenter.default.post(name: .dockConfigurationChanged, object: self)
        }
    }

    /// Configured Finder folders, or default set if not customized
    var finderFolders: [FinderFolder] {
        get { data.finderFolders ?? Self.defaultFinderFolders() }
        set {
            data.finderFolders = newValue
            scheduleSave()
        }
    }

    /// Whether the user has customized Finder folders
    var hasCustomFinderFolders: Bool {
        data.finderFolders != nil
    }

    func resetFinderFoldersToDefault() {
        data.finderFolders = nil
        scheduleSave()
    }

    static func defaultFinderFolders() -> [FinderFolder] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return [
            FinderFolder(name: "Recents", path: "/System/Library/CoreServices/Finder.app/Contents/Resources/MyLibraries/myDocuments.cannedSearch"),
            FinderFolder(name: "Desktop", path: "\(home)/Desktop"),
            FinderFolder(name: "Documents", path: "\(home)/Documents"),
            FinderFolder(name: "Downloads", path: "\(home)/Downloads"),
            FinderFolder(name: "Applications", path: "/Applications"),
            FinderFolder(name: "Home", path: home),
            FinderFolder(name: "iCloud Drive", path: "\(home)/Library/Mobile Documents/com~apple~CloudDocs"),
        ]
    }

    init(data: Data) {
        self.data = data
    }

    // MARK: - Persistence

    static var supportDirectory: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("MultiDock")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static var configURL: URL {
        supportDirectory.appendingPathComponent("config.json")
    }

    static func load() -> DockConfiguration {
        let url = configURL
        if let data = try? Foundation.Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode(Data.self, from: data) {
            return DockConfiguration(data: decoded)
        }
        return DockConfiguration(data: defaultData())
    }

    func save() {
        let url = Self.configURL
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let encoded = try? encoder.encode(data) {
            try? encoded.write(to: url, options: .atomic)
        }
    }

    private func scheduleSave() {
        saveDebounceTimer?.invalidate()
        saveDebounceTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: false) { [weak self] _ in
            self?.save()
        }
    }

    // MARK: - Mutation

    func addItem(_ item: DockItem) {
        var newItems = items
        var newItem = item
        newItem.order = newItems.count
        newItems.append(newItem)
        items = newItems
    }

    func removeItem(bundleId: String) {
        items = items.filter { $0.bundleId != bundleId }
    }

    func moveItem(from: Int, to: Int) {
        var current = items
        let item = current.remove(at: from)
        current.insert(item, at: to)
        items = current
    }

    // MARK: - Import System Dock

    func importSystemDock() {
        guard let dockDefaults = UserDefaults(suiteName: "com.apple.dock"),
              let persistentApps = dockDefaults.array(forKey: "persistent-apps") as? [[String: Any]] else {
            return
        }

        var newItems: [DockItem] = []

        // Always keep Finder first
        newItems.append(DockItem(bundleId: "com.apple.finder", path: "/System/Library/CoreServices/Finder.app", order: 0))

        for (index, entry) in persistentApps.enumerated() {
            guard let tileData = entry["tile-data"] as? [String: Any],
                  let bundleId = tileData["bundle-identifier"] as? String else {
                continue
            }

            // Skip Finder (already added)
            if bundleId == "com.apple.finder" { continue }

            // Get path from file-data URL or resolve from bundle ID
            var appPath: String?
            if let fileData = tileData["file-data"] as? [String: Any],
               let urlString = fileData["_CFURLString"] as? String,
               let url = URL(string: urlString) {
                appPath = url.path
            }

            // Fallback: resolve path from bundle ID
            if appPath == nil || !FileManager.default.fileExists(atPath: appPath!) {
                if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) {
                    appPath = url.path
                }
            }

            guard let path = appPath else { continue }

            newItems.append(DockItem(bundleId: bundleId, path: path, order: index + 1))
        }

        if !newItems.isEmpty {
            items = newItems
        }
    }

    // MARK: - Defaults

    private static func defaultData() -> Data {
        Data(version: 1, iconSize: 48, items: [
            DockItem(bundleId: "com.apple.finder", path: "/System/Library/CoreServices/Finder.app", order: 0),
            DockItem(bundleId: "com.apple.Safari", path: "/Applications/Safari.app", order: 1),
            DockItem(bundleId: "com.apple.systempreferences", path: "/System/Applications/System Settings.app", order: 2),
            DockItem(bundleId: "com.apple.Terminal", path: "/System/Applications/Utilities/Terminal.app", order: 3),
            DockItem(bundleId: "com.apple.Notes", path: "/System/Applications/Notes.app", order: 4),
        ])
    }
}

extension Notification.Name {
    static let dockConfigurationChanged = Notification.Name("dockConfigurationChanged")
}
