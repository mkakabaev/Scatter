import XCTest
@testable import Scatter_Dev

final class SnapToGridTests: XCTestCase {
    private var settings: AppState.Settings { .default }
    private let canvas = CGSize(width: 800, height: 600)

    func testResolveInvalidCellsMovesNegativeAndDuplicateCells() {
        var items = [
            item(column: 0, row: 0, name: "A"),
            item(column: 0, row: 0, name: "Duplicate"),
            item(column: -1, row: -2, name: "Negative"),
            item(column: 2, row: 1, name: "B"),
        ]
        XCTAssertTrue(SnapToGrid.resolveInvalidCells(&items))

        let cells = items.map(SnapToGrid.cell(of:))
        XCTAssertEqual(cells[0], .init(column: 0, row: 0), "First owner keeps its cell")
        XCTAssertEqual(cells[3], .init(column: 2, row: 1), "Valid cells never move")
        XCTAssertEqual(Set(cells).count, cells.count, "No two items share a cell")
        XCTAssertTrue(cells.allSatisfy { $0.column >= 0 && $0.row >= 0 })
    }

    func testResolveInvalidCellsLeavesValidLayoutAlone() {
        var items = [item(column: 0, row: 0, name: "A"), item(column: 3, row: 2, name: "B")]
        XCTAssertFalse(SnapToGrid.resolveInvalidCells(&items))
        XCTAssertEqual(items.map(SnapToGrid.cell(of:)), [.init(column: 0, row: 0), .init(column: 3, row: 2)])
    }

    func testPlaceReplacingOntoEmptyCellUpdatesGrid() {
        let a = item(column: 0, row: 0, name: "A")
        let proposed = SnapToGrid.positionForGrid(
            row: 0,
            column: 2,
            items: [a],
            settings: settings
        )
        let placed = SnapToGrid.placeReplacing(
            itemID: a.id,
            proposed: proposed,
            items: [a],
            settings: settings,
            canvasSize: canvas
        )
        XCTAssertEqual(placed.count, 1)
        XCTAssertEqual(placed[0].gridColumn, 2)
        XCTAssertEqual(placed[0].gridRow, 0)
    }

    func testPlaceReplacingOntoOccupiedCellShiftsOccupant() {
        let a = item(column: 0, row: 0, name: "A")
        let b = item(column: 1, row: 0, name: "B")
        let proposed = SnapToGrid.positionForGrid(
            row: 0,
            column: 1,
            items: [a, b],
            settings: settings
        )
        let placed = SnapToGrid.placeReplacing(
            itemID: a.id,
            proposed: proposed,
            items: [a, b],
            settings: settings,
            canvasSize: canvas
        )
        let byName = Dictionary(uniqueKeysWithValues: placed.map { ($0.displayName, $0) })
        XCTAssertEqual(byName["A"]?.gridColumn, 1)
        XCTAssertEqual(byName["A"]?.gridRow, 0)
        // Text-insert: B moves right of the landing cell.
        XCTAssertEqual(byName["B"]?.gridColumn, 2)
        XCTAssertEqual(byName["B"]?.gridRow, 0)
    }

    func testPlaceReplacingShiftsPastCanvasWithoutWrapping() {
        let bounds = SnapToGrid.gridBounds(canvasSize: canvas, settings: settings)
        // Fill row 0 through the last on-canvas column; drop A onto column 0 → everyone shifts right.
        var items = [item(column: 0, row: 0, name: "A")]
        for column in 1...bounds.column {
            items.append(item(column: column, row: 0, name: "C\(column)"))
        }
        // Drag B from another row onto occupied column 0.
        let b = item(column: bounds.column, row: 1, name: "B")
        items.append(b)
        let landOn0 = SnapToGrid.positionForGrid(
            row: 0,
            column: 0,
            items: items,
            settings: settings
        )
        let placed = SnapToGrid.placeReplacing(
            itemID: b.id,
            proposed: landOn0,
            items: items,
            settings: settings,
            canvasSize: canvas
        )
        let byName = Dictionary(uniqueKeysWithValues: placed.map { ($0.displayName, $0) })
        XCTAssertEqual(byName["B"]?.gridColumn, 0)
        XCTAssertEqual(byName["B"]?.gridRow, 0)
        XCTAssertEqual(byName["A"]?.gridColumn, 1)
        XCTAssertEqual(byName["A"]?.gridRow, 0)
        // Former last cell shifts past the canvas column bound — same row, no wrap.
        XCTAssertEqual(byName["C\(bounds.column)"]?.gridColumn, bounds.column + 1)
        XCTAssertEqual(byName["C\(bounds.column)"]?.gridRow, 0)
    }

    func testApplyCompressedPositionsDerivesFromGrid() {
        var items = [
            item(column: 0, row: 0, name: "A"),
            item(column: 0, row: 2, name: "C"),
        ]
        let before = items.map(\.position)
        SnapToGrid.applyCompressedPositions(items: &items, settings: settings)
        XCTAssertNotEqual(items.map(\.position), before)
        XCTAssertEqual(items[0].gridRow, 0)
        XCTAssertEqual(items[1].gridRow, 2)
        XCTAssertLessThan(items[0].position.y, items[1].position.y)
    }

