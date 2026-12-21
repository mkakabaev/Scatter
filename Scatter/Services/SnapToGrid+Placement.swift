import Foundation
import CoreGraphics

extension SnapToGrid {
    // MARK: - Interactive layout

    /// Drag-move geometry for one items / settings / canvas size (origin row still occupied).
    /// Build once per drag and reuse across pointer moves.
    struct DragGeometry {
        let pitches: RowPitches
        let bounds: Cell
        /// Pale lattice bounds (`dragGridFrame`); `.null` when there is no lattice.
        let gridFrame: CGRect

        init(items: [LauncherItem], settings: AppState.Settings, canvasSize: CGSize) {
            pitches = RowPitches.make(items: items, settings: settings)
            bounds = gridBounds(canvasSize: canvasSize, settings: settings, pitches: pitches)
            gridFrame = SnapToGrid.dragGridFrame(
                lines: dragGridLines(pitches: pitches, bounds: bounds, settings: settings, canvasSize: canvasSize)
            )
        }
    }

    /// Dashed drop-target frame for `itemID` (full pale cell bounds).
    /// Landing cell is whichever pale cell contains the **icon center**.
    /// Returns `.null` when the landing is the item’s current cell (no-op drop).
    /// Origin row stays occupied until drop commits. Pass `geometry` built from the same inputs to skip rebuilding it.
    static func previewFrame(
        itemID: UUID,
        proposed: CGPoint,
        items: [LauncherItem],
        settings: AppState.Settings,
        canvasSize: CGSize,
        geometry: DragGeometry? = nil
    ) -> CGRect {
        guard let resolved = resolveLanding(
            itemID: itemID,
            proposed: proposed,
            items: items,
            settings: settings,
            canvasSize: canvasSize,
            geometry: geometry
        ) else { return .null }

        let geometry = resolved.pitches
        let top = geometry.position(row: resolved.landing.row, column: resolved.landing.column)
        // Pale cell height from current lattice (empty strips stay empty-height).
        let rowH = geometry.height(row: resolved.landing.row)
        let cellW = geometry.columnWidth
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
        return cell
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
        ) else {
            // Own-cell / unknown id: preview and move-commit treat this as a no-op.
            // Finder ingest still needs a snap — it sets a provisional grid matching an
            // empty landing (so empty-row pitch is right) while `position` is still the
            // free-form drop point. Without a refresh, the tile sticks between cells.
            guard items.contains(where: { $0.id == itemID }) else { return items }
            applyCompressedPositions(items: &result, settings: settings)
            return result
        }

