import Foundation

/// Launcher window shell: content-size mins and sidebar | splitter | canvas partition.
enum WindowMetrics {
    /// Rounded corners of the titled launcher window.
    static var cornerRadius: Double {
        if #available(macOS 26.0, *) {
            return 16
        }
        return 10
    }


    /// Matches SwiftUI `.frame(minWidth:minHeight:)` on the main window.
    static let minWidth: Double = 640
    static let minHeight: Double = 350

    static func clampedWidth(_ width: Double) -> Double {
        max(minWidth, width.rounded())
    }

    static func clampedHeight(_ height: Double) -> Double {
        max(minHeight, height.rounded())
    }

    // MARK: Sidebar | splitter | canvas

    private static let minSidebarWidth: Double = 140
    private static let maxSidebarWidth: Double = 420

    static let minCanvasWidth: Double = 280
    static let splitterThickness: Double = 8

    /// Canvas top padding (traffic-light clearance). The canvas coordinate space starts below it,
    /// so its height is the canvas column height minus this.
    static let canvasTopInset: Double = 12

    /// Stored sidebar width is the user's choice; layout clamps it so the canvas stays usable.
    static func clampedSidebarWidth(_ width: Double, containerWidth: Double) -> Double {
        let room = containerWidth - minCanvasWidth - splitterThickness
        let upper = min(maxSidebarWidth, max(minSidebarWidth, room))
        return min(max(width, minSidebarWidth), upper)
    }
}
