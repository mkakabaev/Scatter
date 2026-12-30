import Foundation

/// Sizes of the sidebar Recent list, and how many rows fit under the collections.
/// Row height and spacing are shared with the collections: `SidebarRowMetrics`.
enum RecentListMetrics {
    private static let maxRows = 5
    /// Kept even when the collections alone fill the sidebar (their list scrolls).
    private static let minRows = 2

    static let headerHeight: Double = 26
    static let iconSize: Double = 24
    /// How far the item swatch reaches past the icon. Drawn outside the layout, so titles stay aligned.
    static let iconPlateOutset: Double = 4
    static let iconPlateCornerRadius: Double = 6

    /// Traffic-light strip, bottom strip, and padding under the collections.
    private static let sidebarChromeHeight: Double = 40

    /// Collections get their full height first; Recent takes what is left, within `minRows...maxRows`.
    static func rowLimit(sidebarHeight: Double, collectionCount: Int) -> Int {
        let room = sidebarHeight - sidebarChromeHeight - headerHeight
            - Double(collectionCount) * SidebarRowMetrics.pitch
        return min(maxRows, max(minRows, Int((room / SidebarRowMetrics.pitch).rounded(.down))))
    }
}
