import CoreGraphics

enum NameListMetrics {
    static let minIconSize: CGFloat = 32
    static let horizontalPadding: CGFloat = 8
    static let verticalPadding: CGFloat = 2
    static let iconTitleSpacing: CGFloat = 8
    static let rowCornerRadius: CGFloat = 6
    /// How far the item swatch reaches past the icon. Drawn outside the layout; at most `verticalPadding`.
    static let iconPlateOutset: CGFloat = 2
    static let iconPlateCornerRadius: CGFloat = 6
    static let listHorizontalInset: CGFloat = 8
    static let rowSpacing: CGFloat = 1
    /// Below the mode / Settings chrome so the overlay scrollbar does not cover those buttons.
    static let listTopInset: CGFloat = 32

    /// About two title lines, never smaller than `minIconSize`.
    static func iconSize(labelSize: CGFloat) -> CGFloat {
        max(minIconSize, TileMetrics.titleHeight(labelSize: Double(labelSize), titleLineLimit: 2))
    }

    static func iconCenter(forRowOrigin origin: CGPoint, rowHeight: CGFloat, labelSize: CGFloat) -> CGPoint {
        let size = iconSize(labelSize: labelSize)
        let y = rowHeight > 0
            ? origin.y + rowHeight / 2
            : origin.y + verticalPadding + size / 2
        return CGPoint(
            x: origin.x + horizontalPadding + size / 2,
            y: y
        )
    }
}
