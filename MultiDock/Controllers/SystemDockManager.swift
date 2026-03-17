import Foundation
import AppKit

final class SystemDockManager {

    struct DockBackup: Codable {
        var autohide: Bool
        var autohideDelay: Double?
        var autohideTimeModifier: Double?
        var savedAt: String
    }

    private var backupURL: URL {
        DockConfiguration.supportDirectory.appendingPathComponent("dock-backup.json")
    }

    // MARK: - Public

    func saveDockSettings() {
        let autohide = readDefault("autohide") == "1"
        let delay = Double(readDefault("autohide-delay") ?? "")
        let timeModifier = Double(readDefault("autohide-time-modifier") ?? "")

        let backup = DockBackup(
            autohide: autohide,
            autohideDelay: delay,
            autohideTimeModifier: timeModifier,
            savedAt: ISO8601DateFormatter().string(from: Date())
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = .prettyPrinted
        if let data = try? encoder.encode(backup) {
            try? data.write(to: backupURL, options: .atomic)
        }
    }

    func hideDock() {
        runDefaults(["write", "com.apple.dock", "autohide", "-bool", "true"])
        runDefaults(["write", "com.apple.dock", "autohide-delay", "-float", "1000"])
        runDefaults(["write", "com.apple.dock", "autohide-time-modifier", "-float", "0"])
        restartDock()
    }

    func restoreDock() {
        guard let data = try? Foundation.Data(contentsOf: backupURL),
              let backup = try? JSONDecoder().decode(DockBackup.self, from: data) else {
            // No backup — restore to defaults
            runDefaults(["delete", "com.apple.dock", "autohide-delay"])
            runDefaults(["delete", "com.apple.dock", "autohide-time-modifier"])
            restartDock()
            return
        }

        runDefaults(["write", "com.apple.dock", "autohide", "-bool", backup.autohide ? "true" : "false"])

        if let delay = backup.autohideDelay {
            runDefaults(["write", "com.apple.dock", "autohide-delay", "-float", String(delay)])
        } else {
            runDefaults(["delete", "com.apple.dock", "autohide-delay"])
        }

        if let modifier = backup.autohideTimeModifier {
            runDefaults(["write", "com.apple.dock", "autohide-time-modifier", "-float", String(modifier)])
        } else {
            runDefaults(["delete", "com.apple.dock", "autohide-time-modifier"])
        }

        restartDock()

        // Remove backup file
        try? FileManager.default.removeItem(at: backupURL)
    }

    func checkOrphanedBackup() {
        guard FileManager.default.fileExists(atPath: backupURL.path) else { return }

        DispatchQueue.main.async {
            let alert = NSAlert()
            alert.messageText = "Saved Dock settings found"
            alert.informativeText = "It looks like MultiDock terminated unexpectedly. Would you like to restore the original System Dock settings?"
            alert.alertStyle = .warning
            alert.addButton(withTitle: "Restore")
            alert.addButton(withTitle: "Don't Restore")

            let response = alert.runModal()
            if response == .alertFirstButtonReturn {
                self.restoreDock()
            } else {
                // Remove stale backup
                try? FileManager.default.removeItem(at: self.backupURL)
            }
        }
    }

    func showDock() {
        restoreDock()
    }

    // MARK: - Private

    private func readDefault(_ key: String) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        process.arguments = ["read", "com.apple.dock", key]

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()

        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return nil
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @discardableResult
    private func runDefaults(_ arguments: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        process.arguments = arguments
        process.standardOutput = Pipe()
        process.standardError = Pipe()

        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0
        } catch {
            return false
        }
    }

    private func restartDock() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        process.arguments = ["Dock"]
        process.standardOutput = Pipe()
        process.standardError = Pipe()

        try? process.run()
        process.waitUntilExit()
    }
}
