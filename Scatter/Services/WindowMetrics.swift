import Foundation

/// Main launcher window content-size limits (matches SwiftUI `.frame(minWidth:minHeight:)`).
enum WindowMetrics {
    static let minWidth: Double = 640
    static let minHeight: Double = 400

    static func clampedWidth(_ width: Double) -> Double {
        max(minWidth, width.rounded())
    }

    static func clampedHeight(_ height: Double) -> Double {
        max(minHeight, height.rounded())
    }
}