    func testClampedEmptyRowHeightFactorBoundsAndRounding() {
        XCTAssertEqual(SnapToGrid.clampedEmptyRowHeightFactor(0.04), 0.1)
        XCTAssertEqual(SnapToGrid.clampedEmptyRowHeightFactor(1.7), 1.0)
        XCTAssertEqual(SnapToGrid.clampedEmptyRowHeightFactor(0.55), 0.6)
        XCTAssertEqual(SnapToGrid.clampedEmptyRowHeightFactor(0.5), 0.5)
    }

    func testPositionForGridUsesEmptyRowPitch() {
        var prefs = settings
        prefs.emptyRowHeightFactor = 0.5
        var items = [
            item(column: 0, row: 0, name: "A", settings: prefs),
            item(column: 0, row: 2, name: "C", settings: prefs),
        ]
        SnapToGrid.applyCompressedPositions(items: &items, settings: prefs)
        let pitches = SnapToGrid.RowPitches.make(items: items, settings: prefs)
        let row0 = pitches.position(row: 0, column: 0)
        let row1 = pitches.position(row: 1, column: 0)
        let row2 = pitches.position(row: 2, column: 0)

        let occupiedH = items[0].paintedHeight + prefs.gridSpacingVertical
        let reservedH = TileMetrics.tileHeight(
            iconSize: prefs.iconSize,
            labelSize: prefs.labelSize,
            titleLineLimit: prefs.titleLineLimit
        ) + prefs.gridSpacingVertical
        let emptyH = reservedH * 0.5

        XCTAssertEqual(row0.y, SnapToGrid.origin.y)
        XCTAssertEqual(row1.y, SnapToGrid.origin.y + occupiedH, accuracy: 0.001)
        XCTAssertEqual(row2.y, SnapToGrid.origin.y + occupiedH + emptyH, accuracy: 0.001)
    }

    func testOccupiedRowPitchUsesMaxPaintedTitleInRow() {
        var prefs = settings
        prefs.titleLineLimit = 3
        prefs.emptyRowHeightFactor = 0.5
        let longName = String(repeating: "LongTitleWord ", count: 8)
        var items = [
            item(column: 0, row: 0, name: "A", settings: prefs),
            item(column: 1, row: 0, name: longName, settings: prefs),
            item(column: 0, row: 1, name: "B", settings: prefs),
        ]
        SnapToGrid.applyCompressedPositions(items: &items, settings: prefs)

        XCTAssertGreaterThan(items[1].paintedHeight, items[0].paintedHeight)

        let pitches = SnapToGrid.RowPitches.make(items: items, settings: prefs)
        let tallH = items[1].paintedHeight
        XCTAssertEqual(pitches.height(row: 0), tallH + prefs.gridSpacingVertical, accuracy: 0.001)
        XCTAssertEqual(items[2].position.y, SnapToGrid.origin.y + tallH + prefs.gridSpacingVertical, accuracy: 0.001)
    }

    func testCanInsertEmptyColumnRequiresItemOnOrRight() {
        let items = [
            item(column: 0, row: 0, name: "A"),
            item(column: 2, row: 1, name: "C"),
        ]
        XCTAssertTrue(SnapToGrid.canInsertEmptyColumn(before: 0, items: items))
        XCTAssertTrue(SnapToGrid.canInsertEmptyColumn(before: 2, items: items))
        XCTAssertFalse(SnapToGrid.canInsertEmptyColumn(before: 3, items: items))
        XCTAssertFalse(SnapToGrid.canInsertEmptyColumn(before: 0, items: []))
    }

    func testHitTestCellFindsEmptyColumnUnderPointer() {
        // Items in columns 0 and 2 → column 1 is empty and deletable.
        let items = [
            item(column: 0, row: 0, name: "A"),
            item(column: 2, row: 0, name: "C"),
        ]
        let cellW = TileMetrics.tileWidth(iconSize: settings.iconSize) + settings.gridSpacingHorizontal
        let shiftX = CGFloat(settings.gridSpacingHorizontal) / 2
        // Center of pale column 1 (same edges as dragGridLines).
        let point = CGPoint(
            x: SnapToGrid.origin.x - shiftX + cellW * 1.5,
            y: SnapToGrid.origin.y + 10
        )
        let cell = SnapToGrid.hitTestCell(
            at: point,
            items: items,
            settings: settings,
            canvasSize: canvas
        )
        XCTAssertEqual(cell.column, 1)
        XCTAssertTrue(SnapToGrid.canDeleteEmptyColumn(cell.column, items: items))
    }

