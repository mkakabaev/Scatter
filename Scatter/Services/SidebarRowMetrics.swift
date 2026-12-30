import Foundation

/// Row geometry shared by the sidebar collections and the Recent list, so they read as one sidebar.
/// Applied by `sidebarRowLayout()`.
enum SidebarRowMetrics {
    /// The only place row height is set. Content is centered in it and never changes it.
    static let height: Double = 32
    static let spacing: Double = 2
    static let horizontalPadding: Double = 12

    /// Top of one row to the top of the next.
    static let pitch: Double = height + spacing
}
