import Foundation

/// Canvas arrow neighbor. Grid cells are the source of truth.
/// Vertical: nearest occupied row in that direction (empty rows skipped), then the
/// nearest column on that row. Equal column distance: ↑ prefers left, ↓ prefers right.
/// Horizontal: next occupied cell on the same row, else caret wrap (← last tile on
/// earlier rows, → first tile on later rows).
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
            return verticalNeighbor(from: current, in: items, forward: false)
        case .down:
            return verticalNeighbor(from: current, in: items, forward: true)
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

    /// Nearest occupied row in this direction (`forward` = down), then nearest column
    /// on that row. Equal column distance: up prefers the left tile, down prefers the right.
    private static func verticalNeighbor(
        from current: LauncherItem,
        in items: [LauncherItem],
        forward: Bool
    ) -> LauncherItem? {
        let candidates = items.filter { item in
            item.id != current.id
                && (forward ? item.gridRow > current.gridRow : item.gridRow < current.gridRow)
        }
        let rows = candidates.map(\.gridRow)
        guard let nearestRow = forward ? rows.min() : rows.max() else { return nil }
        return candidates
            .filter { $0.gridRow == nearestRow }
            .min { a, b in
                let da = abs(a.gridColumn - current.gridColumn)
                let db = abs(b.gridColumn - current.gridColumn)
                if da != db { return da < db }
                return forward ? a.gridColumn > b.gridColumn : a.gridColumn < b.gridColumn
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
