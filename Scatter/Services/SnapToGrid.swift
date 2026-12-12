import Foundation
import CoreGraphics

enum SnapToGrid {
    static let origin = CGPoint(x: 24, y: 24)

    /// Settings empty-row height factor bounds (fraction of a full occupied row pitch).
    static let minEmptyRowHeightFactor: Double = 0.1
    static let maxEmptyRowHeightFactor: Double = 1.0
    static let defaultEmptyRowHeightFactor: Double = 0.5

    /// Clamp to `minEmptyRowHeightFactor...maxEmptyRowHeightFactor`, rounded to one decimal.
    static func clampedEmptyRowHeightFactor(_ value: Double) -> Double {
        let clamped = min(max(value, minEmptyRowHeightFactor), maxEmptyRowHeightFactor)
        return (clamped * 10).rounded() / 10
    }

    struct Cell: Hashable {
        var column: Int
        var row: Int
    }

    private static func cellSize(settings: AppState.Settings) -> CGSize {
        let tileW = TileMetrics.tileWidth(iconSize: settings.iconSize)
        let tileH = TileMetrics.tileHeight(iconSize: settings.iconSize, labelSize: settings.labelSize, titleLineLimit: settings.titleLineLimit)
        return CGSize(
            width: tileW + settings.gridSpacingHorizontal,
            height: tileH + settings.gridSpacingVertical
        )
    }

    private static func fullRowHeight(settings: AppState.Settings) -> CGFloat {
        cellSize(settings: settings).height
    }

    private static func emptyRowHeight(settings: AppState.Settings) -> CGFloat {
        fullRowHeight(settings: settings) * CGFloat(clampedEmptyRowHeightFactor(settings.emptyRowHeightFactor))
    }

    /// Axis-aligned union of all item tiles (top-leading canvas coords). `.null` when empty.
    static func contentBounds(items: [LauncherItem], settings: AppState.Settings) -> CGRect {
        guard let first = items.first else { return .null }
        let tileW = TileMetrics.tileWidth(iconSize: settings.iconSize)
        let tileH = TileMetrics.tileHeight(iconSize: settings.iconSize, labelSize: settings.labelSize, titleLineLimit: settings.titleLineLimit)
        var bounds = CGRect(x: first.position.x, y: first.position.y, width: tileW, height: tileH)
        for item in items.dropFirst() {
            bounds = bounds.union(
                CGRect(x: item.position.x, y: item.position.y, width: tileW, height: tileH)
            )
        }
        return bounds
    }

    // MARK: - Apply grid → absolute positions (empty rows use settings factor)

    /// Rewrite every item’s `position` from its `gridColumn`/`gridRow`.
    /// Empty indices use `emptyRowHeightFactor` pitch; consecutive empties are preserved.
    static func applyCompressedPositions(items: inout [LauncherItem], settings: AppState.Settings) {
        let occupiedRows = Set(items.map(\.gridRow))
        for i in items.indices {
            items[i].position = .init(
                positionForGrid(
                    row: items[i].gridRow,
                    column: items[i].gridColumn,
                    occupiedRows: occupiedRows,
                    settings: settings
                )
            )
        }
    }