    func testRightmostIncompleteColumnIsAddressable() {
        // Canvas width leaves a partial cell rect past the last column whose tile fully fits.
        let tileW = TileMetrics.tileWidth(iconSize: settings.iconSize)
        let cellW = tileW + settings.gridSpacingHorizontal
        let lastFullTileColumn = 3
        let canvasWidth =
            SnapToGrid.origin.x
            + CGFloat(lastFullTileColumn) * cellW
            + tileW
            + cellW * 0.4
        let size = CGSize(width: canvasWidth, height: 600)
        let bounds = SnapToGrid.gridBounds(canvasSize: size, settings: settings)
        let overhangColumn = lastFullTileColumn + 1
        XCTAssertEqual(bounds.column, overhangColumn)
        // Auto-place must not use that overhang column (would add a right chevron).
        let placeBounds = SnapToGrid.placementGridBounds(canvasSize: size, settings: settings)
        XCTAssertEqual(placeBounds.column, lastFullTileColumn)

        let shiftX = CGFloat(settings.gridSpacingHorizontal) / 2
        let stripLeft = SnapToGrid.origin.x - shiftX + CGFloat(overhangColumn) * cellW
        let icon = CGFloat(settings.iconSize)
        let iconOffsetX = tileW / 2
        let iconOffsetY = TileMetrics.verticalPadding + icon / 2
        let proposed = CGPoint(
            x: stripLeft + 4 - iconOffsetX,
            y: SnapToGrid.origin.y - iconOffsetY
        )
        let occupant = item(column: 0, row: 0, name: "A")
        XCTAssertEqual(
            SnapToGrid.cell(for: proposed, items: [occupant], settings: settings, bounds: bounds),
            SnapToGrid.Cell(column: overhangColumn, row: 0)
        )
        let area = SnapToGrid.dragGridArea(items: [], settings: settings, canvasSize: size)
        let iconCenter = SnapToGrid.iconCenter(forTileOrigin: proposed, settings: settings)
        XCTAssertTrue(area.contains(iconCenter))
        XCTAssertEqual(area.maxX, canvasWidth, accuracy: 0.001)
    }

    func testCellForUsesIconCenterContainmentAcrossRowBoundary() {
        // Occupied row 0 (painted) + empty row 1 (factor) so strip heights differ.
        var items = [
            item(column: 0, row: 0, name: "A"),
            item(column: 0, row: 2, name: "C"),
        ]
        SnapToGrid.applyCompressedPositions(items: &items, settings: settings)
        let bounds = SnapToGrid.gridBounds(canvasSize: canvas, settings: settings)
        let pitches = SnapToGrid.RowPitches.make(items: items, settings: settings)
        let occupiedH = pitches.height(row: 0)
        let shiftY = CGFloat(settings.gridSpacingVertical) / 2
        let icon = CGFloat(settings.iconSize)
        let iconOffsetY = TileMetrics.verticalPadding + icon / 2

        // Pale boundary between row 0 and row 1.
        let boundaryY = SnapToGrid.origin.y - shiftY + occupiedH

        let stillIn0 = CGPoint(
            x: SnapToGrid.origin.x,
            y: boundaryY - 1 - iconOffsetY
        )
        XCTAssertEqual(
            SnapToGrid.cell(for: stillIn0, items: items, settings: settings, bounds: bounds),
            SnapToGrid.Cell(column: 0, row: 0)
        )

        let crossedInto1 = CGPoint(
            x: SnapToGrid.origin.x,
            y: boundaryY + 1 - iconOffsetY
        )
        XCTAssertEqual(
            SnapToGrid.cell(for: crossedInto1, items: items, settings: settings, bounds: bounds),
            SnapToGrid.Cell(column: 0, row: 1)
        )
    }

    func testPlaceReplacingUnknownIDReturnsUnchanged() {
        let a = item(column: 0, row: 0, name: "A")
        let proposed = SnapToGrid.positionForGrid(
            row: 0,
            column: 1,
            items: [a],
            settings: settings
        )
        let placed = SnapToGrid.placeReplacing(
            itemID: UUID(),
            proposed: proposed,
            items: [a],
            settings: settings,
            canvasSize: canvas
        )
        XCTAssertEqual(placed, [a])
    }

    func testPlaceReplacingOntoOwnCellKeepsGridAndSnapsPosition() {
        let a = item(column: 1, row: 0, name: "A")
        let proposed = SnapToGrid.positionForGrid(
            row: 0,
            column: 1,
            items: [a],
            settings: settings
        )
        let placed = SnapToGrid.placeReplacing(
            itemID: a.id,
            proposed: proposed,
            items: [a],
            settings: settings,
            canvasSize: canvas
        )
        XCTAssertEqual(placed.count, 1)
        XCTAssertEqual(placed[0].gridColumn, 1)
        XCTAssertEqual(placed[0].gridRow, 0)
        let expected = SnapToGrid.positionForGrid(
            row: 0,
            column: 1,
            items: placed,
            settings: settings
        )
        XCTAssertEqual(placed[0].position.x, expected.x, accuracy: 0.001)
        XCTAssertEqual(placed[0].position.y, expected.y, accuracy: 0.001)
        // Still no drop target for a true own-cell landing.
        XCTAssertTrue(
            SnapToGrid.dropTargetFrame(
                itemID: a.id,
                proposed: proposed,
                items: [a],
                settings: settings,
                canvasSize: canvas
            ) == .null
        )
    }

