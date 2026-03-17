import AppKit

struct LauncherApp: Codable, Identifiable, Equatable {
    var id: String { bundleId }
    let bundleId: String
    let path: String
    var order: Int

    var displayName: String {
        let url = URL(fileURLWithPath: path)
        return url.deletingPathExtension().lastPathComponent
    }

    var icon: NSImage {
        NSWorkspace.shared.icon(forFile: path)
    }

    var appURL: URL {
        URL(fileURLWithPath: path)
    }

    var isInstalled: Bool {
        FileManager.default.fileExists(atPath: path)
    }

    static func from(appURL: URL) -> LauncherApp? {
        guard let bundle = Bundle(url: appURL),
              let bundleId = bundle.bundleIdentifier else { return nil }
        return LauncherApp(bundleId: bundleId, path: appURL.path, order: 0)
    }
}

struct LauncherFolder: Codable, Identifiable, Equatable {
    let id: String
    var name: String
    var items: [LauncherApp]
    var order: Int

    init(name: String, items: [LauncherApp], order: Int) {
        self.id = UUID().uuidString
        self.name = name
        self.items = items
        self.order = order
    }
}

enum LauncherItem: Codable, Identifiable, Equatable {
    case app(LauncherApp)
    case folder(LauncherFolder)

    var id: String {
        switch self {
        case .app(let app): return app.id
        case .folder(let folder): return folder.id
        }
    }

    var order: Int {
        get {
            switch self {
            case .app(let app): return app.order
            case .folder(let folder): return folder.order
            }
        }
        set {
            switch self {
            case .app(var app):
                app.order = newValue
                self = .app(app)
            case .folder(var folder):
                folder.order = newValue
                self = .folder(folder)
            }
        }
    }

    var displayName: String {
        switch self {
        case .app(let app): return app.displayName
        case .folder(let folder): return folder.name
        }
    }
}
