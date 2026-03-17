import AppKit

final class LauncherConfiguration {

    struct Data: Codable {
        var version: Int = 1
        var items: [LauncherItem] = []
        var excludedBundleIds: [String] = []

        init(version: Int = 1, items: [LauncherItem] = [], excludedBundleIds: [String] = []) {
            self.version = version
            self.items = items
            self.excludedBundleIds = excludedBundleIds
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
            items = try container.decodeIfPresent([LauncherItem].self, forKey: .items) ?? []
            excludedBundleIds = try container.decodeIfPresent([String].self, forKey: .excludedBundleIds) ?? []
        }
    }

    private(set) var data: Data
    private var saveDebounceTimer: Timer?

    var items: [LauncherItem] {
        get { data.items.sorted { $0.order < $1.order } }
        set {
            data.items = newValue.enumerated().map { index, item in
                var item = item
                item.order = index
                return item
            }
            scheduleSave()
            NotificationCenter.default.post(name: .launcherConfigurationChanged, object: self)
        }
    }

    var excludedBundleIds: [String] {
        get { data.excludedBundleIds }
        set {
            data.excludedBundleIds = newValue
            scheduleSave()
        }
    }

    init(data: Data) {
        self.data = data
    }

    // MARK: - Scanning

    private static let scanDirectories: [String] = {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return [
            "/Applications",
            "/Applications/Utilities",
            "/System/Applications",
            "/System/Applications/Utilities",
            "\(home)/Applications",
        ]
    }()

    func scanAndMerge() {
        let discovered = Self.discoverApps()
        let existingBundleIds = Set(allAppBundleIds())
        let excludedSet = Set(data.excludedBundleIds)

        var currentItems = items
        var maxOrder = currentItems.map(\.order).max() ?? -1

        // Remove items whose apps no longer exist
        currentItems = currentItems.compactMap { item in
            switch item {
            case .app(let app):
                return app.isInstalled ? item : nil
            case .folder(var folder):
                folder.items = folder.items.filter { $0.isInstalled }
                return folder.items.isEmpty ? nil : .folder(folder)
            }
        }

        // Add newly discovered apps
        for app in discovered {
            if existingBundleIds.contains(app.bundleId) { continue }
            if excludedSet.contains(app.bundleId) { continue }
            maxOrder += 1
            var newApp = app
            newApp.order = maxOrder
            currentItems.append(.app(newApp))
        }

        items = currentItems
    }

    private func allAppBundleIds() -> [String] {
        var result: [String] = []
        for item in data.items {
            switch item {
            case .app(let app):
                result.append(app.bundleId)
            case .folder(let folder):
                result.append(contentsOf: folder.items.map(\.bundleId))
            }
        }
        return result
    }

