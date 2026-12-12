import Foundation

/// Launcher window shell: content-size mins and sidebar | splitter | canvas partition.
enum WindowMetrics {
    // MARK: Content size

    /// Matches SwiftUI `.frame(minWidth:minHeight:)` on the main window.
    static let minWidth: Double = 640
    static let minHeight: Double = 400

    static func clampedWidth(_ width: Double) -> Double {
        max(minWidth, width.rounded())
    }

    static func clampedHeight(_ height: Double) -> Double {
        max(minHeight, height.rounded())
    }

    // MARK: Sidebar | splitter | canvas

    private static let minSidebarWidth: Double = 140
    private static let maxSidebarWidth: Double = 420
    static let defaultSidebarWidth: Double = 206

    /// Floor for the icon canvas when the window is narrow (sidebar clamp leaves this much).
    static let minCanvasWidth: Double = 280
    static let splitterThickness: Double = 8

    /// Stored sidebar width is the user's choice; layout clamps it so the canvas stays usable.
    static func clampedSidebarWidth(_ width: Double, containerWidth: Double) -> Double {
        let room = containerWidth - minCanvasWidth - splitterThickness
        let upper = min(maxSidebarWidth, max(minSidebarWidth, room))
        return min(max(width, minSidebarWidth), upper)
    }
}