    /// Finder ingest into a 2-cell hole: provisional grid already matches the empty
    /// landing while `position` is still the free-form drop point (inside that cell).
    func testPlaceReplacingSnapsFreeFormIngestIntoEmptyHole() {
        var neighbors = [
            item(column: 0, row: 0, name: "A"),
            item(column: 1, row: 0, name: "B"),
            item(column: 2, row: 0, name: "C"),
            item(column: 5, row: 0, name: "D"),
        ]
        SnapToGrid.applyCompressedPositions(items: &neighbors, settings: settings)
        let cell3 = SnapToGrid.positionForGrid(row: 0, column: 3, items: neighbors, settings: settings)
        let cellW = SnapToGrid.cellWidth(settings: settings)
        // Still inside pale column 3 for icon-center targeting, but not the snapped origin
        // (matches Finder drop: provisional grid set, free-form `position` left as-is).
        let freeForm = CGPoint(x: cell3.x + cellW * 0.35, y: cell3.y)
        let bounds = SnapToGrid.gridBounds(canvasSize: canvas, settings: settings)
        XCTAssertEqual(
            SnapToGrid.cell(for: freeForm, items: neighbors, settings: settings, bounds: bounds),
            SnapToGrid.Cell(column: 3, row: 0),
            "precondition: proposed must resolve to the provisional empty cell"
        )
        var incoming = item(column: 3, row: 0, name: "Tauri")
        incoming.position = freeForm
        let items = neighbors + [incoming]
        let placed = SnapToGrid.placeReplacing(
            itemID: incoming.id,
            proposed: freeForm,
            items: items,
            settings: settings,
            canvasSize: canvas
        )
        let byName = Dictionary(uniqueKeysWithValues: placed.map { ($0.displayName, $0) })
        guard let tauri = byName["Tauri"] else {
            return XCTFail("Tauri missing")
        }
        XCTAssertEqual(tauri.gridColumn, 3)
        XCTAssertEqual(tauri.gridRow, 0)
        let snapped = SnapToGrid.positionForGrid(
            row: 0,
            column: 3,
            items: placed,
            settings: settings
        )
        XCTAssertEqual(tauri.position.x, snapped.x, accuracy: 0.001)
        XCTAssertEqual(tauri.position.y, snapped.y, accuracy: 0.001)
        XCTAssertGreaterThan(abs(tauri.position.x - freeForm.x), 1)
        // Neighbors in the hole’s bounding row stay put.
        XCTAssertEqual(byName["C"]?.gridColumn, 2)
        XCTAssertEqual(byName["D"]?.gridColumn, 5)
    }

    /// Finder ingest onto an occupied cell with matching provisional grid must still text-insert.
    func testPlaceReplacingIngestOntoOccupiedWithMatchingProvisional() {
        var neighbors = [item(column: 1, row: 0, name: "B")]
        SnapToGrid.applyCompressedPositions(items: &neighbors, settings: settings)
        let occupant = neighbors[0]
        let land = SnapToGrid.positionForGrid(row: 0, column: 1, items: neighbors, settings: settings)
        var incoming = item(column: 1, row: 0, name: "A")
        // Free-form point that still resolves to column 1 via icon center.
        incoming.position = CGPoint(x: land.x + 4, y: land.y)
        let placed = SnapToGrid.placeReplacing(
            itemID: incoming.id,
            proposed: incoming.position,
            items: [occupant, incoming],
            settings: settings,
            canvasSize: canvas
        )
        let byName = Dictionary(uniqueKeysWithValues: placed.map { ($0.displayName, $0) })
        guard let a = byName["A"], let b = byName["B"] else {
            return XCTFail("placed items missing")
        }
        XCTAssertEqual(a.gridColumn, 1)
        XCTAssertEqual(a.gridRow, 0)
        XCTAssertEqual(b.gridColumn, 2)
        XCTAssertEqual(b.gridRow, 0)
        let snappedA = SnapToGrid.positionForGrid(
            row: 0,
            column: 1,
            items: placed,
            settings: settings
        )
        XCTAssertEqual(a.position.x, snappedA.x, accuracy: 0.001)
    }

    /// Finder ingest into empty rows must land in the cell whose cell rect held the icon center before
    /// the drop (the provisional grid used to come from the tile top-left and land a row up).
    func testFinderIngestIntoEmptyRowsLandsInCellUnderIcon() {
        var existing = [item(column: 0, row: 0, name: "A")]
        SnapToGrid.applyCompressedPositions(items: &existing, settings: settings)
        let bounds = SnapToGrid.gridBounds(canvasSize: canvas, settings: settings)
        let x = SnapToGrid.positionForGrid(row: 0, column: 1, items: existing, settings: settings).x

        for y in stride(from: CGFloat(0), through: 400, by: 3) {
            let proposed = CGPoint(x: x, y: y)
            let expected = SnapToGrid.cell(for: proposed, items: existing, settings: settings, bounds: bounds)
            var incoming = LauncherItem(kind: .file, displayName: "New", position: proposed)
            incoming.gridColumn = expected.column
            incoming.gridRow = expected.row
            let placed = SnapToGrid.placeReplacing(
                itemID: incoming.id,
                proposed: proposed,
                items: existing + [incoming],
                settings: settings,
                canvasSize: canvas
            )
            let landed = placed.first { $0.id == incoming.id }
            XCTAssertEqual(landed?.gridRow, expected.row, "drop at y=\(y)")
            XCTAssertEqual(landed?.gridColumn, expected.column, "drop at y=\(y)")
        }
    }