        var assignments = plan.assignments
        assignments[itemID] = plan.landing
        applyAssignments(assignments, to: &result, settings: settings)
        return result
    }

    private struct LandingResolution {
        var landing: Cell
        var bounds: Cell
        /// On-screen geometry while dragging (origin row still occupied).
        var pitches: RowPitches
    }

    private struct PlacementPlan {
        var landing: Cell
        var assignments: [UUID: Cell] // others only
    }

    /// Lightweight landing cell resolution shared by `previewFrame` (every drag-move) and
    /// `placementPlan` (drop commit). Returns `nil` when `itemID` is unknown, or the landing
    /// is the item’s current cell and no other tile claims that cell (true move no-op).
    private static func resolveLanding(
        itemID: UUID,
        proposed: CGPoint,
        items: [LauncherItem],
        settings: AppState.Settings,
        canvasSize: CGSize,
        geometry: DragGeometry? = nil
    ) -> LandingResolution? {
        guard let dragging = items.first(where: { $0.id == itemID }) else { return nil }

        // Geometry while dragging: items as laid out (origin row still occupied).
        // Uses stored `paintedHeight` — no title remeasure.
        let pitches = geometry?.pitches ?? RowPitches.make(items: items, settings: settings)
        let bounds = geometry?.bounds ?? gridBounds(canvasSize: canvasSize, settings: settings, pitches: pitches)

        let target = clamp(
            cell(for: proposed, pitches: pitches, settings: settings, bounds: bounds),
            to: bounds
        )
        let source = cell(of: dragging)
        // Same column/row as the source — leave in place (no dashed target / no commit),
        // unless another item already occupies that cell (Finder ingest provisional grid
        // on an occupied landing — still need text-insert).
        if target == source {
            let occupiedByOther = items.contains { $0.id != itemID && cell(of: $0) == target }
            if !occupiedByOther { return nil }
        }

        return LandingResolution(landing: target, bounds: bounds, pitches: pitches)
    }

    /// Full drop-commit plan (including text-insert shifts for other tiles).
    private static func placementPlan(
        itemID: UUID,
        proposed: CGPoint,
        items: [LauncherItem],
        settings: AppState.Settings,
        canvasSize: CGSize
    ) -> PlacementPlan? {
        guard let resolved = resolveLanding(
            itemID: itemID,
            proposed: proposed,
            items: items,
            settings: settings,
            canvasSize: canvasSize
        ) else { return nil }

        var assignments: [UUID: Cell] = [:]
        for item in items where item.id != itemID {
            assignments[item.id] = cell(of: item)
        }
        resolveDuplicateAssignments(bounds: resolved.bounds, assignments: &assignments)
        if assignments.values.contains(resolved.landing) {
            insertOpeningOneCell(at: resolved.landing, assignments: &assignments)
        }

        return PlacementPlan(
            landing: resolved.landing,
            assignments: assignments
        )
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
    /// Row pitch matches drop preview: occupied rows use max painted height (the dragged
    /// item’s origin row is still occupied until drop). Lines stop at the canvas edge.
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
        let pitches = RowPitches.make(items: items, settings: settings)
        return dragGridLines(
            pitches: pitches,
            bounds: gridBounds(canvasSize: canvasSize, settings: settings, pitches: pitches),
            settings: settings,
            canvasSize: canvasSize
        )
    }

    private static func dragGridLines(
        pitches: RowPitches,
        bounds: Cell,
        settings: AppState.Settings,
        canvasSize: CGSize
    ) -> DragGridLines {
        guard pitches.columnWidth > 0, canvasSize.width > 0, canvasSize.height > 0 else {
            return DragGridLines(columnEdges: [], rowEdges: [])
        }

        let limitX = canvasSize.width
        var columnEdges: [CGFloat] = [origin.x]
        var x = origin.x
        var column = 0
        // Include the edge that closes the last column starting on screen, even if it falls past the canvas.
        while column <= bounds.column && x < limitX {
            x += pitches.columnWidth
            columnEdges.append(x)
            column += 1
        }

        let limitY = canvasSize.height
        var rowEdges: [CGFloat] = [origin.y]
        var y = origin.y
        var row = 0
        while row <= bounds.row && y < limitY {
            y += pitches.height(row: row)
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
        dragGridFrame(lines: dragGridLines(items: items, settings: settings, canvasSize: canvasSize))
    }

    private static func dragGridFrame(lines: DragGridLines) -> CGRect {
        guard let minX = lines.columnEdges.first, let maxX = lines.columnEdges.last,
              let minY = lines.rowEdges.first, let maxY = lines.rowEdges.last,
              maxX > minX, maxY > minY
        else { return .null }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// Pass `pitches` for the collection being laid out so every visible row stays addressable.
    static func gridBounds(canvasSize: CGSize?, settings: AppState.Settings, pitches: RowPitches? = nil) -> Cell {
        let columnWidth = cellWidth(settings: settings)
        let emptyH = emptyRowHeight(settings: settings)
        guard let canvasSize, columnWidth > 0, emptyH > 0 else {
            return Cell(column: 5, row: 8)
        }
        let usableWidth = max(columnWidth, canvasSize.width - origin.x)
        // Any column whose left edge is still left of the canvas right — the tile may
        // overhang (overflow chevron / fit). Keeps the rightmost pale strip droppable.
        let maxColumn = max(0, Int(floor((usableWidth - 1) / columnWidth)))
        return Cell(
            column: maxColumn,
            row: maxRow(canvasHeight: canvasSize.height, emptyH: emptyH, settings: settings, pitches: pitches)
        )
    }

    /// Auto-place bounds (sidebar move/copy, paste). Columns require the tile to fit fully
    /// inside the canvas so packing does not introduce a right overflow chevron.
    /// Drag lattice still uses `gridBounds` (overhanging pale strip stays droppable).
    static func placementGridBounds(
        canvasSize: CGSize?,
        settings: AppState.Settings,
        pitches: RowPitches? = nil
    ) -> Cell {
        let columnWidth = cellWidth(settings: settings)
        let emptyH = emptyRowHeight(settings: settings)
        guard let canvasSize, columnWidth > 0, emptyH > 0 else {
            return Cell(column: 5, row: 8)
        }
        let usableWidth = max(columnWidth, canvasSize.width - origin.x)
        let tileW = TileMetrics.tileWidth(iconSize: settings.iconSize)
        // Tile right edge must stay ≤ canvas right: origin.x + col*pitch + tileW ≤ width.
        let maxColumn = max(0, Int(floor((usableWidth - tileW) / columnWidth)))
        return Cell(
            column: maxColumn,
            row: maxRow(canvasHeight: canvasSize.height, emptyH: emptyH, settings: settings, pitches: pitches)
        )
    }

    /// Last row whose full-height tile still fits above the canvas bottom. Counting by empty-row
    /// pitch keeps half-height strips addressable; with `pitches`, rows laid out at their real
    /// heights count too — filled rows shorter than an empty one (high `emptyRowHeightFactor`)
    /// would otherwise sit on screen past the lattice.
    private static func maxRow(
        canvasHeight: CGFloat,
        emptyH: CGFloat,
        settings: AppState.Settings,
        pitches: RowPitches?
    ) -> Int {
        let tileH = TileMetrics.tileHeight(
            iconSize: settings.iconSize,
            labelSize: settings.labelSize,
            titleLineLimit: settings.titleLineLimit
        )
        let usableHeight = max(emptyH, canvasHeight - origin.y)
        var row = max(0, Int(floor((usableHeight - tileH) / emptyH)))
        guard let pitches else { return row }
        while row < 4096, pitches.position(row: row + 1, column: 0).y + tileH <= canvasHeight {
            row += 1
        }
        return row
    }

    /// Sparse-row layout from items’ painted heights (empty indices use empty-row factor).
    static func positionForGrid(
        row: Int,
        column: Int,
        items: [LauncherItem],
        settings: AppState.Settings
    ) -> CGPoint {
        RowPitches.make(items: items, settings: settings).position(row: row, column: column)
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
        items: [LauncherItem],
        settings: AppState.Settings,
        bounds: Cell
    ) -> Cell {
        cell(
            for: point,
            pitches: RowPitches.make(items: items, settings: settings),
            settings: settings,
            bounds: bounds
        )
    }

    private static func cell(
        for point: CGPoint,
        pitches: RowPitches,
        settings: AppState.Settings,
        bounds: Cell
    ) -> Cell {
        guard pitches.columnWidth > 0 else { return Cell(column: 0, row: 0) }

        let probe = iconCenter(forTileOrigin: point, settings: settings)
        let shiftX = CGFloat(settings.gridSpacingHorizontal) / 2
        let shiftY = CGFloat(settings.gridSpacingVertical) / 2
        let column = Int(floor((probe.x - (origin.x - shiftX)) / pitches.columnWidth))

        // Half-open strips `[edge, edge + height)`; above the first strip → row 0, below the last → bounds.row.
        var bestRow = max(0, bounds.row)
        var y = origin.y - shiftY
        for row in 0...max(0, bounds.row) {
            let h = pitches.height(row: row)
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
        let bounds = placementGridBounds(
            canvasSize: canvasSize,
            settings: settings,
            pitches: RowPitches.make(items: items, settings: settings)
        )
        let occupied = Set(items.map { cell(of: $0) })
        let free = nearestFreeCell(from: Cell(column: 0, row: 0), occupied: occupied, bounds: bounds)
        // Treat the free cell’s row as occupied for Y so a new tile does not land in empty pitch.
        let placeholder = LauncherItem(
            kind: .file,
            displayName: " ",
            position: .zero,
            gridColumn: free.column,
            gridRow: free.row
        )
        let pitches = RowPitches.make(items: items + [placeholder], settings: settings)
        let point = pitches.position(row: free.row, column: free.column)
        return (point, free)
    }

    /// Negative or shared cells (hand edits, older builds) draw tiles on top of each other.
    /// Each valid cell keeps its first owner in array order; the rest move to the nearest free cell.
    /// - Returns: `true` when any item moved.
    static func resolveInvalidCells(_ items: inout [LauncherItem]) -> Bool {
        var occupied = Set<Cell>()
        var displaced: [Int] = []
        for index in items.indices {
            let cell = cell(of: items[index])
            if cell.column >= 0, cell.row >= 0, occupied.insert(cell).inserted { continue }
            displaced.append(index)
        }
        for index in displaced {
            let free = nearestFreeCell(from: cell(of: items[index]), occupied: occupied)
            items[index].gridColumn = free.column
            items[index].gridRow = free.row
            occupied.insert(free)
        }
        return !displaced.isEmpty
    }

    static func nearestFreeCell(from preferred: Cell, occupied: Set<Cell>, bounds: Cell? = nil) -> Cell {
        let start = Cell(column: max(0, preferred.column), row: max(0, preferred.row))
        if !occupied.contains(start) { return start }

        let limit = bounds ?? Cell(column: 64, row: 64)
        if let free = firstFreeCell(preferringAfter: start, occupied: occupied, bounds: limit) {
            return free
        }

        // From the origin the scan above already covered every cell within `limit`.
        let scannedAll = start == Cell(column: 0, row: 0)
        for radius in 1...64 where !scannedAll {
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
