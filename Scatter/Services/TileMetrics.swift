import AppKit

enum TileMetrics {
    /// Settings icon-size slider bounds (points). Favicon storage uses at least `max(maxIconSize×2, 512)` (see `WebFavicon`).
    static let minIconSize: Double = 36
    static let maxIconSize: Double = 128

    /// Clamp to `minIconSize...maxIconSize`, then round to a whole point.
    static func clampedIconSize(_ value: Double) -> Double {
        min(max(value, minIconSize), maxIconSize).rounded()
    }

    /// Settings label-size slider bounds (points).
    static let minLabelSize: Double = 10
    static let maxLabelSize: Double = 18

    /// Clamp to `minLabelSize...maxLabelSize`, then round to a whole point.
    static func clampedLabelSize(_ value: Double) -> Double {
        min(max(value, minLabelSize), maxLabelSize).rounded()
    }

    /// Settings title-line slider bounds. Truncation and `titleHeight` both follow the chosen limit.
    static let minTitleLineLimit = 1
    static let maxTitleLineLimit = 4

    /// Clamp to `minTitleLineLimit...maxTitleLineLimit`.
    static func clampedTitleLineLimit(_ value: Int) -> Int {
        min(max(value, minTitleLineLimit), maxTitleLineLimit)
    }

    /// One line of the system label font: `ceil(ascender − descender + leading)`.
    private static func titleLineHeight(labelSize: Double) -> CGFloat {
        let font = NSFont.systemFont(ofSize: CGFloat(labelSize))
        return max(CGFloat(1), ceil(font.ascender - font.descender + font.leading))
    }

    /// Title column is this much wider than the icon (8pt each side).
    static let titleSideInset: CGFloat = 8
    /// Gap between the title column and the tile edge. Included in `tileWidth`, so the painted background matches the grid cell.
    static let horizontalPadding: CGFloat = 6
    /// Tile swatch / selection chrome corner radius.
    static let tileCornerRadius: CGFloat = 10
    /// Selected tiles with a background swatch inset the selection fill so the swatch reads as a ring.
    static let selectionSwatchInset: CGFloat = 4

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
    
    /// Vertical space reserved for `titleLineLimit` lines of the system label font.
    static func titleHeight(labelSize: Double, titleLineLimit: Int) -> CGFloat {
        titleLineHeight(labelSize: labelSize) * CGFloat(titleLineLimit)
    }

    /// Icon + title slot + `verticalChrome`.
    static func tileHeight(iconSize: Double, labelSize: Double, titleLineLimit: Int) -> CGFloat {
        CGFloat(iconSize) + titleHeight(labelSize: labelSize, titleLineLimit: titleLineLimit) + verticalChrome
    }

    /// Laid-out height of `text` in the title column, capped at `titleLineLimit` lines.
    static func measuredTitleBlockHeight(
        text: String,
        labelSize: CGFloat,
        titleLineLimit: Int,
        width: CGFloat
    ) -> CGFloat {
        let font = NSFont.systemFont(ofSize: labelSize)
        let sample = text.isEmpty ? " " : text
        let storage = NSTextStorage(string: sample, attributes: [.font: font])
        let manager = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: max(1, width), height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.maximumNumberOfLines = titleLineLimit
        container.lineBreakMode = .byTruncatingTail
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        manager.ensureLayout(for: container)
        return ceil(manager.usedRect(for: container).height)
    }

    /// Painted tile height: icon + the title’s used lines (not unused reserved lines) + chrome.
    static func paintedTileHeight(
        displayName: String,
        iconSize: CGFloat,
        labelSize: CGFloat,
        titleLineLimit: Int
    ) -> CGFloat {
        let reserved = titleHeight(labelSize: Double(labelSize), titleLineLimit: titleLineLimit)
        let measured = measuredTitleBlockHeight(
            text: displayName,
            labelSize: labelSize,
            titleLineLimit: titleLineLimit,
            width: iconSize + titleSideInset * 2
        )
        guard measured > 0 else {
            return tileHeight(iconSize: Double(iconSize), labelSize: Double(labelSize), titleLineLimit: titleLineLimit)
        }
        return iconSize + min(measured, reserved) + verticalChrome
    }
}