    func testDropTargetFrameIsCellRectInsetByHalfGutter() {
        var items = [
            item(column: 0, row: 0, name: "A"),
            item(column: 2, row: 0, name: "B"),
        ]
        SnapToGrid.applyCompressedPositions(items: &items, settings: settings)
        let a = items[0]
        let proposed = SnapToGrid.positionForGrid(
            row: 0,
            column: 1,
            items: items,
            settings: settings
        )
        let frame = SnapToGrid.dropTargetFrame(
            itemID: a.id,
            proposed: proposed,
            items: items,
            settings: settings,
            canvasSize: canvas
        )
        XCTAssertFalse(frame == .null)
        let pitches = SnapToGrid.RowPitches.make(items: items, settings: settings)
        let expected = tileFootprint(column: 1, row: 0, pitches: pitches)
        XCTAssertEqual(frame.origin.x, expected.origin.x, accuracy: 0.001)
        XCTAssertEqual(frame.origin.y, expected.origin.y, accuracy: 0.001)
        XCTAssertEqual(frame.width, expected.width, accuracy: 0.001)
        XCTAssertEqual(frame.height, expected.height, accuracy: 0.001)
    }

    func testInsertAndDeleteEmptyRowShiftsGrid() {
        var items = [
            item(column: 0, row: 0, name: "A"),
            item(column: 0, row: 1, name: "B"),
        ]
        SnapToGrid.insertEmptyRow(before: 1, items: &items, settings: settings)
        let byName = Dictionary(uniqueKeysWithValues: items.map { ($0.displayName, $0) })
        XCTAssertEqual(byName["A"]?.gridRow, 0)
        XCTAssertEqual(byName["B"]?.gridRow, 2)
        XCTAssertTrue(SnapToGrid.canDeleteEmptyRow(1, items: items))

        SnapToGrid.deleteEmptyRow(1, items: &items, settings: settings)
        let after = Dictionary(uniqueKeysWithValues: items.map { ($0.displayName, $0) })
        XCTAssertEqual(after["A"]?.gridRow, 0)
        XCTAssertEqual(after["B"]?.gridRow, 1)
    }

    func testInsertAndDeleteEmptyColumnShiftsGrid() {
        var items = [
            item(column: 0, row: 0, name: "A"),
            item(column: 1, row: 0, name: "B"),
            item(column: 2, row: 1, name: "C"),
        ]
        SnapToGrid.insertEmptyColumn(before: 1, items: &items, settings: settings)
        var byName = Dictionary(uniqueKeysWithValues: items.map { ($0.displayName, $0) })
        XCTAssertEqual(byName["A"]?.gridColumn, 0)
        XCTAssertEqual(byName["B"]?.gridColumn, 2)
        XCTAssertEqual(byName["C"]?.gridColumn, 3)
        XCTAssertEqual(byName["C"]?.gridRow, 1)
        XCTAssertTrue(SnapToGrid.canDeleteEmptyColumn(1, items: items))

        SnapToGrid.deleteEmptyColumn(1, items: &items, settings: settings)
        byName = Dictionary(uniqueKeysWithValues: items.map { ($0.displayName, $0) })
        XCTAssertEqual(byName["A"]?.gridColumn, 0)
        XCTAssertEqual(byName["B"]?.gridColumn, 1)
        XCTAssertEqual(byName["C"]?.gridColumn, 2)
    }

    func testCanDeleteEmptyRowAndColumnRejectOccupiedOrTrailing() {
        let items = [
            item(column: 0, row: 0, name: "A"),
            item(column: 2, row: 2, name: "C"),
        ]
        // Occupied.
        XCTAssertFalse(SnapToGrid.canDeleteEmptyRow(0, items: items))
        XCTAssertFalse(SnapToGrid.canDeleteEmptyColumn(2, items: items))
        // Empty but nothing below / right to shift.
        XCTAssertFalse(SnapToGrid.canDeleteEmptyRow(3, items: items))
        XCTAssertFalse(SnapToGrid.canDeleteEmptyColumn(3, items: items))
        // Negative indices clamp to 0, which is occupied.
        XCTAssertFalse(SnapToGrid.canDeleteEmptyRow(-1, items: items))
        XCTAssertFalse(SnapToGrid.canDeleteEmptyColumn(-1, items: items))
        XCTAssertFalse(SnapToGrid.canDeleteEmptyRow(1, items: []))
        // Empty with something after it.
        XCTAssertTrue(SnapToGrid.canDeleteEmptyRow(1, items: items))
        XCTAssertTrue(SnapToGrid.canDeleteEmptyColumn(1, items: items))

        var unchanged = items
        SnapToGrid.deleteEmptyRow(0, items: &unchanged, settings: settings)
        XCTAssertEqual(unchanged.map(\.gridRow), items.map(\.gridRow))
    }