    static func discoverApps() -> [LauncherApp] {
        var apps: [String: LauncherApp] = [:] // bundleId → app

        for dir in scanDirectories {
            let url = URL(fileURLWithPath: dir)
            guard let contents = try? FileManager.default.contentsOfDirectory(
                at: url, includingPropertiesForKeys: [.isApplicationKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for fileURL in contents {
                guard fileURL.pathExtension == "app" else { continue }
                guard let app = LauncherApp.from(appURL: fileURL) else { continue }
                if apps[app.bundleId] == nil {
                    apps[app.bundleId] = app
                }
            }
        }

        return apps.values.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }

    // MARK: - Mutation

    func removeApp(bundleId: String) {
        var current = items
        current = current.compactMap { item in
            switch item {
            case .app(let app):
                return app.bundleId == bundleId ? nil : item
            case .folder(var folder):
                folder.items = folder.items.filter { $0.bundleId != bundleId }
                return folder.items.isEmpty ? nil : .folder(folder)
            }
        }
        if !excludedBundleIds.contains(bundleId) {
            data.excludedBundleIds.append(bundleId)
        }
        items = current
    }

    func moveItem(from sourceIndex: Int, to destIndex: Int) {
        var current = items
        guard sourceIndex >= 0, sourceIndex < current.count else { return }
        let item = current.remove(at: sourceIndex)
        let insertAt = min(destIndex, current.count)
        current.insert(item, at: insertAt)
        items = current
    }

    func createFolder(appIndex1: Int, appIndex2: Int) {
        var current = items
        guard appIndex1 >= 0, appIndex1 < current.count,
              appIndex2 >= 0, appIndex2 < current.count,
              appIndex1 != appIndex2 else { return }

        guard case .app(let app1) = current[appIndex1],
              case .app(let app2) = current[appIndex2] else { return }

        // Determine folder name from app category
        let folderName = categoryName(for: app1) ?? categoryName(for: app2) ?? "New Folder"

        let folder = LauncherFolder(
            name: folderName,
            items: [app1, app2],
            order: min(app1.order, app2.order)
        )

        // Remove both apps, insert folder at earlier position
        let removeIndices = [appIndex1, appIndex2].sorted().reversed()
        for idx in removeIndices {
            current.remove(at: idx)
        }
        let insertAt = min(min(appIndex1, appIndex2), current.count)
        current.insert(.folder(folder), at: insertAt)
        items = current
    }

    func addAppToFolder(appIndex: Int, folderIndex: Int) {
        var current = items
        guard appIndex >= 0, appIndex < current.count,
              folderIndex >= 0, folderIndex < current.count else { return }
        guard case .app(let app) = current[appIndex],
              case .folder(var folder) = current[folderIndex] else { return }

        folder.items.append(app)
        current[folderIndex] = .folder(folder)
        current.remove(at: appIndex > folderIndex ? appIndex : appIndex)
        items = current
    }

    func removeAppFromFolder(bundleId: String, folderIndex: Int) {
        var current = items
        guard folderIndex >= 0, folderIndex < current.count,
              case .folder(var folder) = current[folderIndex] else { return }

        guard let app = folder.items.first(where: { $0.bundleId == bundleId }) else { return }
        folder.items.removeAll { $0.bundleId == bundleId }

        if folder.items.count <= 1 {
            // Dissolve folder
            let remaining = folder.items
            current.remove(at: folderIndex)
            for (i, remainingApp) in remaining.enumerated() {
                current.insert(.app(remainingApp), at: min(folderIndex + i, current.count))
            }
            // Insert the removed app after the dissolved folder contents
            current.insert(.app(app), at: min(folderIndex + remaining.count, current.count))
        } else {
            current[folderIndex] = .folder(folder)
            current.insert(.app(app), at: min(folderIndex + 1, current.count))
        }

        items = current
    }

    func renameFolder(folderIndex: Int, newName: String) {
        var current = items
        guard folderIndex >= 0, folderIndex < current.count,
              case .folder(var folder) = current[folderIndex] else { return }
        folder.name = newName
        current[folderIndex] = .folder(folder)
        items = current
    }

    private func categoryName(for app: LauncherApp) -> String? {
        guard let bundle = Bundle(url: app.appURL),
              let category = bundle.infoDictionary?["LSApplicationCategoryType"] as? String else {
            return nil
        }
        // Map category UTIs to human-readable names
        let mapping: [String: String] = [
            "public.app-category.developer-tools": "Developer",
            "public.app-category.business": "Business",
            "public.app-category.education": "Education",
            "public.app-category.entertainment": "Entertainment",
            "public.app-category.finance": "Finance",
            "public.app-category.games": "Games",
            "public.app-category.graphics-design": "Design",
            "public.app-category.healthcare-fitness": "Health",
            "public.app-category.lifestyle": "Lifestyle",
            "public.app-category.medical": "Medical",
            "public.app-category.music": "Music",
            "public.app-category.news": "News",
            "public.app-category.photography": "Photo & Video",
            "public.app-category.productivity": "Productivity",
            "public.app-category.reference": "Reference",
            "public.app-category.social-networking": "Social",
            "public.app-category.sports": "Sports",
            "public.app-category.travel": "Travel",
            "public.app-category.utilities": "Utilities",
            "public.app-category.video": "Video",
            "public.app-category.weather": "Weather",
        ]
        return mapping[category]
    }

    // MARK: - Persistence

    static var configURL: URL {
        DockConfiguration.supportDirectory.appendingPathComponent("launcher-config.json")
    }

    static func load() -> LauncherConfiguration {
        let url = configURL
        if let data = try? Foundation.Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode(Data.self, from: data) {
            return LauncherConfiguration(data: decoded)
        }
        return LauncherConfiguration(data: Data())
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
}

extension Notification.Name {
    static let launcherConfigurationChanged = Notification.Name("launcherConfigurationChanged")
}
