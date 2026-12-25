import Foundation
import CoreGraphics

enum SnapToGrid {
    static let origin = CGPoint(x: 24, y: 24)

    /// Settings empty-row height factor bounds (fraction of a max-reserved occupied row pitch).
    static let minEmptyRowHeightFactor: Double = 0.1
    static let maxEmptyRowHeightFactor: Double = 1.0

    /// Settings grid-spacing slider bounds (points).
    static let minGridSpacing: Double = 0
    static let maxGridSpacing: Double = 48

    /// Clamp to `minGridSpacing...maxGridSpacing`, then round to a whole point.
    static func clampedGridSpacing(_ value: Double) -> Double {
        min(max(value, minGridSpacing), maxGridSpacing).rounded()
    }

    /// Clamp to `minEmptyRowHeightFactor...maxEmptyRowHeightFactor`, rounded to one decimal.
    static func clampedEmptyRowHeightFactor(_ value: Double) -> Double {
        let clamped = min(max(value, minEmptyRowHeightFactor), maxEmptyRowHeightFactor)
        return (clamped * 10).rounded() / 10
    }

    struct Cell: Hashable {
        var column: Int
        var row: Int
    }

    /// Ephemeral row pitches for one SnapToGrid operation (not AppStore state).
    /// Occupied rows use max painted tile height in that row; empty rows use
    /// `emptyRowHeightFactor ×` max-reserved full pitch.
    struct RowPitches {
        private let emptyPitch: CGFloat
        let columnWidth: CGFloat
        /// Row index → pitch (tile + vertical spacing). Missing → `emptyPitch`.
        private let occupied: [Int: CGFloat]

        func height(row: Int) -> CGFloat {
            occupied[row] ?? emptyPitch
        }

        private func yOrigin(row: Int) -> CGFloat {
            var y = SnapToGrid.origin.y
            if row > 0 {
                for r in 0..<row {
                    y += height(row: r)
                }
            }
            return y
        }

        func position(row: Int, column: Int) -> CGPoint {
            CGPoint(
                x: SnapToGrid.origin.x + Double(max(0, column)) * columnWidth,
                y: yOrigin(row: row)
            )
        }

        /// Uses each item’s stored `paintedHeight` (refreshed by `applyCompressedPositions`).
        static func make(
            items: [LauncherItem],
            settings: AppState.Settings
        ) -> RowPitches {
            let spacing = CGFloat(settings.gridSpacingVertical)
            let reservedPitch = reservedFullPitch(settings: settings)
            let emptyPitch = reservedPitch * CGFloat(clampedEmptyRowHeightFactor(settings.emptyRowHeightFactor))
            let columnWidth = cellWidth(settings: settings)

            var maxPainted: [Int: CGFloat] = [:]
            for item in items {
                let h = item.paintedHeight > 0
                    ? item.paintedHeight
                    : paintedTileHeight(for: item, settings: settings)
                maxPainted[item.gridRow, default: 0] = max(maxPainted[item.gridRow] ?? 0, h)
            }

            var occupied: [Int: CGFloat] = [:]
            for (row, painted) in maxPainted {
                occupied[row] = painted + spacing
            }
            return RowPitches(emptyPitch: emptyPitch, columnWidth: columnWidth, occupied: occupied)
        }
    }

    static func cellWidth(settings: AppState.Settings) -> CGFloat {
        TileMetrics.tileWidth(iconSize: settings.iconSize) + settings.gridSpacingHorizontal
    }

    /// Max-reserved occupied pitch (all title lines) + vertical spacing — baseline for empty-row factor.
    private static func reservedFullPitch(settings: AppState.Settings) -> CGFloat {
        TileMetrics.tileHeight(
            iconSize: settings.iconSize,
            labelSize: settings.labelSize,
            titleLineLimit: settings.titleLineLimit
        ) + settings.gridSpacingVertical
    }

    static func emptyRowHeight(settings: AppState.Settings) -> CGFloat {
        reservedFullPitch(settings: settings)
            * CGFloat(clampedEmptyRowHeightFactor(settings.emptyRowHeightFactor))
    }

    static func paintedTileHeight(for item: LauncherItem, settings: AppState.Settings) -> CGFloat {
        TileMetrics.paintedTileHeight(
            displayName: item.displayName,
            iconSize: CGFloat(settings.iconSize),
            labelSize: CGFloat(settings.labelSize),
            titleLineLimit: settings.titleLineLimit
        )
    }

    /// Axis-aligned union of all item tiles (top-leading canvas coords). `.null` when empty.
    /// Uses each item’s stored `paintedHeight` (not the max title-line reservation).
    static func contentBounds(items: [LauncherItem], settings: AppState.Settings) -> CGRect {
        guard let first = items.first else { return .null }
        let tileW = TileMetrics.tileWidth(iconSize: settings.iconSize)
        let firstH = first.paintedHeight > 0
            ? first.paintedHeight
            : paintedTileHeight(for: first, settings: settings)
        var bounds = CGRect(x: first.position.x, y: first.position.y, width: tileW, height: firstH)
        for item in items.dropFirst() {
            let h = item.paintedHeight > 0
                ? item.paintedHeight
                : paintedTileHeight(for: item, settings: settings)
            bounds = bounds.union(
                CGRect(x: item.position.x, y: item.position.y, width: tileW, height: h)
            )
        }
        return bounds
    }

    // MARK: - Apply grid → absolute positions (empty rows use settings factor)

    /// Refresh each item’s memory-only `paintedHeight`, then rewrite `position` from grid.
    /// Occupied rows use max painted height in the row; empty indices use `emptyRowHeightFactor`.
    static func applyCompressedPositions(items: inout [LauncherItem], settings: AppState.Settings) {
        for i in items.indices {
            items[i].paintedHeight = paintedTileHeight(for: items[i], settings: settings)
        }
        let pitches = RowPitches.make(items: items, settings: settings)
        for i in items.indices {
            items[i].position = pitches.position(row: items[i].gridRow, column: items[i].gridColumn)
        }
    }

    static func applyAssignments(
        _ assignments: [UUID: Cell],
        to items: inout [LauncherItem],
        settings: AppState.Settings
    ) {
        for i in items.indices {
            guard let cell = assignments[items[i].id] else { continue }
            items[i].gridColumn = cell.column
            items[i].gridRow = cell.row
        }
        applyCompressedPositions(items: &items, settings: settings)
    }

    /// Resolve an item’s grid cell from stored coordinates.
    static func cell(of item: LauncherItem) -> Cell {
        Cell(column: item.gridColumn, row: item.gridRow)
    }

    static func clamp(_ cell: Cell, to bounds: Cell) -> Cell {
        Cell(
            column: min(max(0, cell.column), bounds.column),
            row: min(max(0, cell.row), bounds.row)
        )
    }
}