    func testTextInsertShiftStopsAtFirstGap() {
        let items = [
            item(column: 0, row: 0, name: "A"),
            item(column: 1, row: 0, name: "B"),
            item(column: 3, row: 0, name: "D"),
            item(column: 0, row: 1, name: "X"),
        ]
        let landOn0 = SnapToGrid.positionForGrid(row: 0, column: 0, items: items, settings: settings)
        let placed = SnapToGrid.placeReplacing(
            itemID: items[3].id,
            proposed: landOn0,
            items: items,
            settings: settings,
            canvasSize: canvas
        )
        let byName = Dictionary(uniqueKeysWithValues: placed.map { ($0.displayName, $0) })
        XCTAssertEqual(byName["X"]?.gridColumn, 0)
        XCTAssertEqual(byName["X"]?.gridRow, 0)
        XCTAssertEqual(byName["A"]?.gridColumn, 1)
        XCTAssertEqual(byName["B"]?.gridColumn, 2, "B fills the gap at column 2")
        XCTAssertEqual(byName["D"]?.gridColumn, 3, "past the first gap nothing moves")
    }

    func testPlaceReplacingResolvesDuplicateCellsOfOtherItems() {
        // Two items persisted on the same cell (e.g. a corrupted or merged layout).
        let items = [
            item(column: 0, row: 0, name: "A"),
            item(column: 0, row: 0, name: "A2"),
            item(column: 2, row: 1, name: "M"),
        ]
        let land = SnapToGrid.positionForGrid(row: 1, column: 0, items: items, settings: settings)
        let placed = SnapToGrid.placeReplacing(
            itemID: items[2].id,
            proposed: land,
            items: items,
            settings: settings,
            canvasSize: canvas
        )
        let cells = placed.map { SnapToGrid.Cell(column: $0.gridColumn, row: $0.gridRow) }
        XCTAssertEqual(Set(cells).count, placed.count, "every item ends on its own cell")
        let byName = Dictionary(uniqueKeysWithValues: placed.map { ($0.displayName, $0) })
        XCTAssertEqual(byName["M"]?.gridColumn, 0)
        XCTAssertEqual(byName["M"]?.gridRow, 1)
    }

    func testNearestFreeCellPastFullBoundsAddsRow() {
        let bounds = SnapToGrid.Cell(column: 1, row: 1)
        let occupied: Set<SnapToGrid.Cell> = [
            .init(column: 0, row: 0), .init(column: 1, row: 0),
            .init(column: 0, row: 1), .init(column: 1, row: 1),
        ]
        let free = SnapToGrid.nearestFreeCell(from: .init(column: 0, row: 0), occupied: occupied, bounds: bounds)
        XCTAssertFalse(occupied.contains(free))
        XCTAssertLessThanOrEqual(free.column, bounds.column, "never past the placement column bound")
        XCTAssertEqual(free, SnapToGrid.Cell(column: 0, row: 2))
    }

    func testDragGridLinesPinRightEdgeToCanvas() {
        let cellW = SnapToGrid.cellWidth(settings: settings)
        for fraction in stride(from: 0.05, through: 0.95, by: 0.15) {
            let width = SnapToGrid.origin.x + cellW * (3 + fraction)
            let size = CGSize(width: width, height: 400)
            let lines = SnapToGrid.dragGridLines(items: [], settings: settings, canvasSize: size)
            XCTAssertEqual(lines.columnEdges.last ?? -1, width, accuracy: 0.001, "width \(width)")
            XCTAssertEqual(lines.columnEdges, lines.columnEdges.sorted(), "edges stay ordered")
            XCTAssertEqual(Set(lines.columnEdges).count, lines.columnEdges.count, "no duplicate edge")
        }
    }

    func testNextFreePlacementSkipsOccupiedOrigin() {
        let a = item(column: 0, row: 0, name: "A")
        let placement = SnapToGrid.nextFreePlacement(
            items: [a],
            settings: settings,
            canvasSize: canvas
        )
        XCTAssertEqual(placement.cell.column, 1)
        XCTAssertEqual(placement.cell.row, 0)
    }

    func testNextFreePlacementWrapsBeforeOverhangColumn() {
        let tileW = TileMetrics.tileWidth(iconSize: settings.iconSize)
        let cellW = tileW + settings.gridSpacingHorizontal
        let lastFullTileColumn = 3
        let canvasWidth =
            SnapToGrid.origin.x
            + CGFloat(lastFullTileColumn) * cellW
            + tileW
            + cellW * 0.4
        let size = CGSize(width: canvasWidth, height: 600)
        XCTAssertGreaterThan(
            SnapToGrid.gridBounds(canvasSize: size, settings: settings).column,
            SnapToGrid.placementGridBounds(canvasSize: size, settings: settings).column
        )
        var items: [LauncherItem] = []
        for column in 0...lastFullTileColumn {
            items.append(item(column: column, row: 0, name: "C\(column)"))
        }
        let placement = SnapToGrid.nextFreePlacement(
            items: items,
            settings: settings,
            canvasSize: size
        )
        XCTAssertEqual(placement.cell.column, 0)
        XCTAssertEqual(placement.cell.row, 1)
    }

