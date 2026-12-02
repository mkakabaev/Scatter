import AppKit

enum TileMetrics {
    /// Settings icon-size slider bounds (points). Favicon storage uses at least `max(maxIconSize×2, 512)` (see `WebFavicon`).
    static let minIconSize: Double = 36
    static let maxIconSize: Double = 128

    /// Settings title-line slider bounds. Truncation and `titleHeight` both follow the chosen limit.
    static let minTitleLineLimit = 1
    static let maxTitleLineLimit = 4

    /// One line of the system label font: `ceil(ascender − descender + leading)`.
    static func titleLineHeight(labelSize: Double) -> CGFloat {
        let font = NSFont.systemFont(ofSize: CGFloat(labelSize))
        return max(CGFloat(1), ceil(font.ascender - font.descender + font.leading))
    }

    /// Vertical space reserved for `titleLineLimit` lines of the system label font.
    static func titleHeight(labelSize: Double, titleLineLimit: Int) -> CGFloat {
        titleLineHeight(labelSize: labelSize) * CGFloat(titleLineLimit)
    }

    /// Clamp to `minTitleLineLimit...maxTitleLineLimit`.
    static func clampedTitleLineLimit(_ value: Int) -> Int {
        min(max(value, minTitleLineLimit), maxTitleLineLimit)
    }

    /// Title column is this much wider than the icon (8pt each side).
    static let titleSideInset: CGFloat = 8
    /// Gap between the title column and the tile edge. Included in `tileWidth`, so the painted background matches the grid cell.
    static let horizontalPadding: CGFloat = 6

    /// Icon + title side room + horizontal padding. This is the painted tile width.
    static func tileWidth(iconSize: Double) -> CGFloat {
        CGFloat(iconSize) + titleSideInset * 2 + horizontalPadding * 2
    }

    /// Vertical padding above the icon and below the title frame.
    static let verticalPadding: CGFloat = 4
    /// Gap between the icon and the title.
    static let iconTitleSpacing: CGFloat = 4
    /// Slack under the title frame inside the tile (outside the text’s measured height).
    private static let titleBottomSlack: CGFloat = 6

    /// `verticalPadding`×2 + `iconTitleSpacing` + `titleBottomSlack`.
    static var verticalChrome: CGFloat {
        verticalPadding * 2 + iconTitleSpacing + titleBottomSlack
    }

    /// Icon + title slot + `verticalChrome`.
    static func tileHeight(iconSize: Double, labelSize: Double, titleLineLimit: Int) -> CGFloat {
        CGFloat(iconSize) + titleHeight(labelSize: labelSize, titleLineLimit: titleLineLimit) + verticalChrome
    }
}