    private static func applyAssignments(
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

    /// Whether Insert Row can open a new empty index before `row`.
    /// Consecutive (and leading) empty rows are allowed.
    static func canInsertEmptyRow(before _: Int, items: [LauncherItem]) -> Bool {
        !items.isEmpty
    }

    /// Open an empty grid row at `row` by shifting every item on/below that row down by one.
    static func insertEmptyRow(
        before row: Int,
        items: inout [LauncherItem],
        settings: AppState.Settings
    ) {
        guard canInsertEmptyRow(before: row, items: items) else { return }
        let target = max(0, row)
        for i in items.indices where items[i].gridRow >= target {
            items[i].gridRow += 1
        }
        applyCompressedPositions(items: &items, settings: settings)
    }

    /// Whether Insert Column would shift anything: at least one item on/right of `column` (any row).
    static func canInsertEmptyColumn(before column: Int, items: [LauncherItem]) -> Bool {
        let target = max(0, column)
        return items.contains { $0.gridColumn >= target }
    }

    /// Open an empty grid column at `column` by shifting every item on/right of that column right by one.
    static func insertEmptyColumn(
        before column: Int,
        items: inout [LauncherItem],
        settings: AppState.Settings
    ) {
        guard canInsertEmptyColumn(before: column, items: items) else { return }
        let target = max(0, column)
        for i in items.indices where items[i].gridColumn >= target {
            items[i].gridColumn += 1
        }
        applyCompressedPositions(items: &items, settings: settings)
    }

    /// True when no item occupies `row` and at least one item sits below it (delete would shift).
    static func canDeleteEmptyRow(_ row: Int, items: [LauncherItem]) -> Bool {
        let target = max(0, row)
        guard !items.contains(where: { $0.gridRow == target }) else { return false }
        return items.contains { $0.gridRow > target }
    }

    /// True when no item occupies `column` and at least one item sits to its right (delete would shift).
    static func canDeleteEmptyColumn(_ column: Int, items: [LauncherItem]) -> Bool {
        let target = max(0, column)
        guard !items.contains(where: { $0.gridColumn == target }) else { return false }
        return items.contains { $0.gridColumn > target }
    }

    /// Remove empty `row` by shifting every item below it up by one.
    static func deleteEmptyRow(
        _ row: Int,
        items: inout [LauncherItem],
        settings: AppState.Settings
    ) {
        guard canDeleteEmptyRow(row, items: items) else { return }
        let target = max(0, row)
        for i in items.indices where items[i].gridRow > target {
            items[i].gridRow -= 1
        }
        applyCompressedPositions(items: &items, settings: settings)
    }

    /// Remove empty `column` by shifting every item to its right left by one.
    static func deleteEmptyColumn(
        _ column: Int,
        items: inout [LauncherItem],
        settings: AppState.Settings
    ) {
        guard canDeleteEmptyColumn(column, items: items) else { return }
        let target = max(0, column)
        for i in items.indices where items[i].gridColumn > target {
            items[i].gridColumn -= 1
        }
        applyCompressedPositions(items: &items, settings: settings)
    }

    /// Map a canvas click/point to the pale cell under the pointer (Layout delete row/column).
    /// Same edges as `dragGridLines` / `cell(for:)`; `point` is the probe itself (not a tile top-left).
    static func hitTestCell(
        at point: CGPoint,
        items: [LauncherItem],
        settings: AppState.Settings,
        canvasSize: CGSize
    ) -> Cell {
        let occupiedRows = Set(items.map(\.gridRow))
        let bounds = gridBounds(canvasSize: canvasSize, settings: settings)
        let contentColumn = items.map(\.gridColumn).max() ?? 0
        let contentRow = items.map(\.gridRow).max() ?? 0
        // Span of placed items may exceed the on-canvas lattice (shift-past-edge).
        let hitBounds = Cell(
            column: max(bounds.column, contentColumn),
            row: max(bounds.row, contentRow)
        )
        let size = cellSize(settings: settings)
        guard size.width > 0 else { return Cell(column: 0, row: 0) }

        let shiftX = CGFloat(settings.gridSpacingHorizontal) / 2
        let shiftY = CGFloat(settings.gridSpacingVertical) / 2
        let column = Int(floor((point.x - (origin.x - shiftX)) / size.width))

        var bestRow = max(0, hitBounds.row)
        var y = origin.y - shiftY
        for row in 0...max(0, hitBounds.row) {
            let h = rowHeight(row: row, occupiedRows: occupiedRows, settings: settings)
            if point.y < y + h {
                bestRow = row
                break
            }
            y += h
        }
        return clamp(Cell(column: max(0, column), row: bestRow), to: hitBounds)
    }

    /// Resolve an item’s grid cell from stored coordinates.
    static func cell(of item: LauncherItem) -> Cell {
        Cell(column: item.gridColumn, row: item.gridRow)
    }

    // MARK: - Interactive layout

    /// Where `itemID` would land (drag ghost).
    /// Landing cell is whichever pale cell contains the **icon center** (half-height empty
    /// rows included). The full tile slot is centered in that cell; the dashed frame is the
    /// painted size, top-aligned in that slot, and clamped when the cell is smaller.
    /// Origin row stays occupied until drop commits.
    static func previewFrame(
        itemID: UUID,
        proposed: CGPoint,
        items: [LauncherItem],
        settings: AppState.Settings,
        canvasSize: CGSize
    ) -> CGRect {
        guard let dragging = items.first(where: { $0.id == itemID }),
              let plan = placementPlan(
                itemID: itemID,
                proposed: proposed,
                items: items,
                settings: settings,
                canvasSize: canvasSize
              )
        else { return .null }

        let top = positionForGrid(
            row: plan.landing.row,
            column: plan.landing.column,
            occupiedRows: plan.occupiedRowsForGeometry,
            settings: settings
        )
        let rowH = rowHeight(
            row: plan.landing.row,
            occupiedRows: plan.occupiedRowsForGeometry,
            settings: settings
        )
        let cellW = cellSize(settings: settings).width
        guard cellW > 0, rowH > 0 else { return .null }

        // Same shift as `dragGridLines`: tiles stay at the geometric top-left, and the
        // pale cell is drawn around them. Clip to the canvas so an overhanging rightmost
        // column’s dashed target sits in the visible strip.
        var cell = CGRect(
            x: top.x - CGFloat(settings.gridSpacingHorizontal) / 2,
            y: top.y - CGFloat(settings.gridSpacingVertical) / 2,
            width: cellW,
            height: rowH
        )
        if cell.maxX > canvasSize.width, canvasSize.width > cell.minX {
            cell.size.width = canvasSize.width - cell.minX
        }
        let iconSize = CGFloat(settings.iconSize)
        let labelSize = CGFloat(settings.labelSize)
        let maxSize = CGSize(
            width: TileMetrics.tileWidth(iconSize: settings.iconSize),
            height: TileMetrics.tileHeight(
                iconSize: settings.iconSize,
                labelSize: settings.labelSize,
                titleLineLimit: settings.titleLineLimit
            )
        )
        let painted = CGSize(
            width: maxSize.width,
            height: TileMetrics.paintedTileHeight(
                displayName: dragging.displayName,
                iconSize: iconSize,
                labelSize: labelSize,
                titleLineLimit: settings.titleLineLimit
            )
        )
        // Center the reserved slot. A short title keeps that top edge and only draws the painted height.
        let slot = CGSize(
            width: min(maxSize.width, cell.width),
            height: min(maxSize.height, cell.height)
        )
        let slotOrigin = CGPoint(
            x: cell.midX - slot.width / 2,
            y: cell.midY - slot.height / 2
        )
        let size = CGSize(
            width: min(painted.width, slot.width),
            height: min(painted.height, slot.height)
        )
        return CGRect(
            x: slotOrigin.x + (slot.width - size.width) / 2,
            y: slotOrigin.y,
            width: size.width,
            height: size.height
        )
    }

    static func placeReplacing(
        itemID: UUID,
        proposed: CGPoint,
        items: [LauncherItem],
        settings: AppState.Settings,
        canvasSize: CGSize
    ) -> [LauncherItem] {
        var result = items
        guard let plan = placementPlan(
            itemID: itemID,
            proposed: proposed,
            items: items,
            settings: settings,
            canvasSize: canvasSize
        ) else { return items }

        var assignments = plan.assignments
        assignments[itemID] = plan.landing
        applyAssignments(assignments, to: &result, settings: settings)
        return result
    }

    private struct PlacementPlan {
        var landing: Cell
        var assignments: [UUID: Cell] // others only
        var occupiedRowsForGeometry: Set<Int>
    }

    /// Shared drop-target resolution for preview + commit.
    private static func placementPlan(
        itemID: UUID,
        proposed: CGPoint,
        items: [LauncherItem],
        settings: AppState.Settings,
        canvasSize: CGSize
    ) -> PlacementPlan? {
        guard let dragging = items.first(where: { $0.id == itemID }) else { return nil }

        let bounds = gridBounds(canvasSize: canvasSize, settings: settings)
        let originCell = cell(of: dragging)

        // Geometry while dragging: origin row still occupied (matches on-screen layout).
        var occupiedRowsForGeometry = Set(items.map { cell(of: $0).row })
        occupiedRowsForGeometry.insert(originCell.row)

        let target = clamp(
            cell(
                for: proposed,
                occupiedRows: occupiedRowsForGeometry,
                settings: settings,
                bounds: bounds
            ),
            to: bounds
        )

        var assignments: [UUID: Cell] = [:]
        for item in items where item.id != itemID {
            assignments[item.id] = cell(of: item)
        }
        resolveDuplicateAssignments(bounds: bounds, assignments: &assignments)
        if assignments.values.contains(target) {
            insertOpeningOneCell(at: target, assignments: &assignments)
        }

        // Do NOT mark landing row occupied for preview geometry — an empty half-height
        // strip must stay half-height so the ghost centers in that shorter cell.
        return PlacementPlan(
            landing: target,
            assignments: assignments,
            occupiedRowsForGeometry: occupiedRowsForGeometry
        )
    }

    private static func rowHeight(row: Int, occupiedRows: Set<Int>, settings: AppState.Settings) -> CGFloat {
        occupiedRows.contains(row)
            ? fullRowHeight(settings: settings)
            : emptyRowHeight(settings: settings)
    }

    private static func resolveDuplicateAssignments(bounds: Cell, assignments: inout [UUID: Cell]) {
        // Stable order so which duplicate keeps the cell does not depend on Dictionary hash order.
        let ordered = assignments.sorted { $0.key.uuidString < $1.key.uuidString }
        var seen: [Cell: UUID] = [:]
        var duplicates: [(UUID, Cell)] = []
        for (id, cell) in ordered {
            if seen[cell] != nil {
                duplicates.append((id, cell))
            } else {
                seen[cell] = id
            }
        }
        var occupied = Set(assignments.values)
        for (id, preferred) in duplicates {
            occupied.remove(assignments[id]!)
            let free = nearestFreeCell(from: preferred, occupied: occupied, bounds: bounds)
            assignments[id] = free
            occupied.insert(free)
        }
    }

    /// Text-insert on `target.row`: shift occupants at/after `target` right to the first gap.
    /// No wrap — columns may run past the canvas (window fit expands afterward).
    private static func insertOpeningOneCell(
        at target: Cell,
        assignments: inout [UUID: Cell]
    ) {
        let occupied = Set(
            assignments.values
                .filter { $0.row == target.row }
                .map(\.column)
        )

        var gap = target.column
        while occupied.contains(gap) {
            gap += 1
        }

        let toShift = assignments
            .filter {
                $0.value.row == target.row
                    && $0.value.column >= target.column
                    && $0.value.column < gap
            }
            .sorted { $0.value.column < $1.value.column }
        for entry in toShift.reversed() {
            assignments[entry.key] = Cell(column: entry.value.column + 1, row: target.row)
        }
    }

    /// Column and row edges of the snap grid, in top-leading canvas coordinates.
    /// Row pitch matches drop preview: occupied rows stay full height (the dragged item’s
    /// origin row is still occupied until drop). Lines stop at the canvas edge.
    /// Edges are shifted by half the column and row spacing so a top-left tile reads as
    /// centered in its pale cell. Snap positions are not affected.
    struct DragGridLines {
        var columnEdges: [CGFloat]
        var rowEdges: [CGFloat]
    }

    static func dragGridLines(
        items: [LauncherItem],
        settings: AppState.Settings,
        canvasSize: CGSize
    ) -> DragGridLines {
        let size = cellSize(settings: settings)
        guard size.width > 0, canvasSize.width > 0, canvasSize.height > 0 else {
            return DragGridLines(columnEdges: [], rowEdges: [])
        }

        let bounds = gridBounds(canvasSize: canvasSize, settings: settings)
        let occupiedRows = Set(items.map(\.gridRow))

        let limitX = canvasSize.width
        var columnEdges: [CGFloat] = [origin.x]
        var x = origin.x
        var column = 0
        // Include the edge that closes the last column starting on screen, even if it falls past the canvas.
        while column <= bounds.column && x < limitX {
            x += size.width
            columnEdges.append(x)
            column += 1
        }

        let limitY = canvasSize.height
        var rowEdges: [CGFloat] = [origin.y]
        var y = origin.y
        var row = 0
        while row <= bounds.row && y < limitY {
            y += rowHeight(row: row, occupiedRows: occupiedRows, settings: settings)
            rowEdges.append(y)
            row += 1
        }

        // Tiles occupy the top-left of each cell; the gutter is the spacing to the right and below.
        // Slide the pale lattice by half that gutter. Cell sizes and item positions stay put.
        let shiftX = -CGFloat(settings.gridSpacingHorizontal) / 2
        let shiftY = -CGFloat(settings.gridSpacingVertical) / 2
        var shiftedColumns = columnEdges.map { $0 + shiftX }
        // Columns don't compress; pin the lattice’s right edge to the canvas so the
        // last pale cell’s visible strip matches the window (may overhang logically).
        if let last = shiftedColumns.last {
            if last < limitX {
                shiftedColumns.append(limitX)
            } else if last > limitX {
                shiftedColumns[shiftedColumns.count - 1] = limitX
            }
        }
        return DragGridLines(
            columnEdges: shiftedColumns,
            rowEdges: rowEdges.map { $0 + shiftY }
        )
    }

    /// Axis-aligned bounds of the pale drag lattice in canvas coordinates (same edges as `dragGridLines`).
    static func dragGridFrame(
        items: [LauncherItem],
        settings: AppState.Settings,
        canvasSize: CGSize
    ) -> CGRect {
        let lines = dragGridLines(items: items, settings: settings, canvasSize: canvasSize)
        guard let minX = lines.columnEdges.first, let maxX = lines.columnEdges.last,
              let minY = lines.rowEdges.first, let maxY = lines.rowEdges.last,
              maxX > minX, maxY > minY
        else { return .null }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    static func gridBounds(canvasSize: CGSize?, settings: AppState.Settings) -> Cell {
        let size = cellSize(settings: settings)
        // Bound drop rows using empty-row pitch so half-height strips remain addressable.
        let emptyH = emptyRowHeight(settings: settings)
        guard let canvasSize, size.width > 0, emptyH > 0 else {
            return Cell(column: 5, row: 8)
        }
        let usableWidth = max(size.width, canvasSize.width - origin.x)
        let usableHeight = max(emptyH, canvasSize.height - origin.y)
        let tileH = TileMetrics.tileHeight(iconSize: settings.iconSize, labelSize: settings.labelSize, titleLineLimit: settings.titleLineLimit)
        // Any column whose left edge is still left of the canvas right — the tile may
        // overhang (overflow chevron / fit). Keeps the rightmost pale strip droppable.
        let maxColumn = max(0, Int(floor((usableWidth - 1) / size.width)))
        let maxRow = max(0, Int(floor((usableHeight - tileH) / emptyH)))
        return Cell(column: maxColumn, row: maxRow)
    }

    private static func clamp(_ cell: Cell, to bounds: Cell) -> Cell {
        Cell(
            column: min(max(0, cell.column), bounds.column),
            row: min(max(0, cell.row), bounds.row)
        )
    }

    /// Sparse-row layout: empty row indices use half pitch.
    static func positionForGrid(
        row: Int,
        column: Int,
        occupiedRows: Set<Int>,
        settings: AppState.Settings
    ) -> CGPoint {
        let size = cellSize(settings: settings)
        var y = origin.y
        if row > 0 {
            for r in 0..<row {
                y += occupiedRows.contains(r)
                    ? fullRowHeight(settings: settings)
                    : emptyRowHeight(settings: settings)
            }
        }
        return CGPoint(
            x: origin.x + Double(max(0, column)) * size.width,
            y: y
        )
    }

    /// Icon center in canvas coords for a tile whose top-left is `point`
    /// (matches `LauncherItemView`: horizontally centered icon under `verticalPadding`).
    static func iconCenter(forTileOrigin point: CGPoint, settings: AppState.Settings) -> CGPoint {
        let tileW = TileMetrics.tileWidth(iconSize: settings.iconSize)
        let icon = CGFloat(settings.iconSize)
        return CGPoint(
            x: point.x + tileW / 2,
            y: point.y + TileMetrics.verticalPadding + icon / 2
        )
    }

    /// Drop targeting: pale cell (same edges as `dragGridLines`) that contains the icon center.
    /// `point` is the item tile’s top-left. Outside the lattice clamps to `bounds`.
    static func cell(
        for point: CGPoint,
        occupiedRows: Set<Int>,
        settings: AppState.Settings,
        bounds: Cell
    ) -> Cell {
        let size = cellSize(settings: settings)
        guard size.width > 0 else { return Cell(column: 0, row: 0) }

        let probe = iconCenter(forTileOrigin: point, settings: settings)
        let shiftX = CGFloat(settings.gridSpacingHorizontal) / 2
        let shiftY = CGFloat(settings.gridSpacingVertical) / 2
        let column = Int(floor((probe.x - (origin.x - shiftX)) / size.width))

        // Half-open strips `[edge, edge + height)`; above the first strip → row 0, below the last → bounds.row.
        var bestRow = max(0, bounds.row)
        var y = origin.y - shiftY
        for row in 0...max(0, bounds.row) {
            let h = rowHeight(row: row, occupiedRows: occupiedRows, settings: settings)
            if probe.y < y + h {
                bestRow = row
                break
            }
            y += h
        }
        return clamp(Cell(column: column, row: bestRow), to: bounds)
    }

    /// First free cell + top-left point in row-major order (for ⌘V / auto-place).
    static func nextFreePlacement(
        items: [LauncherItem],
        settings: AppState.Settings,
        canvasSize: CGSize
    ) -> (point: CGPoint, cell: Cell) {
        let bounds = gridBounds(canvasSize: canvasSize, settings: settings)
        let occupied = Set(items.map { cell(of: $0) })
        let free = nearestFreeCell(from: Cell(column: 0, row: 0), occupied: occupied, bounds: bounds)
        let occupiedRows = Set(items.map(\.gridRow)).union([free.row])
        let point = positionForGrid(
            row: free.row,
            column: free.column,
            occupiedRows: occupiedRows,
            settings: settings
        )
        return (point, free)
    }

    static func nearestFreeCell(from preferred: Cell, occupied: Set<Cell>, bounds: Cell? = nil) -> Cell {
        let start = Cell(column: max(0, preferred.column), row: max(0, preferred.row))
        if !occupied.contains(start) { return start }

        let limit = bounds ?? Cell(column: 64, row: 64)
        if let free = firstFreeCell(preferringAfter: start, occupied: occupied, bounds: limit) {
            return free
        }

        for radius in 1...64 {
            for row in (start.row - radius)...(start.row + radius) {
                for column in (start.column - radius)...(start.column + radius) {
                    if abs(row - start.row) != radius && abs(column - start.column) != radius {
                        continue
                    }
                    if row < 0 || column < 0 { continue }
                    if column > limit.column || row > limit.row { continue }
                    let candidate = Cell(column: column, row: row)
                    if !occupied.contains(candidate) {
                        return candidate
                    }
                }
            }
        }

        // Packed within limit: walk row-major with column clamp, allowing rows past `limit.row`.
        var row = 0
        while row < limit.row + occupied.count + 2 {
            for column in 0...limit.column {
                let candidate = Cell(column: column, row: row)
                if !occupied.contains(candidate) {
                    return candidate
                }
            }
            row += 1
        }
        return Cell(column: min(start.column, limit.column), row: limit.row)
    }

    private static func firstFreeCell(
        preferringAfter from: Cell,
        occupied: Set<Cell>,
        bounds: Cell
    ) -> Cell? {
        if from.column + 1 <= bounds.column {
            for column in (from.column + 1)...bounds.column {
                let candidate = Cell(column: column, row: from.row)
                if !occupied.contains(candidate) { return candidate }
            }
        }
        if from.row + 1 <= bounds.row {
            for row in (from.row + 1)...bounds.row {
                for column in 0...bounds.column {
                    let candidate = Cell(column: column, row: row)
                    if !occupied.contains(candidate) { return candidate }
                }
            }
        }
        return nil
    }
}