    func testFilledRowsOnScreenStayInBoundsAtFullEmptyRowFactor() {
        // Empty pitch reserves every title line; one-line filled rows are shorter, so more fit.
        var prefs = settings
        prefs.emptyRowHeightFactor = 1.0
        prefs.titleLineLimit = 4
        let size = CGSize(width: 800, height: 900)
        var items: [LauncherItem] = []
        for row in 0..<20 {
            items.append(item(column: 0, row: row, name: "R\(row)", settings: prefs))
        }
        SnapToGrid.applyCompressedPositions(items: &items, settings: prefs)
        let tileH = TileMetrics.tileHeight(
            iconSize: prefs.iconSize,
            labelSize: prefs.labelSize,
            titleLineLimit: prefs.titleLineLimit
        )
        let lastVisibleRow = items.filter { $0.position.y + tileH <= size.height }.map(\.gridRow).max() ?? -1
        let emptyOnly = SnapToGrid.gridBounds(canvasSize: size, settings: prefs)
        let pitches = SnapToGrid.RowPitches.make(items: items, settings: prefs)
        let withPitches = SnapToGrid.gridBounds(canvasSize: size, settings: prefs, pitches: pitches)
        XCTAssertLessThan(emptyOnly.row, lastVisibleRow, "precondition: empty pitch alone undercounts")
        XCTAssertEqual(withPitches.row, lastVisibleRow)
        XCTAssertEqual(
            SnapToGrid.placementGridBounds(canvasSize: size, settings: prefs, pitches: pitches).row,
            lastVisibleRow
        )
    }

    // MARK: - Multi-item drag

    func testGroupDropKeepsShapeAndOthersFlowAroundPinnedCells() throws {
        // A B C on row 0; dragged X and Y on row 1, two columns apart.
        var items = [
            item(column: 2, row: 0, name: "A"),
            item(column: 3, row: 0, name: "B"),
            item(column: 4, row: 0, name: "C"),
            item(column: 0, row: 1, name: "X"),
            item(column: 2, row: 1, name: "Y"),
        ]
        SnapToGrid.applyCompressedPositions(items: &items, settings: settings)
        let (x, y) = (items[3], items[4])
        let landing = SnapToGrid.groupLanding(
            primaryID: x.id,
            itemIDs: [x.id, y.id],
            proposed: SnapToGrid.testOrigin(iconCenteredIn: .init(column: 2, row: 0), items: items, settings: settings),
            items: items,
            settings: settings,
            canvasSize: canvas
        )
        XCTAssertEqual(landing, [x.id: .init(column: 2, row: 0), y.id: .init(column: 4, row: 0)])

        let placed = SnapToGrid.placeGroup(try XCTUnwrap(landing), items: items, settings: settings, canvasSize: canvas)
        XCTAssertEqual(columnsByName(placed, row: 0), ["X": 2, "A": 3, "Y": 4, "B": 5, "C": 6])
        XCTAssertTrue(placed.allSatisfy { $0.gridRow == 0 }, "nothing wraps; row 1 is vacated")
    }

    func testGroupLandingShiftsBlockOffNegativeCells() {
        var items = [
            item(column: 0, row: 1, name: "X"),
            item(column: 2, row: 1, name: "Y"),
        ]
        SnapToGrid.applyCompressedPositions(items: &items, settings: settings)
        // Grab Y and drop it on column 0 — X would land on column -2.
        let landing = SnapToGrid.groupLanding(
            primaryID: items[1].id,
            itemIDs: Set(items.map(\.id)),
            proposed: SnapToGrid.testOrigin(iconCenteredIn: .init(column: 0, row: 0), items: items, settings: settings),
            items: items,
            settings: settings,
            canvasSize: canvas
        )
        XCTAssertEqual(landing, [items[0].id: .init(column: 0, row: 0), items[1].id: .init(column: 2, row: 0)])
    }

    func testGroupLandingOnOwnCellsIsNoOp() {
        var items = [
            item(column: 1, row: 0, name: "X"),
            item(column: 2, row: 1, name: "Y"),
        ]
        SnapToGrid.applyCompressedPositions(items: &items, settings: settings)
        let proposed = SnapToGrid.testOrigin(iconCenteredIn: .init(column: 1, row: 0), items: items, settings: settings)
        let ids = Set(items.map(\.id))
        XCTAssertNil(SnapToGrid.groupLanding(
            primaryID: items[0].id, itemIDs: ids, proposed: proposed,
            items: items, settings: settings, canvasSize: canvas
        ))
        XCTAssertEqual(SnapToGrid.groupDropTargetFrames(
            primaryID: items[0].id, itemIDs: ids, proposed: proposed,
            items: items, settings: settings, canvasSize: canvas
        ), [])
    }

