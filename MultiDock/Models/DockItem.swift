import AppKit

struct DockItem: Codable, Identifiable, Equatable {
    var id: String { bundleId }
    let bundleId: String
    let path: String
    var order: Int

    var displayName: String {
        let url = URL(fileURLWithPath: path)
        let name = url.deletingPathExtension().lastPathComponent
        return name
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

    static func from(appURL: URL) -> DockItem? {
        guard let bundle = Bundle(url: appURL),
              let bundleId = bundle.bundleIdentifier else {
            return nil
        }
        return DockItem(bundleId: bundleId, path: appURL.path, order: 0)
    }
}
