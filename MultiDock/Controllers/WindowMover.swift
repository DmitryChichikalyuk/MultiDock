import AppKit
import ApplicationServices
import ScreenCaptureKit

private let kAXFullScreenAttr = "AXFullScreen"

struct WindowInfo {
    let title: String
    var windowId: CGWindowID
    let frame: CGRect
    let axWindow: AXUIElement
    let isMinimized: Bool
    let isFullScreen: Bool
    let screenIndex: Int
}

final class WindowMover {

    /// Height of the MultiDock panel + bottom margin, used to avoid placing windows over the dock
    var dockPanelHeight: CGFloat = 0

    // MARK: - Get Windows (fast, AX only, no ScreenCaptureKit)

    func getWindows(for bundleId: String) -> [WindowInfo] {
        guard let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == bundleId }) else {
            return []
        }

        let pid = app.processIdentifier
        let axApp = AXUIElementCreateApplication(pid)

        var windowsRef: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &windowsRef)
        guard result == .success, let axWindows = windowsRef as? [AXUIElement] else {
            return []
        }

        var windows: [WindowInfo] = []

        debugLog("getWindows(\(bundleId)): \(axWindows.count) AX windows")

        for axWindow in axWindows {
            let title = axAttribute(axWindow, kAXTitleAttribute) as? String ?? ""
            let position = axPointAttribute(axWindow, kAXPositionAttribute) ?? .zero
            let size = axSizeAttribute(axWindow, kAXSizeAttribute) ?? .zero
            let isMinimized = (axAttribute(axWindow, kAXMinimizedAttribute) as? Bool) ?? false
            let isFullScreen = (axAttribute(axWindow, kAXFullScreenAttr) as? Bool) ?? false
            let role = axAttribute(axWindow, kAXRoleAttribute) as? String ?? ""
            let subrole = axAttribute(axWindow, kAXSubroleAttribute) as? String ?? ""

            debugLog("  AX: title='\(title)' size=\(size) pos=\(position) minimized=\(isMinimized) role=\(role) subrole=\(subrole)")

            // Skip windows with no size (menu bar extras, etc.)
            guard size.width > 0 && size.height > 0 else { continue }

            // Skip Finder desktop window (spans all screens, no title)
            if bundleId == "com.apple.finder" && title.isEmpty && size.width > 2000 && size.height > 1500 {
                continue
            }

            let frame = CGRect(origin: position, size: size)
            let screenIdx = screenIndex(for: frame)

            let info = WindowInfo(
                title: title,
                windowId: 0, // filled later by resolveWindowIds if needed
                frame: frame,
                axWindow: axWindow,
                isMinimized: isMinimized,
                isFullScreen: isFullScreen,
                screenIndex: screenIdx
            )
            windows.append(info)
        }

        return windows
    }

    // MARK: - Resolve Window IDs (async, for thumbnails)

    func resolveWindowIds(for bundleId: String, windows: [WindowInfo], completion: @escaping ([WindowInfo]) -> Void) {
        guard let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == bundleId }) else {
            completion(windows)
            return
        }

        let pid = app.processIdentifier

        Task {
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
                let scWindows = content.windows.filter { $0.owningApplication?.processID == pid }

                debugLog("resolveWindowIds: \(scWindows.count) SC windows for pid \(pid)")
                for scw in scWindows {
                    debugLog("  SC: id=\(scw.windowID) title='\(scw.title ?? "")' frame=\(scw.frame)")
                }

                var updated = windows
                var usedScIds = Set<CGWindowID>()

                // Helper to check frame proximity (±10px tolerance)
                func framesMatch(_ f1: CGRect, _ f2: CGRect) -> Bool {
                    abs(f1.origin.x - f2.origin.x) < 10 &&
                    abs(f1.origin.y - f2.origin.y) < 10 &&
                    abs(f1.width - f2.width) < 10 &&
                    abs(f1.height - f2.height) < 10
                }

                for i in 0..<updated.count {
                    let axTitle = updated[i].title
                    let axFrame = updated[i].frame

                    // 1. Best match: title + frame together (handles duplicate titles like "Zoom Meeting")
                    if !axTitle.isEmpty,
                       let match = scWindows.first(where: {
                           $0.title == axTitle &&
                           !usedScIds.contains($0.windowID) &&
                           framesMatch($0.frame, axFrame)
                       }) {
                        updated[i].windowId = match.windowID
                        usedScIds.insert(match.windowID)
                        debugLog("  Matched by title+frame: '\(axTitle)' \(axFrame) -> id=\(match.windowID)")
                    }
                    // 2. Fallback: frame only (for windows with empty or mismatched titles)
                    else if let match = scWindows.first(where: {
                        !usedScIds.contains($0.windowID) &&
                        framesMatch($0.frame, axFrame)
                    }) {
                        updated[i].windowId = match.windowID
                        usedScIds.insert(match.windowID)
                        debugLog("  Matched by frame: \(axFrame) -> id=\(match.windowID)")
                    }
                    // 3. Last resort: title only (for minimized windows where frame may differ)
                    else if !axTitle.isEmpty,
                            let match = scWindows.first(where: { $0.title == axTitle && !usedScIds.contains($0.windowID) }) {
                        updated[i].windowId = match.windowID
                        usedScIds.insert(match.windowID)
                        debugLog("  Matched by title only: '\(axTitle)' -> id=\(match.windowID)")
                    }
                    else {
                        debugLog("  No match for: title='\(axTitle)' frame=\(axFrame)")
                    }
                }

                await MainActor.run {
                    completion(updated)
                }
            } catch {
                debugLog("resolveWindowIds error: \(error)")
                await MainActor.run {
                    completion(windows)
                }
            }
        }
    }

    // MARK: - Move Window

    func moveWindow(_ axWindow: AXUIElement, to screen: NSScreen) {
        if let isFullScreen = axAttribute(axWindow, kAXFullScreenAttr) as? Bool, isFullScreen {
            return
        }

        if let isMinimized = axAttribute(axWindow, kAXMinimizedAttribute) as? Bool, isMinimized {
            AXUIElementSetAttributeValue(axWindow, kAXMinimizedAttribute as CFString, false as CFTypeRef)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [self] in
                performMove(axWindow, to: screen)
            }
            return
        }

        performMove(axWindow, to: screen)
    }

    func moveFirstWindow(bundleId: String, to screen: NSScreen) {
        let windows = getWindows(for: bundleId)
        guard let firstWindow = windows.first else { return }
        moveWindow(firstWindow.axWindow, to: screen)
    }

    func moveAllWindows(bundleId: String, to screen: NSScreen) {
        let windows = getWindows(for: bundleId)
        for window in windows {
            moveWindow(window.axWindow, to: screen)
        }
    }

    // MARK: - Private

    private func performMove(_ axWindow: AXUIElement, to screen: NSScreen) {
        let visibleFrame = screen.visibleFrame
        let currentSize = axSizeAttribute(axWindow, kAXSizeAttribute) ?? CGSize(width: 800, height: 600)

        // Available area: visibleFrame minus our dock panel at the bottom
        let availableMinY = visibleFrame.minY + dockPanelHeight
        let availableHeight = visibleFrame.height - dockPanelHeight
        let availableWidth = visibleFrame.width

        var newSize = currentSize
        if newSize.width > availableWidth {
            newSize.width = availableWidth
        }
        if newSize.height > availableHeight {
            newSize.height = availableHeight
        }

        let newX = visibleFrame.origin.x + (availableWidth - newSize.width) / 2
        let mainScreenHeight = NSScreen.screens.first?.frame.height ?? 1080
        let newY = mainScreenHeight - (availableMinY + availableHeight) + (availableHeight - newSize.height) / 2

        var newPosition = CGPoint(x: newX, y: newY)
        let axPosition = AXValueCreate(.cgPoint, &newPosition)!
        AXUIElementSetAttributeValue(axWindow, kAXPositionAttribute as CFString, axPosition)

        if newSize != currentSize {
            let axSize = AXValueCreate(.cgSize, &newSize)!
            AXUIElementSetAttributeValue(axWindow, kAXSizeAttribute as CFString, axSize)
        }

        AXUIElementSetAttributeValue(axWindow, kAXFrontmostAttribute as CFString, true as CFTypeRef)
        AXUIElementPerformAction(axWindow, kAXRaiseAction as CFString)
    }

    // MARK: - AX Helpers

    private func axAttribute(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        return result == .success ? value : nil
    }

    private func axPointAttribute(_ element: AXUIElement, _ attribute: String) -> CGPoint? {
        guard let value = axAttribute(element, attribute) else { return nil }
        var point = CGPoint.zero
        AXValueGetValue(value as! AXValue, .cgPoint, &point)
        return point
    }

    private func axSizeAttribute(_ element: AXUIElement, _ attribute: String) -> CGSize? {
        guard let value = axAttribute(element, attribute) else { return nil }
        var size = CGSize.zero
        AXValueGetValue(value as! AXValue, .cgSize, &size)
        return size
    }

    private func screenIndex(for windowFrame: CGRect) -> Int {
        let screens = NSScreen.screens
        let mainScreenHeight = screens.first?.frame.height ?? 1080

        let nsOriginY = mainScreenHeight - windowFrame.origin.y - windowFrame.height
        let nsFrame = CGRect(x: windowFrame.origin.x, y: nsOriginY, width: windowFrame.width, height: windowFrame.height)

        var maxOverlap: CGFloat = 0
        var bestIndex = 0

        for (index, screen) in screens.enumerated() {
            let intersection = screen.frame.intersection(nsFrame)
            if !intersection.isNull {
                let overlap = intersection.width * intersection.height
                if overlap > maxOverlap {
                    maxOverlap = overlap
                    bestIndex = index
                }
            }
        }

        return bestIndex
    }
}
