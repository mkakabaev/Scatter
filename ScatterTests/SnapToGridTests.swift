import XCTest
@testable import Scatter_Dev

final class SnapToGridTests: XCTestCase {
    private var settings: AppState.Settings { .default }
    private let canvas = CGSize(width: 800, height: 600)

    func testPlaceReplacingOntoEmptyCellUpdatesGrid() {
        let a = item(column: 0, row: 0, name: "A")
        let proposed = SnapToGrid.positionForGrid(
            row: 0,
            column: 2,
            occupiedRows: [0],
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
            occupiedRows: [0],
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
        let occupied: Set<Int> = [0, 2]
        let row0 = SnapToGrid.positionForGrid(row: 0, column: 0, occupiedRows: occupied, settings: prefs)
        let row1 = SnapToGrid.positionForGrid(row: 1, column: 0, occupiedRows: occupied, settings: prefs)
        let row2 = SnapToGrid.positionForGrid(row: 2, column: 0, occupiedRows: occupied, settings: prefs)

        let tileH = TileMetrics.tileHeight(
            iconSize: prefs.iconSize,
            labelSize: prefs.labelSize,
            titleLineLimit: prefs.titleLineLimit
        )
        let fullH = tileH + prefs.gridSpacingVertical
        let emptyH = fullH * 0.5

        XCTAssertEqual(row0.y, SnapToGrid.origin.y)
        XCTAssertEqual(row1.y, SnapToGrid.origin.y + fullH, accuracy: 0.001)
        XCTAssertEqual(row2.y, SnapToGrid.origin.y + fullH + emptyH, accuracy: 0.001)
    }

    func testCellForUsesIconCenterContainmentAcrossRowBoundary() {
        // Occupied row 0 (full) + empty row 1 (half) so strip heights differ — nearest-tile-center
        // targeting used to flip early; icon-center containment follows the pale edges.
        let occupied: Set<Int> = [0, 2]
        let bounds = SnapToGrid.gridBounds(canvasSize: canvas, settings: settings)
        let tileH = TileMetrics.tileHeight(
            iconSize: settings.iconSize,
            labelSize: settings.labelSize,
            titleLineLimit: settings.titleLineLimit
        )
        let fullH = tileH + settings.gridSpacingVertical
        let shiftY = CGFloat(settings.gridSpacingVertical) / 2
        let icon = CGFloat(settings.iconSize)
        let iconOffsetY = TileMetrics.verticalPadding + icon / 2

        // Pale boundary between row 0 and row 1.
        let boundaryY = SnapToGrid.origin.y - shiftY + fullH

        let stillIn0 = CGPoint(
            x: SnapToGrid.origin.x,
            y: boundaryY - 1 - iconOffsetY
        )
        XCTAssertEqual(
            SnapToGrid.cell(for: stillIn0, occupiedRows: occupied, settings: settings, bounds: bounds),
            SnapToGrid.Cell(column: 0, row: 0)
        )

        let crossedInto1 = CGPoint(
            x: SnapToGrid.origin.x,
            y: boundaryY + 1 - iconOffsetY
        )
        XCTAssertEqual(
            SnapToGrid.cell(for: crossedInto1, occupiedRows: occupied, settings: settings, bounds: bounds),
            SnapToGrid.Cell(column: 0, row: 1)
        )
    }

    func testPlaceReplacingUnknownIDReturnsUnchanged() {
        let a = item(column: 0, row: 0, name: "A")
        let proposed = SnapToGrid.positionForGrid(
            row: 0,
            column: 1,
            occupiedRows: [0],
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

    private func item(column: Int, row: Int, name: String) -> LauncherItem {
        let point = SnapToGrid.positionForGrid(
            row: row,
            column: column,
            occupiedRows: [row],
            settings: settings
        )
        return LauncherItem(
            kind: .file,
            displayName: name,
            position: .init(point),
            gridColumn: column,
            gridRow: row
        )
    }
}