    func testGroupMoveLeavesVacatedCellsAsGaps() throws {
        var items = [
            item(column: 0, row: 0, name: "X"),
            item(column: 1, row: 0, name: "Y"),
            item(column: 2, row: 0, name: "A"),
            item(column: 4, row: 0, name: "D"),
        ]
        SnapToGrid.applyCompressedPositions(items: &items, settings: settings)
        let landing = try XCTUnwrap(SnapToGrid.groupLanding(
            primaryID: items[0].id,
            itemIDs: [items[0].id, items[1].id],
            proposed: SnapToGrid.testOrigin(iconCenteredIn: .init(column: 1, row: 0), items: items, settings: settings),
            items: items,
            settings: settings,
            canvasSize: canvas
        ))
        let placed = SnapToGrid.placeGroup(landing, items: items, settings: settings, canvasSize: canvas)
        XCTAssertEqual(columnsByName(placed, row: 0), ["X": 1, "Y": 2, "A": 3, "D": 4], "column 0 stays empty")
    }

    func testGroupCopyPushesOriginalsInTheWay() {
        var items = [
            item(column: 0, row: 0, name: "X"),
            item(column: 1, row: 0, name: "Y"),
        ]
        SnapToGrid.applyCompressedPositions(items: &items, settings: settings)
        var xCopy = items[0]
        xCopy.id = UUID()
        xCopy.displayName = "X'"
        var yCopy = items[1]
        yCopy.id = UUID()
        yCopy.displayName = "Y'"
        let placed = SnapToGrid.placeGroup(
            [xCopy.id: .init(column: 1, row: 0), yCopy.id: .init(column: 2, row: 0)],
            items: items + [xCopy, yCopy],
            settings: settings,
            canvasSize: canvas
        )
        XCTAssertEqual(columnsByName(placed, row: 0), ["X": 0, "X'": 1, "Y'": 2, "Y": 3])
    }

    func testGroupDropTargetFramesKeepTileGutterForEveryLanding() {
        var items = [
            item(column: 0, row: 0, name: "X"),
            item(column: 1, row: 1, name: "Y"),
        ]
        SnapToGrid.applyCompressedPositions(items: &items, settings: settings)
        let frames = SnapToGrid.groupDropTargetFrames(
            primaryID: items[0].id,
            itemIDs: Set(items.map(\.id)),
            proposed: SnapToGrid.testOrigin(iconCenteredIn: .init(column: 2, row: 0), items: items, settings: settings),
            items: items,
            settings: settings,
            canvasSize: canvas
        )
        let pitches = SnapToGrid.RowPitches.make(items: items, settings: settings)
        let expected = [SnapToGrid.Cell(column: 2, row: 0), .init(column: 3, row: 1)].map {
            tileFootprint(column: $0.column, row: $0.row, pitches: pitches)
        }
        XCTAssertEqual(frames, expected)
    }

    /// Occupied-row drop target: snapped tile top-left, column width and row pitch minus the gutter.
    private func tileFootprint(column: Int, row: Int, pitches: SnapToGrid.RowPitches) -> CGRect {
        let top = pitches.position(row: row, column: column)
        return CGRect(
            x: top.x,
            y: top.y,
            width: pitches.columnWidth - CGFloat(settings.gridSpacingHorizontal),
            height: pitches.height(row: row) - CGFloat(settings.gridSpacingVertical)
        )
    }

    private func columnsByName(_ items: [LauncherItem], row: Int) -> [String: Int] {
        Dictionary(uniqueKeysWithValues: items.filter { $0.gridRow == row }.map { ($0.displayName, $0.gridColumn) })
    }

    private func item(
        column: Int,
        row: Int,
        name: String,
        settings: AppState.Settings? = nil
    ) -> LauncherItem {
        let prefs = settings ?? self.settings
        var draft = LauncherItem(
            kind: .file,
            displayName: name,
            position: .zero,
            gridColumn: column,
            gridRow: row
        )
        // Position from one-item row pitches so early tests that don't applyCompressed still have coords.
        draft.position = SnapToGrid.RowPitches.make(items: [draft], settings: prefs)
            .position(row: row, column: column)
        return draft
    }
}

extension SnapToGrid {
    /// Tile top-left whose icon center sits in the middle of `cell`’s cell rect (drag probe),
    /// so short empty-row strips still resolve to `cell`.
    static func testOrigin(iconCenteredIn cell: Cell, items: [LauncherItem], settings: AppState.Settings) -> CGPoint {
        let pitches = RowPitches.make(items: items, settings: settings)
        let top = pitches.position(row: cell.row, column: cell.column)
        let center = CGPoint(
            x: top.x - CGFloat(settings.gridSpacingHorizontal) / 2 + pitches.columnWidth / 2,
            y: top.y - CGFloat(settings.gridSpacingVertical) / 2 + pitches.height(row: cell.row) / 2
        )
        return CGPoint(
            x: center.x - TileMetrics.tileWidth(iconSize: settings.iconSize) / 2,
            y: center.y - TileMetrics.verticalPadding - CGFloat(settings.iconSize) / 2
        )
    }
}
