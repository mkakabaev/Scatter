import Foundation

/// Canvas arrow neighbor. Grid cells are the source of truth.
/// Vertical: next occupied cell in the same column. Horizontal: next occupied cell
/// on the same row, else caret wrap (← last tile on earlier rows, → first tile on later rows).
enum CanvasArrowNavigation {
    enum Direction {
        case left, right, up, down
    }

    /// Lowest `gridRow`, then lowest `gridColumn`.
    static func topLeftItem(in items: [LauncherItem]) -> LauncherItem? {
        items.min(by: readingOrder)
    }

    /// Occupied cells in reading order: `gridRow`, then `gridColumn`.
    static func readingOrderItems(_ items: [LauncherItem]) -> [LauncherItem] {
        items.sorted(by: readingOrder)
    }

    static func neighbor(
        from current: LauncherItem,
        in items: [LauncherItem],
        direction: Direction
    ) -> LauncherItem? {
        switch direction {
        case .left:
            return sameRowNeighbor(from: current, in: items, forward: false)
                ?? lastItem(in: items.filter { $0.gridRow < current.gridRow })
        case .right:
            return sameRowNeighbor(from: current, in: items, forward: true)
                ?? firstItem(in: items.filter { $0.gridRow > current.gridRow })
        case .up:
            return sameColumnNeighbor(from: current, in: items, forward: false)
        case .down:
            return sameColumnNeighbor(from: current, in: items, forward: true)
        }
    }

    /// Next occupied cell on this row (`forward` = higher column).
    private static func sameRowNeighbor(
        from current: LauncherItem,
        in items: [LauncherItem],
        forward: Bool
    ) -> LauncherItem? {
        items
            .filter { item in
                item.id != current.id
                    && item.gridRow == current.gridRow
                    && (forward ? item.gridColumn > current.gridColumn : item.gridColumn < current.gridColumn)
            }
            .min { a, b in
                forward ? a.gridColumn < b.gridColumn : a.gridColumn > b.gridColumn
            }
    }

    /// Next occupied cell in this column (`forward` = higher row).
    private static func sameColumnNeighbor(
        from current: LauncherItem,
        in items: [LauncherItem],
        forward: Bool
    ) -> LauncherItem? {
        items
            .filter { item in
                item.id != current.id
                    && item.gridColumn == current.gridColumn
                    && (forward ? item.gridRow > current.gridRow : item.gridRow < current.gridRow)
            }
            .min { a, b in
                forward ? a.gridRow < b.gridRow : a.gridRow > b.gridRow
            }
    }

    private static func firstItem(in items: [LauncherItem]) -> LauncherItem? {
        items.min(by: readingOrder)
    }

    private static func lastItem(in items: [LauncherItem]) -> LauncherItem? {
        items.max(by: readingOrder)
    }

    static func readingOrder(_ a: LauncherItem, _ b: LauncherItem) -> Bool {
        if a.gridRow != b.gridRow { return a.gridRow < b.gridRow }
        if a.gridColumn != b.gridColumn { return a.gridColumn < b.gridColumn }
        return a.id.uuidString < b.id.uuidString
    }
}
