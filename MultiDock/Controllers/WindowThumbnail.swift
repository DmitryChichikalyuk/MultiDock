import AppKit
import ScreenCaptureKit

final class WindowThumbnail {

    private static let cache = NSCache<NSNumber, NSImage>()

    static func capture(windowId: CGWindowID, maxSize: NSSize) -> NSImage? {
        // Check cache
        let cacheKey = NSNumber(value: windowId)
        if let cached = cache.object(forKey: cacheKey) {
            return cached
        }

        guard windowId != 0 else { return nil }

        // Use ScreenCaptureKit (synchronous wrapper for popup use)
        var resultImage: NSImage?
        let semaphore = DispatchSemaphore(value: 0)

        Task {
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
                guard let scWindow = content.windows.first(where: { $0.windowID == windowId }) else {
                    semaphore.signal()
                    return
                }

                let filter = SCContentFilter(desktopIndependentWindow: scWindow)
                let config = SCStreamConfiguration()
                config.width = Int(maxSize.width * 2) // Retina
                config.height = Int(maxSize.height * 2)
                config.scalesToFit = true
                config.showsCursor = false

                let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                resultImage = NSImage(cgImage: image, size: maxSize)
            } catch {
                // Screen Recording permission denied or other error
            }
            semaphore.signal()
        }

        // Wait up to 2 seconds for capture
        _ = semaphore.wait(timeout: .now() + 2.0)

        if let image = resultImage {
            cache.setObject(image, forKey: cacheKey)
        }

        return resultImage
    }

    static func captureAsync(windowId: CGWindowID, maxSize: NSSize) async -> NSImage? {
        let cacheKey = NSNumber(value: windowId)
        if let cached = cache.object(forKey: cacheKey) {
            return cached
        }

        guard windowId != 0 else { return nil }

        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            guard let scWindow = content.windows.first(where: { $0.windowID == windowId }) else {
                return nil
            }

            let filter = SCContentFilter(desktopIndependentWindow: scWindow)
            let config = SCStreamConfiguration()
            config.width = Int(maxSize.width * 2)
            config.height = Int(maxSize.height * 2)
            config.scalesToFit = true
            config.showsCursor = false

            let cgImage = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            let image = NSImage(cgImage: cgImage, size: maxSize)
            cache.setObject(image, forKey: cacheKey)
            return image
        } catch {
            return nil
        }
    }

    static func clearCache() {
        cache.removeAllObjects()
    }

    static func hasScreenRecordingPermission() -> Bool {
        // ScreenCaptureKit will prompt automatically;
        // we can check by attempting a content query
        var hasPermission = false
        let semaphore = DispatchSemaphore(value: 0)

        Task {
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
                hasPermission = !content.windows.isEmpty
            } catch {
                hasPermission = false
            }
            semaphore.signal()
        }

        _ = semaphore.wait(timeout: .now() + 2.0)
        return hasPermission
    }
}
