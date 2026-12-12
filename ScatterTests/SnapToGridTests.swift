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
