import XCTest
@testable import Scatter_Dev

/// Session rules on a real `AppStore`: Escape order, when canvas selection clears, when search ends,
/// and all-or-nothing Option-copy. `state.json` lives in a per-test folder.
@MainActor
final class AppStoreTests: XCTestCase {
    private let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("scatter-store-\(UUID().uuidString)", isDirectory: true)

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        QuickLookPreview.shared.close()
        try? FileManager.default.removeItem(at: tempDir)
    }

    private struct Fixture {
        let store: AppStore
        let open: UUID
        let other: UUID
        let items: [UUID]
    }

    /// Two collections; the open one holds `items` (default: three links in row 0).
    /// The store bootstraps (and prunes unowned sidecars) on init, so `items` is built after it.
    private func makeFixture() -> Fixture {
        makeFixture { [] }
    }

    private func makeFixture(items makeItems: () throws -> [LauncherItem]) rethrows -> Fixture {
        let store = AppStore(persister: StatePersister(fileURL: tempDir.appendingPathComponent("state.json")))
        let custom = try makeItems()
        let items = !custom.isEmpty ? custom : (0..<3).map {
            LauncherItem(
                kind: .url,
                urlString: "https://example.com/\($0)",
                displayName: "Item \($0)",
                position: .zero,
                gridColumn: $0
            )
        }
        let open = AppState.Collection(name: "Open", sortIndex: 0, items: items)
        let other = AppState.Collection(name: "Other", sortIndex: 1)
        store.mutate {
            $0.collections = [open, other]
            $0.settings.selectedCollectionID = open.id
        }
        return Fixture(store: store, open: open.id, other: other.id, items: items.map(\.id))
    }

    /// Lets the same-turn `suppressHideFromCancel` guard reset, as between two real key presses.
    private func nextRunLoopTurn() {
        let turn = expectation(description: "main queue turn")
        DispatchQueue.main.async { turn.fulfill() }
        wait(for: [turn], timeout: 1)
    }

    // MARK: - Escape

    func testEscapeClosesSearchThenMultiSelectionThenHides() {
        let f = makeFixture()
        f.store.showMainWindow()
        f.store.toggleItemSelection(f.items[0])
        f.store.toggleItemSelection(f.items[1])
        f.store.appendTypedCharacter("i")
        XCTAssertTrue(f.store.isSearching)

        f.store.handleMainWindowCancel()
        XCTAssertFalse(f.store.isSearching)
        XCTAssertEqual(f.store.selectedItemIDs, [f.items[0], f.items[1]], "multi-selection survives closing search")
        XCTAssertTrue(f.store.isMainWindowVisible)

        f.store.handleMainWindowCancel()
        XCTAssertTrue(f.store.isMainWindowVisible, "same-turn repeat after closing search is swallowed")

        nextRunLoopTurn()
        f.store.handleMainWindowCancel()
        XCTAssertTrue(f.store.selectedItemIDs.isEmpty)
        XCTAssertTrue(f.store.isMainWindowVisible)

        f.store.handleMainWindowCancel()
        XCTAssertFalse(f.store.isMainWindowVisible)
    }

    func testEscapeDoesNothingWhileBlockingUIIsUp() {
        let f = makeFixture()
        f.store.showMainWindow()
        f.store.reportIngestFailure("nope")

        f.store.handleMainWindowCancel()
        XCTAssertTrue(f.store.isMainWindowVisible)
        XCTAssertNotNil(f.store.mainWindowAlert)
    }

    // MARK: - Recents

    func testRecentsAreNewestFirstAndReorderOnlyOnShow() {
        let f = makeFixture()
        f.store.recordOpen(f.items[0], at: Date(timeIntervalSinceReferenceDate: 100))
        f.store.recordOpen(f.items[2], at: Date(timeIntervalSinceReferenceDate: 200))
        f.store.showMainWindow()
        XCTAssertEqual(f.store.recentItems(limit: 5).map(\.id), [f.items[2], f.items[0]])
        XCTAssertEqual(f.store.recentItems(limit: 1).map(\.id), [f.items[2]])
        XCTAssertEqual(f.store.recentItems(limit: 5).map(\.collectionName), ["Open", "Open"])

        f.store.recordOpen(f.items[1], at: Date(timeIntervalSinceReferenceDate: 300))
        XCTAssertEqual(f.store.recentItems(limit: 5).map(\.id), [f.items[2], f.items[0]], "frozen while visible")

        f.store.hideMainWindow()
        f.store.showMainWindow()
        XCTAssertEqual(f.store.recentItems(limit: 5).map(\.id), [f.items[1], f.items[2], f.items[0]])
    }

    func testRemovedItemLeavesRecentsAndTheNextOneFillsIn() {
        let f = makeFixture()
        for (offset, id) in f.items.enumerated() {
            f.store.recordOpen(id, at: Date(timeIntervalSinceReferenceDate: Double(offset)))
        }
        f.store.showMainWindow()
        f.store.removeItem(f.items[2])
        XCTAssertEqual(f.store.recentItems(limit: 2).map(\.id), [f.items[1], f.items[0]])
    }

    func testRecentsSurviveRelaunchAndAreNotCopiedToClones() {
        let f = makeFixture()
        f.store.recordOpen(f.items[0])
        XCTAssertTrue(f.store.copyItems([f.items[0]], toCollection: f.other))
        XCTAssertTrue(f.store.flushPendingSave())

        let relaunched = AppStore(persister: StatePersister(fileURL: tempDir.appendingPathComponent("state.json")))
        XCTAssertEqual(relaunched.recentItems(limit: 5).map(\.id), [f.items[0]])
    }

    func testRemoveFromRecentsKeepsTheItem() {
        let f = makeFixture()
        f.store.recordOpen(f.items[0], at: Date(timeIntervalSinceReferenceDate: 100))
        f.store.recordOpen(f.items[1], at: Date(timeIntervalSinceReferenceDate: 200))
        f.store.showMainWindow()

        f.store.removeFromRecents(f.items[1])
        XCTAssertEqual(f.store.recentItems(limit: 5).map(\.id), [f.items[0]], "gone at once")
        XCTAssertNotNil(f.store.findItem(f.items[1]))

        f.store.hideMainWindow()
        f.store.showMainWindow()
        XCTAssertEqual(f.store.recentItems(limit: 5).map(\.id), [f.items[0]], "stays gone after a re-show")
    }

    func testShowInCollectionOpensTheItemsCollectionAndSelectsOnlyIt() {
        let f = makeFixture()
        f.store.selectCollection(f.other)
        f.store.showInCollection(f.items[1])
        XCTAssertEqual(f.store.selectedCollection?.id, f.open)
        XCTAssertEqual(f.store.selectedItemIDs, [f.items[1]])

        f.store.toggleItemSelection(f.items[2])
        f.store.showInCollection(f.items[0])
        XCTAssertEqual(f.store.selectedItemIDs, [f.items[0]], "replaces a multi-selection in the open collection")
    }

    func testRecentMenuOffersOnlyCommandsThatWorkFromAnyCollection() throws {
        let f = makeFixture()
        let link = try XCTUnwrap(f.store.findItem(f.items[0]))
        let app = LauncherItem(kind: .app, displayName: "App", position: .zero)
        func titles(_ item: LauncherItem) -> [String] {
            LauncherItemMenus.recentMenu(for: item, store: f.store).map { $0.isSeparator ? "-" : $0.title }
        }

        XCTAssertEqual(titles(link), [
            "Open", "Show in Collection", "Quick Look", "-",
            "Copy Link", "-",
            "Open With", "Always Open in", "-",
            "Remove from Recent",
        ])
        XCTAssertEqual(titles(app), [
            "Open", "Reveal in Finder", "Show in Collection", "Quick Look", "-",
            "Remove from Recent",
        ])
    }

    func testRecentRowLimitLetsCollectionsGoFirst() {
        XCTAssertEqual(RecentListMetrics.rowLimit(sidebarHeight: 700, collectionCount: 6), 5)
        XCTAssertEqual(RecentListMetrics.rowLimit(sidebarHeight: 400, collectionCount: 6), 3)
        XCTAssertEqual(RecentListMetrics.rowLimit(sidebarHeight: 350, collectionCount: 14), 2)
    }

    // MARK: - Selection and search

    func testSwitchingCollectionClearsSelectionAndEndsSearch() {
        let f = makeFixture()
        f.store.setCanvasSelection(f.items[0])
        f.store.appendTypedCharacter("i")

        f.store.selectCollection(f.other)
        XCTAssertEqual(f.store.selectedCollection?.id, f.other)
        XCTAssertTrue(f.store.selectedItemIDs.isEmpty)
        XCTAssertFalse(f.store.isSearching)
    }

    func testSelectionBoxReplacesSetAndCardinalityFollows() {
        let f = makeFixture()
        f.store.setCanvasSelection(f.items[0])

        f.store.replaceCanvasSelection([f.items[1], f.items[2]])
        XCTAssertEqual(f.store.selectedItemIDs, [f.items[1], f.items[2]])
        XCTAssertTrue(f.store.isMultiSelecting)

        f.store.replaceCanvasSelection([f.items[1]])
        XCTAssertEqual(f.store.selectedItemID, f.items[1], "a box touching one tile is a normal singleton")

        f.store.replaceCanvasSelection([])
        XCTAssertTrue(f.store.selectedItemIDs.isEmpty)
    }

    func testIngestSelectsLandedItems() {
        let f = makeFixture()
        f.store.setCanvasSelection(f.items[0])
        let first = LauncherItem(
            kind: .url,
            urlString: "https://example.com/new-a",
            displayName: "New A",
            position: .zero,
            gridColumn: 3
        )
        let second = LauncherItem(
            kind: .url,
            urlString: "https://example.com/new-b",
            displayName: "New B",
            position: .zero,
            gridColumn: 4
        )
        f.store.addItemFromFinder(first)
        f.store.addItemFromFinder(second)
        f.store.selectIngestedItems([first.id, second.id])
        XCTAssertEqual(f.store.selectedItemIDs, [first.id, second.id])
        XCTAssertTrue(f.store.isMultiSelecting)
    }

    func testReselectingOpenCollectionKeepsSelectionButEndsSearch() {
        let f = makeFixture()
        f.store.setCanvasSelection(f.items[0])
        f.store.appendTypedCharacter("i")

        f.store.selectCollection(f.open)
        XCTAssertEqual(f.store.selectedItemIDs, [f.items[0]])
        XCTAssertFalse(f.store.isSearching)
    }

    func testDeletingOpenCollectionClearsSelection() {
        let f = makeFixture()
        f.store.setCanvasSelection(f.items[0])

        f.store.deleteCollection(f.open)
        XCTAssertEqual(f.store.selectedCollection?.id, f.other)
        XCTAssertTrue(f.store.selectedItemIDs.isEmpty)
    }

    func testDeletingAnotherCollectionKeepsSelection() {
        let f = makeFixture()
        f.store.setCanvasSelection(f.items[0])

        f.store.deleteCollection(f.other)
        XCTAssertEqual(f.store.selectedItemIDs, [f.items[0]])
    }

    func testRemovingItemsDropsOnlyThemFromSelection() {
        let f = makeFixture()
        f.store.toggleItemSelection(f.items[0])
        f.store.toggleItemSelection(f.items[1])

        f.store.removeItems([f.items[0]])
        XCTAssertEqual(f.store.selectedItemIDs, [f.items[1]])
    }

    func testHideKeepsSelectionIncludingMultiAndClearsSearch() {
        let f = makeFixture()
        f.store.showMainWindow()
        f.store.setCanvasSelection(f.items[0])
        f.store.appendTypedCharacter("i")
        f.store.hideMainWindow()
        XCTAssertEqual(f.store.selectedItemIDs, [f.items[0]])
        XCTAssertFalse(f.store.isSearching)

        f.store.showMainWindow()
        f.store.toggleItemSelection(f.items[1])
        XCTAssertTrue(f.store.isMultiSelecting)
        f.store.hideMainWindow()
        XCTAssertEqual(f.store.selectedItemIDs, [f.items[0], f.items[1]])
        f.store.showMainWindow()
        XCTAssertEqual(f.store.selectedItemIDs, [f.items[0], f.items[1]])
        XCTAssertTrue(f.store.isMultiSelecting)
    }

    func testAlreadyVisibleShowMainWindowKeepsSearch() {
        let f = makeFixture()
        f.store.showMainWindow()
        f.store.appendTypedCharacter("i")
        XCTAssertTrue(f.store.isSearching)

        f.store.showMainWindow()
        XCTAssertTrue(f.store.isSearching)
        XCTAssertTrue(f.store.isMainWindowVisible)
    }

    func testHidePreservesLoadFailureAlert() throws {
        let stateURL = tempDir.appendingPathComponent("unreadable-state.json")
        try Data("not json".utf8).write(to: stateURL)
        let store = AppStore(persister: StatePersister(fileURL: stateURL))
        guard case .loadFailure = store.mainWindowAlert else {
            return XCTFail("expected loadFailure, got \(String(describing: store.mainWindowAlert))")
        }

        store.hideMainWindow()
        guard case .loadFailure = store.mainWindowAlert else {
            return XCTFail("hide must keep the load-failure alert")
        }
        XCTAssertFalse(store.isMainWindowVisible)
    }

    func testInternalDropWritesNothingWhileBlockingUI() throws {
        let f = makeFixture()
        let before = cells(f)
        let revision = f.store.stateRevision
        f.store.reportIngestFailure("busy")

        f.store.finalizeItemPlacement(f.items[0], at: try dropOrigin(f, column: 0, row: 1), canvasSize: canvas)
        XCTAssertFalse(f.store.copyItems([f.items[0]], toCollection: f.other))
        XCTAssertEqual(cells(f), before)
        XCTAssertEqual(f.store.stateRevision, revision)
        XCTAssertEqual(f.store.selectedCollection?.id, f.open)
    }

    func testOpeningSettingsEndsSearchAndClearsSelection() {
        let f = makeFixture()
        f.store.setCanvasSelection(f.items[0])
        f.store.appendTypedCharacter("i")

        f.store.requestSettings()
        XCTAssertTrue(f.store.selectedItemIDs.isEmpty)
        XCTAssertFalse(f.store.isSearching)
    }

    func testArrowSeedsTopLeftWhenNothingIsSelected() {
        let f = makeFixture(items: { Self.arrowGrid() })
        XCTAssertTrue(f.store.moveCanvasSelection(.right))
        XCTAssertEqual(f.store.selectedItemID, f.items[0], "unset selection seeds top-left; the arrow does not also step")
    }

    func testArrowRightWalksOccupiedCellsThenWrapsLikeACaret() {
        let f = makeFixture(items: { Self.arrowGrid() })
        // Row 0: A(0) C(2). Row 2: B(1) D(3). Gap column and empty row 1.
        f.store.setCanvasSelection(f.items[0]) // A
        XCTAssertTrue(f.store.moveCanvasSelection(.right))
        XCTAssertEqual(f.store.selectedItemID, f.items[1], "C — next occupied cell on the row, gap skipped")

        XCTAssertTrue(f.store.moveCanvasSelection(.right))
        XCTAssertEqual(f.store.selectedItemID, f.items[2], "end of row wraps to B, first tile on later rows")

        XCTAssertTrue(f.store.moveCanvasSelection(.right))
        XCTAssertEqual(f.store.selectedItemID, f.items[3], "D")

        XCTAssertFalse(f.store.moveCanvasSelection(.right), "last tile: nowhere further right")
        XCTAssertEqual(f.store.selectedItemID, f.items[3])
    }

    func testArrowLeftWalksOccupiedCellsThenWrapsLikeACaret() {
        let f = makeFixture(items: { Self.arrowGrid() })
        f.store.setCanvasSelection(f.items[2]) // B, first on row 2
        XCTAssertTrue(f.store.moveCanvasSelection(.left))
        XCTAssertEqual(f.store.selectedItemID, f.items[1], "start of row wraps to C, last tile on earlier rows")

        XCTAssertTrue(f.store.moveCanvasSelection(.left))
        XCTAssertEqual(f.store.selectedItemID, f.items[0], "A")

        XCTAssertFalse(f.store.moveCanvasSelection(.left), "first tile: nowhere further left")
        XCTAssertEqual(f.store.selectedItemID, f.items[0])
    }

    func testArrowVerticalPicksNearestColumnOnTheNearestOccupiedRow() {
        let f = makeFixture(items: { Self.arrowGrid() })
        // A(0,0) C(2,0) / empty row / B(1,2) D(3,2)
        f.store.setCanvasSelection(f.items[0]) // A
        XCTAssertTrue(f.store.moveCanvasSelection(.down))
        XCTAssertEqual(f.store.selectedItemID, f.items[2], "A → B, nearest column on the next occupied row")

        f.store.setCanvasSelection(f.items[2]) // B at (1,2); A and C are equally far above
        XCTAssertTrue(f.store.moveCanvasSelection(.up))
        XCTAssertEqual(f.store.selectedItemID, f.items[0], "equal column distance: up prefers left")

        f.store.setCanvasSelection(f.items[1]) // C at (2,0); B and D are equally far below
        XCTAssertTrue(f.store.moveCanvasSelection(.down))
        XCTAssertEqual(f.store.selectedItemID, f.items[3], "equal column distance: down prefers right")

        f.store.setCanvasSelection(f.items[3]) // D
        XCTAssertTrue(f.store.moveCanvasSelection(.up))
        XCTAssertEqual(f.store.selectedItemID, f.items[1], "D → C, nearest column above")

        f.store.setCanvasSelection(f.items[0])
        XCTAssertFalse(f.store.moveCanvasSelection(.up), "top row: nowhere further up")
        XCTAssertEqual(f.store.selectedItemID, f.items[0])

        f.store.setCanvasSelection(f.items[3])
        XCTAssertFalse(f.store.moveCanvasSelection(.down), "bottom row: nowhere further down")
        XCTAssertEqual(f.store.selectedItemID, f.items[3])
    }

    func testArrowVerticalPrefersSameColumnOnTheNearestRowAndSkipsEmptyRows() {
        let stacked = makeFixture(items: {
            [
                Self.link("Top", column: 1, row: 0),
                Self.link("Side", column: 2, row: 1),
                Self.link("Bottom", column: 1, row: 2),
            ]
        })
        stacked.store.setCanvasSelection(stacked.items[0])
        XCTAssertTrue(stacked.store.moveCanvasSelection(.down))
        XCTAssertEqual(stacked.store.selectedItemID, stacked.items[1], "Side is on the nearest occupied row")
        XCTAssertTrue(stacked.store.moveCanvasSelection(.down))
        XCTAssertEqual(stacked.store.selectedItemID, stacked.items[2], "Bottom is the only tile on the next row")
        XCTAssertTrue(stacked.store.moveCanvasSelection(.up))
        XCTAssertEqual(stacked.store.selectedItemID, stacked.items[1])

        let skip = makeFixture(items: {
            [
                Self.link("Top", column: 1, row: 0),
                Self.link("Far", column: 4, row: 2),
                Self.link("Near", column: 1, row: 2),
            ]
        })
        skip.store.setCanvasSelection(skip.items[0])
        XCTAssertTrue(skip.store.moveCanvasSelection(.down))
        XCTAssertEqual(skip.store.selectedItemID, skip.items[2], "skips empty row 1; same column wins on row 2")
        XCTAssertTrue(skip.store.moveCanvasSelection(.up))
        XCTAssertEqual(skip.store.selectedItemID, skip.items[0])
    }

    func testArrowCollapsesMultiSelectionWithoutStepping() {
        let f = makeFixture(items: { Self.arrowGrid() })
        f.store.replaceCanvasSelection([f.items[1], f.items[3]])
        XCTAssertTrue(f.store.moveCanvasSelection(.right))
        XCTAssertEqual(f.store.selectedItemIDs, [f.items[1]], "C is top-left of the multi set")
    }

    func testNameListArrowsWalkReadingOrder() {
        let f = makeFixture(items: { Self.arrowGrid() })
        f.store.setCanvasViewMode(.names)
        XCTAssertTrue(f.store.moveCanvasSelection(.down))
        XCTAssertEqual(f.store.selectedItemID, f.items[0], "unset selection seeds the first reading-order item")

        XCTAssertTrue(f.store.moveCanvasSelection(.right))
        XCTAssertEqual(f.store.selectedItemID, f.items[1], "C follows A")

        XCTAssertTrue(f.store.moveCanvasSelection(.down))
        XCTAssertEqual(f.store.selectedItemID, f.items[2], "B follows C across the empty row")

        XCTAssertTrue(f.store.moveCanvasSelection(.left))
        XCTAssertEqual(f.store.selectedItemID, f.items[1], "left walks back in reading order")

        f.store.setCanvasSelection(f.items[0])
        XCTAssertFalse(f.store.moveCanvasSelection(.up), "first item: nowhere further up")
    }

    func testNameListArrowsCollapseMultiToFirstReadingOrderItem() {
        let f = makeFixture(items: { Self.arrowGrid() })
        f.store.setCanvasViewMode(.names)
        f.store.replaceCanvasSelection([f.items[1], f.items[3]])
        XCTAssertTrue(f.store.moveCanvasSelection(.down))
        XCTAssertEqual(f.store.selectedItemIDs, [f.items[1]], "C is first in reading order")
    }

    func testHideKeepsNameListMode() {
        let f = makeFixture()
        f.store.showMainWindow()
        f.store.setCanvasViewMode(.names)
        f.store.hideMainWindow()
        XCTAssertEqual(f.store.canvasViewMode, .names)
        f.store.showMainWindow()
        XCTAssertEqual(f.store.canvasViewMode, .names)
    }

    func testNameListModeIsNotPersisted() {
        let url = tempDir.appendingPathComponent("state.json")
        let store = AppStore(persister: StatePersister(fileURL: url))
        store.setCanvasViewMode(.names)
        XCTAssertTrue(store.flushPendingSave())
        let reloaded = AppStore(persister: StatePersister(fileURL: url))
        XCTAssertEqual(reloaded.canvasViewMode, .grid)
    }

    func testPasteFromNameListSwitchesToGrid() {
        let f = makeFixture()
        f.store.setCanvasViewMode(.names)
        f.store.requestPaste()
        XCTAssertEqual(f.store.canvasViewMode, .grid)
        XCTAssertEqual(f.store.pendingGridAction, .paste)
    }

    func testNameListQuickLookArrowsWalkReadingOrder() throws {
        let f = makeFixture(items: { Self.arrowGrid() })
        f.store.setCanvasViewMode(.names)
        f.store.setCanvasSelection(f.items[0])
        f.store.showQuickLook(for: try item(f, 0))
        XCTAssertTrue(QuickLookPreview.shared.isSessionActive)

        XCTAssertTrue(f.store.moveQuickLookSelection(.down))
        XCTAssertEqual(f.store.selectedItemID, f.items[1], "down walks to the next reading-order row, not the grid neighbor below")
        XCTAssertEqual(f.store.quickLookPreviewItemID, f.items[1])

        XCTAssertTrue(f.store.moveQuickLookSelection(.right))
        XCTAssertEqual(f.store.selectedItemID, f.items[2], "right is also next in reading order")

        XCTAssertTrue(f.store.moveQuickLookSelection(.up))
        XCTAssertEqual(f.store.selectedItemID, f.items[1], "up walks back in reading order")

        XCTAssertTrue(f.store.moveQuickLookSelection(.left))
        XCTAssertEqual(f.store.selectedItemID, f.items[0])
        XCTAssertTrue(QuickLookPreview.shared.isSessionActive)
    }

    func testQuickLookArrowsMoveSelectionAndKeepTheSession() throws {
        let f = makeFixture()
        let first = try item(f, 0)
        f.store.setCanvasSelection(first.id)
        f.store.showQuickLook(for: first)
        XCTAssertTrue(QuickLookPreview.shared.isSessionActive)
        XCTAssertEqual(f.store.quickLookPreviewItemID, first.id)

        XCTAssertTrue(f.store.moveQuickLookSelection(.right))
        XCTAssertEqual(f.store.selectedItemID, f.items[1])
        XCTAssertEqual(f.store.quickLookPreviewItemID, f.items[1])
        XCTAssertTrue(QuickLookPreview.shared.isSessionActive, "arrow must not dismiss Quick Look")

        XCTAssertFalse(f.store.moveQuickLookSelection(.down), "no neighbor below a single row")
        XCTAssertEqual(f.store.selectedItemID, f.items[1])
        XCTAssertTrue(QuickLookPreview.shared.isSessionActive)
    }

    func testContextQuickLookArrowsNavigateFromThePreviewedTile() throws {
        let f = makeFixture()
        f.store.setCanvasSelection(f.items[0])
        let previewed = try item(f, 2)
        f.store.showQuickLook(for: previewed)
        XCTAssertEqual(f.store.selectedItemID, f.items[0], "context Quick Look leaves canvas selection")
        XCTAssertEqual(f.store.quickLookPreviewItemID, previewed.id)

        XCTAssertTrue(f.store.moveQuickLookSelection(.left))
        XCTAssertEqual(f.store.selectedItemID, f.items[1], "left from the previewed last tile, not from the canvas selection")
        XCTAssertEqual(f.store.quickLookPreviewItemID, f.items[1])
    }

    func testQuickLookArrowSkipsUnpreviewableNeighbor() throws {
        let missing = LauncherItem(
            kind: .file,
            urlString: tempDir.appendingPathComponent("gone.txt").path,
            displayName: "Gone",
            position: .zero,
            gridColumn: 1
        )
        let first = Self.link("Here", column: 0, row: 0)
        let third = Self.link("Next", column: 2, row: 0)
        let f = makeFixture(items: { [first, missing, third] })
        f.store.setCanvasSelection(first.id)
        f.store.showQuickLook(for: first)

        XCTAssertTrue(f.store.moveQuickLookSelection(.right))
        XCTAssertEqual(f.store.selectedItemID, third.id)
        XCTAssertEqual(f.store.quickLookPreviewItemID, third.id)
        XCTAssertTrue(QuickLookPreview.shared.isSessionActive)

        XCTAssertTrue(f.store.moveQuickLookSelection(.left))
        XCTAssertEqual(f.store.selectedItemID, first.id)
        XCTAssertEqual(f.store.quickLookPreviewItemID, first.id)
    }

    func testQuickLookArrowDownSkipsUnpreviewableRow() throws {
        let first = Self.link("Top", column: 0, row: 0)
        let missing = LauncherItem(
            kind: .file,
            urlString: tempDir.appendingPathComponent("gone.txt").path,
            displayName: "Gone",
            position: .zero,
            gridColumn: 0,
            gridRow: 1
        )
        let below = Self.link("Bottom", column: 0, row: 2)
        let f = makeFixture(items: { [first, missing, below] })
        f.store.setCanvasSelection(first.id)
        f.store.showQuickLook(for: first)

        XCTAssertTrue(f.store.moveQuickLookSelection(.down))
        XCTAssertEqual(f.store.selectedItemID, below.id, "grid Down skips a missing tile on the next row")
        XCTAssertEqual(f.store.quickLookPreviewItemID, below.id)
        XCTAssertTrue(QuickLookPreview.shared.isSessionActive)
    }

    func testNameListQuickLookArrowSkipsUnpreviewableNeighbor() throws {
        let missing = LauncherItem(
            kind: .file,
            urlString: tempDir.appendingPathComponent("gone.txt").path,
            displayName: "Gone",
            position: .zero,
            gridColumn: 1
        )
        let first = Self.link("Here", column: 0, row: 0)
        let third = Self.link("Next", column: 2, row: 0)
        let f = makeFixture(items: { [first, missing, third] })
        f.store.setCanvasViewMode(.names)
        f.store.setCanvasSelection(first.id)
        f.store.showQuickLook(for: first)

        XCTAssertTrue(f.store.moveQuickLookSelection(.down))
        XCTAssertEqual(f.store.selectedItemID, third.id, "names Down skips the missing row")
        XCTAssertEqual(f.store.quickLookPreviewItemID, third.id)

        XCTAssertTrue(f.store.moveQuickLookSelection(.up))
        XCTAssertEqual(f.store.selectedItemID, first.id)
        XCTAssertEqual(f.store.quickLookPreviewItemID, first.id)
        XCTAssertTrue(QuickLookPreview.shared.isSessionActive)
    }

    func testQuickLookArrowStaysWhenNoPreviewableNeighborRemains() throws {
        let missing = LauncherItem(
            kind: .file,
            urlString: tempDir.appendingPathComponent("gone.txt").path,
            displayName: "Gone",
            position: .zero,
            gridColumn: 1
        )
        let present = Self.link("Here", column: 0, row: 0)
        let f = makeFixture(items: { [present, missing] })
        f.store.setCanvasSelection(present.id)
        f.store.showQuickLook(for: present)

        XCTAssertFalse(f.store.moveQuickLookSelection(.right))
        XCTAssertEqual(f.store.selectedItemID, present.id)
        XCTAssertEqual(f.store.quickLookPreviewItemID, present.id)
        XCTAssertTrue(QuickLookPreview.shared.isSessionActive)
    }

    // MARK: - Option-copy to another collection

    func testCopyItemsClonesIconsAndManagedPastes() throws {
        let png = Data([0x89, 0x50, 0x4E, 0x47])
        let f = try makeFixture { try makeIconAndPasteItems(png: png) }
        let (iconItem, pasteItem) = (try item(f, 0), try item(f, 1))

        f.store.copyItems([iconItem.id, pasteItem.id], toCollection: f.other)

        let copies = try XCTUnwrap(f.store.state.collections.first { $0.id == f.other }?.items)
        addTeardownBlock { self.discardSidecars(of: copies) }
        XCTAssertEqual(copies.count, 2)
        XCTAssertTrue(Set(copies.map(\.id)).isDisjoint(with: [iconItem.id, pasteItem.id]))
        let iconCopy = try XCTUnwrap(copies.first { $0.displayName == iconItem.displayName })
        XCTAssertEqual(ItemIconStore.load(itemID: iconCopy.id), png)
        let pasteCopy = try XCTUnwrap(copies.first { $0.displayName == pasteItem.displayName })
        let copiedFile = try XCTUnwrap(ItemURLResolver.resolve(pasteCopy))
        XCTAssertTrue(PastedImageStore.isManaged(copiedFile))
        XCTAssertNotEqual(copiedFile.standardizedFileURL, ItemURLResolver.resolve(pasteItem)?.standardizedFileURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: copiedFile.path))
    }

    func testCopyItemsChangesNothingWhenAPasteCloneFails() throws {
        let f = try makeFixture { try makeIconAndPasteItems(png: Data([0x89, 0x50, 0x4E, 0x47])) }
        let (iconItem, pasteItem) = (try item(f, 0), try item(f, 1))
        let iconsBefore = try sidecarNames("icons")
        let pastesBefore = try sidecarNames("pasted-images")

        let pastes = AppIdentity.applicationSupportDirectory.appendingPathComponent("pasted-images").path
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: pastes)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: pastes) }

        XCTAssertFalse(f.store.copyItems([iconItem.id, pasteItem.id], toCollection: f.other))

        XCTAssertEqual(f.store.state.collections.first { $0.id == f.other }?.items, [])
        XCTAssertEqual(f.store.selectedCollection?.id, f.open)
        XCTAssertEqual(try sidecarNames("icons"), iconsBefore, "the first clone's icon sidecar is rolled back")
        XCTAssertEqual(try sidecarNames("pasted-images"), pastesBefore)
    }

    // MARK: - Multi-item canvas drop

    private let canvas = CGSize(width: 800, height: 600)

    private func dropOrigin(_ f: Fixture, column: Int, row: Int) throws -> CGPoint {
        let items = try XCTUnwrap(f.store.state.collections.first { $0.id == f.open }?.items)
        return SnapToGrid.testOrigin(
            iconCenteredIn: .init(column: column, row: row),
            items: items,
            settings: f.store.state.settings
        )
    }

    private func cells(_ f: Fixture) -> [UUID: SnapToGrid.Cell] {
        let items = f.store.state.collections.first { $0.id == f.open }?.items ?? []
        return Dictionary(uniqueKeysWithValues: items.map { ($0.id, SnapToGrid.cell(of: $0)) })
    }

    func testGroupCanvasMoveKeepsShapeAndSelection() throws {
        let f = makeFixture()
        f.store.toggleItemSelection(f.items[0])
        f.store.toggleItemSelection(f.items[1])
        let moved: Set<UUID> = [f.items[0], f.items[1]]

        XCTAssertTrue(f.store.finalizeItemsPlacement(
            moved, primaryID: f.items[0], at: try dropOrigin(f, column: 0, row: 1), canvasSize: canvas
        ))
        XCTAssertEqual(cells(f), [
            f.items[0]: .init(column: 0, row: 1),
            f.items[1]: .init(column: 1, row: 1),
            f.items[2]: .init(column: 2, row: 0),
        ])
        XCTAssertEqual(f.store.selectedItemIDs, moved)
    }

    func testGroupCanvasDropOnOwnCellsWritesNothing() throws {
        let f = makeFixture()
        let before = cells(f)
        let revision = f.store.stateRevision
        XCTAssertFalse(f.store.finalizeItemsPlacement(
            [f.items[0], f.items[1]], primaryID: f.items[1], at: try dropOrigin(f, column: 1, row: 0), canvasSize: canvas
        ))
        XCTAssertFalse(f.store.copyItems(
            [f.items[0], f.items[1]], primaryID: f.items[1], toPoint: try dropOrigin(f, column: 1, row: 0), canvasSize: canvas
        ))
        XCTAssertEqual(cells(f), before)
        XCTAssertEqual(f.store.stateRevision, revision)
    }

    func testGroupCanvasCopyClonesAtDropAndKeepsOriginals() throws {
        let png = Data([0x89, 0x50, 0x4E, 0x47])
        let f = try makeFixture { try makeIconAndPasteItems(png: png) }
        let (iconItem, pasteItem) = (try item(f, 0), try item(f, 1))

        XCTAssertTrue(f.store.copyItems(
            [iconItem.id, pasteItem.id], primaryID: iconItem.id,
            toPoint: try dropOrigin(f, column: 0, row: 1), canvasSize: canvas
        ))

        let items = try XCTUnwrap(f.store.state.collections.first { $0.id == f.open }?.items)
        let copies = items.filter { ![iconItem.id, pasteItem.id].contains($0.id) }
        addTeardownBlock { self.discardSidecars(of: copies) }
        XCTAssertEqual(items.count, 4)
        XCTAssertEqual(cells(f)[iconItem.id], .init(column: 0, row: 0))
        XCTAssertEqual(cells(f)[pasteItem.id], .init(column: 1, row: 0))
        let iconCopy = try XCTUnwrap(copies.first { $0.displayName == iconItem.displayName })
        let pasteCopy = try XCTUnwrap(copies.first { $0.displayName == pasteItem.displayName })
        XCTAssertEqual(SnapToGrid.cell(of: iconCopy), .init(column: 0, row: 1))
        XCTAssertEqual(SnapToGrid.cell(of: pasteCopy), .init(column: 1, row: 1))
        XCTAssertEqual(ItemIconStore.load(itemID: iconCopy.id), png)
        let copiedFile = try XCTUnwrap(ItemURLResolver.resolve(pasteCopy))
        XCTAssertTrue(PastedImageStore.isManaged(copiedFile))
        XCTAssertNotEqual(copiedFile.standardizedFileURL, ItemURLResolver.resolve(pasteItem)?.standardizedFileURL)
    }

    func testGroupCanvasCopyChangesNothingWhenAPasteCloneFails() throws {
        let f = try makeFixture { try makeIconAndPasteItems(png: Data([0x89, 0x50, 0x4E, 0x47])) }
        let (iconItem, pasteItem) = (try item(f, 0), try item(f, 1))
        let before = cells(f)
        let iconsBefore = try sidecarNames("icons")
        let pastesBefore = try sidecarNames("pasted-images")

        let pastes = AppIdentity.applicationSupportDirectory.appendingPathComponent("pasted-images").path
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: pastes)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: pastes) }

        XCTAssertFalse(f.store.copyItems(
            [iconItem.id, pasteItem.id], primaryID: iconItem.id,
            toPoint: try dropOrigin(f, column: 0, row: 1), canvasSize: canvas
        ))
        XCTAssertEqual(cells(f), before)
        XCTAssertEqual(try sidecarNames("icons"), iconsBefore, "the first clone's icon sidecar is rolled back")
        XCTAssertEqual(try sidecarNames("pasted-images"), pastesBefore)
    }

    // MARK: - Locate / managed paste / ingest cell

    func testRelinkCopiesAnOwnedManagedPaste() throws {
        let png = Data([0x89, 0x50, 0x4E, 0x47])
        let f = try makeFixture { try makeIconAndPasteItems(png: png) }
        let pasteItem = try item(f, 1)
        let owned = try XCTUnwrap(ItemURLResolver.resolve(pasteItem))
        let missing = LauncherItem(
            kind: .file,
            urlString: tempDir.appendingPathComponent("gone-\(UUID().uuidString).png").absoluteString,
            displayName: "Missing",
            position: .zero,
            gridColumn: 2
        )
        f.store.mutate { state in
            guard let ci = state.collections.firstIndex(where: { $0.id == f.open }) else { return }
            state.collections[ci].items.append(missing)
        }

        f.store.relinkItem(missing.id, to: owned)

        let relinked = try XCTUnwrap(f.store.findItem(missing.id))
        addTeardownBlock { self.discardSidecars(of: [relinked]) }
        let copy = try XCTUnwrap(ItemURLResolver.resolve(relinked))
        XCTAssertTrue(PastedImageStore.isManaged(copy))
        XCTAssertNotEqual(copy.standardizedFileURL, owned.standardizedFileURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: owned.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: copy.path))
        XCTAssertEqual(relinked.displayName, "Missing")
        XCTAssertEqual(relinked.gridColumn, 2)
    }

    func testRelinkCloneFailureLeavesOriginalTileUnchanged() throws {
        let png = Data([0x89, 0x50, 0x4E, 0x47])
        let f = try makeFixture { try makeIconAndPasteItems(png: png) }
        let pasteItem = try item(f, 1)
        let owned = try XCTUnwrap(ItemURLResolver.resolve(pasteItem))
        let missingURL = tempDir.appendingPathComponent("gone-\(UUID().uuidString).png")
        let missing = LauncherItem(
            kind: .file,
            urlString: missingURL.absoluteString,
            displayName: "Missing",
            position: .zero,
            gridColumn: 2
        )
        f.store.mutate { state in
            guard let ci = state.collections.firstIndex(where: { $0.id == f.open }) else { return }
            state.collections[ci].items.append(missing)
        }
        let pastesBefore = try sidecarNames("pasted-images")
        let pastes = AppIdentity.applicationSupportDirectory.appendingPathComponent("pasted-images").path
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: pastes)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: pastes) }

        f.store.relinkItem(missing.id, to: owned)

        let unchanged = try XCTUnwrap(f.store.findItem(missing.id))
        XCTAssertEqual(unchanged.urlString, missingURL.absoluteString)
        XCTAssertEqual(try sidecarNames("pasted-images"), pastesBefore)
        XCTAssertTrue(FileManager.default.fileExists(atPath: owned.path))
    }

    func testRelinkRefusesPasteDirectory() throws {
        let f = makeFixture()
        let folder = LauncherItem(
            kind: .folder,
            urlString: tempDir.appendingPathComponent("gone-folder").absoluteString,
            displayName: "Folder",
            position: .zero,
            gridColumn: 0
        )
        f.store.mutate { state in
            guard let ci = state.collections.firstIndex(where: { $0.id == f.open }) else { return }
            state.collections[ci].items = [folder]
        }
        let pastes = AppIdentity.applicationSupportDirectory.appendingPathComponent("pasted-images", isDirectory: true)
        try FileManager.default.createDirectory(at: pastes, withIntermediateDirectories: true)

        f.store.relinkItem(folder.id, to: pastes)

        XCTAssertEqual(f.store.findItem(folder.id)?.urlString, folder.urlString)
    }

    func testRemoveDoesNotRecyclePasteDirectory() throws {
        let pastes = AppIdentity.applicationSupportDirectory.appendingPathComponent("pasted-images", isDirectory: true)
        try FileManager.default.createDirectory(at: pastes, withIntermediateDirectories: true)
        let marker = pastes.appendingPathComponent("keep-\(UUID().uuidString).png")
        try Data([0x89]).write(to: marker)
        addTeardownBlock { try? FileManager.default.removeItem(at: marker) }

        let folder = LauncherItem(
            kind: .folder,
            bookmarkData: MinimalBookmark.data(for: pastes),
            urlString: pastes.absoluteString,
            displayName: "pasted-images",
            position: .zero
        )
        let f = makeFixture { [folder] }
        f.store.removeItems([folder.id])

        XCTAssertTrue(FileManager.default.fileExists(atPath: pastes.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: marker.path))
    }

    func testRelinkClearsMediaPoster() throws {
        let png = Data([0x89, 0x50, 0x4E, 0x47])
        let posterItem = LauncherItem(
            kind: .file,
            urlString: tempDir.appendingPathComponent("old.png").absoluteString,
            displayName: "Shot",
            position: .zero,
            iconPNGData: png
        )
        XCTAssertTrue(ItemIconStore.save(itemID: posterItem.id, pngData: png))
        addTeardownBlock { ItemIconStore.remove(itemIDs: [posterItem.id]) }
        let replacement = tempDir.appendingPathComponent("notes.txt")
        try "hi".write(to: replacement, atomically: true, encoding: .utf8)
        let f = makeFixture { [posterItem] }

        f.store.relinkItem(posterItem.id, to: replacement)

        let relinked = try XCTUnwrap(f.store.findItem(posterItem.id))
        XCTAssertNil(relinked.iconPNGData)
        XCTAssertNil(ItemIconStore.load(itemID: posterItem.id))
        XCTAssertEqual(relinked.displayName, "Shot")
        XCTAssertEqual(ItemURLResolver.resolve(relinked)?.standardizedFileURL, replacement.standardizedFileURL)
    }

    func testRemoveRecyclesManagedURLStringWhenBookmarkIsInTrash() throws {
        let png = Data([0x89, 0x50, 0x4E, 0x47])
        let owned = try XCTUnwrap(PastedImageStore.savePNG(png))
        addTeardownBlock { try? FileManager.default.removeItem(at: owned) }
        let trash = tempDir.appendingPathComponent(".Trash", isDirectory: true)
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        let trashed = trash.appendingPathComponent("Pasted.png")
        try png.write(to: trashed)
        let item = LauncherItem(
            kind: .file,
            bookmarkData: MinimalBookmark.data(for: trashed),
            urlString: owned.absoluteString,
            displayName: "Pasted",
            position: .zero
        )
        let f = makeFixture { [item] }
        XCTAssertEqual(
            f.store.managedPasteURLs(of: try XCTUnwrap(f.store.findItem(item.id))).map {
                $0.resolvingSymlinksInPath().standardizedFileURL.path
            },
            [owned.resolvingSymlinksInPath().standardizedFileURL.path]
        )
        XCTAssertTrue(PastedImageStore.isManaged(owned))
    }

    func testAddItemFromFinderHonorsPrecomputedCellAtSmallEmptyRowFactor() throws {
        for factor in [0.1, 0.3] {
            let f = makeFixture()
            f.store.updateSettings { $0.emptyRowHeightFactor = factor }
            let canvas = storeCanvasSize(f)
            var occupied = f.store.visibleItems
            var guardCount = 0
            while SnapToGrid.nextFreePlacement(
                items: occupied,
                settings: f.store.state.settings,
                canvasSize: canvas
            ).cell.row == 0 {
                guardCount += 1
                XCTAssertLessThan(guardCount, 40)
                let filler = LauncherItem(
                    kind: .url,
                    urlString: "https://example.com/\(occupied.count)",
                    displayName: "Fill \(occupied.count)",
                    position: .zero,
                    gridColumn: occupied.count,
                    gridRow: 0
                )
                occupied.append(filler)
                f.store.mutate { state in
                    guard let ci = state.collections.firstIndex(where: { $0.id == f.open }) else { return }
                    state.collections[ci].items = occupied
                }
            }
            let placement = SnapToGrid.nextFreePlacement(
                items: f.store.visibleItems,
                settings: f.store.state.settings,
                canvasSize: canvas
            )
            XCTAssertGreaterThan(placement.cell.row, 0, "factor \(factor) should wrap onto an empty row")
            let file = tempDir.appendingPathComponent("paste-\(factor)-\(UUID().uuidString).txt")
            try "x".write(to: file, atomically: true, encoding: .utf8)
            var incoming = try XCTUnwrap(LauncherItemFactory.makeItem(from: file, at: placement.point))
            incoming.gridColumn = placement.cell.column
            incoming.gridRow = placement.cell.row
            f.store.addItemFromFinder(incoming, landing: placement.cell)
            let landed = try XCTUnwrap(f.store.findItem(incoming.id))
            XCTAssertEqual(SnapToGrid.cell(of: landed), placement.cell, "factor \(factor)")
        }
    }

    func testCrossCollectionCopyUsesLiveCappedCanvas() throws {
        let f = makeFixture()
        f.store.updateSettings {
            $0.windowWidth = 1_200
            $0.windowHeight = 800
        }
        let live = CGSize(width: 640, height: 380)
        f.store.noteLiveWindowContentSize(live)
        let liveCanvas = canvasSize(window: live, settings: f.store.state.settings)
        let savedCanvas = canvasSize(
            window: CGSize(width: 1_200, height: 800),
            settings: f.store.state.settings
        )
        let liveBounds = SnapToGrid.placementGridBounds(
            canvasSize: liveCanvas,
            settings: f.store.state.settings
        )
        let savedBounds = SnapToGrid.placementGridBounds(
            canvasSize: savedCanvas,
            settings: f.store.state.settings
        )
        XCTAssertGreaterThan(savedBounds.column, liveBounds.column)

        var destItems: [LauncherItem] = []
        for column in 0...liveBounds.column {
            destItems.append(
                LauncherItem(
                    kind: .url,
                    urlString: "https://example.com/dest-\(column)",
                    displayName: "Dest \(column)",
                    position: .zero,
                    gridColumn: column,
                    gridRow: 0
                )
            )
        }
        let savedFree = SnapToGrid.nextFreePlacement(
            items: destItems,
            settings: f.store.state.settings,
            canvasSize: savedCanvas
        )
        XCTAssertEqual(savedFree.cell.row, 0)
        XCTAssertGreaterThan(savedFree.cell.column, liveBounds.column)

        f.store.mutate { state in
            guard let ci = state.collections.firstIndex(where: { $0.id == f.other }) else { return }
            state.collections[ci].items = destItems
        }

        XCTAssertTrue(f.store.copyItems([f.items[0]], toCollection: f.other))
        let copied = try XCTUnwrap(
            f.store.state.collections.first { $0.id == f.other }?.items.first { $0.displayName == "Item 0" }
        )
        XCTAssertEqual(SnapToGrid.cell(of: copied), .init(column: 0, row: 1))
        XCTAssertEqual(f.store.state.settings.windowWidth, 1_200, "the show cap is not saved")
    }

    func testFinderDropUsesLiveCappedCanvasHeight() throws {
        let f = makeFixture()
        f.store.updateSettings {
            $0.windowWidth = 1_200
            $0.windowHeight = 900
        }
        let live = CGSize(width: 640, height: 380)
        f.store.noteLiveWindowContentSize(live)
        let liveCanvas = canvasSize(window: live, settings: f.store.state.settings)
        let liveBounds = SnapToGrid.gridBounds(canvasSize: liveCanvas, settings: f.store.state.settings)
        let savedBounds = SnapToGrid.gridBounds(
            canvasSize: canvasSize(
                window: CGSize(width: 1_200, height: 900),
                settings: f.store.state.settings
            ),
            settings: f.store.state.settings
        )
        XCTAssertGreaterThan(savedBounds.row, liveBounds.row)

        let file = tempDir.appendingPathComponent("drop-\(UUID().uuidString).txt")
        try "x".write(to: file, atomically: true, encoding: .utf8)
        let drop = CGPoint(x: SnapToGrid.origin.x, y: liveCanvas.height - 1)
        let liveLanding = SnapToGrid.cell(
            for: drop,
            items: f.store.visibleItems,
            settings: f.store.state.settings,
            bounds: liveBounds
        )
        let savedLanding = SnapToGrid.cell(
            for: drop,
            items: f.store.visibleItems,
            settings: f.store.state.settings,
            bounds: savedBounds
        )
        XCTAssertGreaterThan(savedLanding.row, liveLanding.row)

        let incoming = try XCTUnwrap(LauncherItemFactory.makeItem(from: file, at: drop))
        f.store.addItemFromFinder(incoming)
        let landed = try XCTUnwrap(f.store.findItem(incoming.id))
        XCTAssertEqual(SnapToGrid.cell(of: landed), liveLanding)
        XCTAssertEqual(f.store.state.settings.windowHeight, 900, "the show cap is not saved")
    }

    // MARK: - Helpers

    private func item(_ f: Fixture, _ index: Int) throws -> LauncherItem {
        try XCTUnwrap(f.store.findItem(f.items[index]))
    }

    /// A link with a custom icon (column 0, cloned first) and a managed paste (column 1).
    private func makeIconAndPasteItems(png: Data) throws -> [LauncherItem] {
        let iconItem = LauncherItem(
            kind: .url,
            urlString: "https://example.com/",
            displayName: "Icon link",
            position: .zero,
            gridColumn: 0,
            iconPNGData: png
        )
        XCTAssertTrue(ItemIconStore.save(itemID: iconItem.id, pngData: png))
        let pasteURL = try XCTUnwrap(PastedImageStore.savePNG(png))
        let pasteItem = LauncherItem(
            kind: .file,
            bookmarkData: MinimalBookmark.data(for: pasteURL),
            urlString: pasteURL.absoluteString,
            displayName: "Pasted",
            position: .zero,
            gridColumn: 1
        )
        addTeardownBlock { self.discardSidecars(of: [iconItem, pasteItem]) }
        return [iconItem, pasteItem]
    }

    private func discardSidecars(of items: [LauncherItem]) {
        ItemIconStore.remove(itemIDs: Set(items.map(\.id)))
        for item in items {
            if let url = ItemURLResolver.resolve(item), PastedImageStore.isManaged(url) {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    /// A(0,0) C(2,0) / empty row / B(1,2) D(3,2) — reading order matches `items` indices.
    private static func arrowGrid() -> [LauncherItem] {
        [
            link("A", column: 0, row: 0),
            link("C", column: 2, row: 0),
            link("B", column: 1, row: 2),
            link("D", column: 3, row: 2),
        ]
    }

    private static func link(_ name: String, column: Int, row: Int) -> LauncherItem {
        LauncherItem(
            kind: .url,
            urlString: "https://example.com/\(name)",
            displayName: name,
            position: .zero,
            gridColumn: column,
            gridRow: row
        )
    }

    private func storeCanvasSize(_ f: Fixture) -> CGSize {
        canvasSize(
            window: CGSize(
                width: f.store.state.settings.windowWidth,
                height: f.store.state.settings.windowHeight
            ),
            settings: f.store.state.settings
        )
    }

    private func canvasSize(window: CGSize, settings: AppState.Settings) -> CGSize {
        let sidebar = WindowMetrics.clampedSidebarWidth(
            settings.sidebarWidth,
            containerWidth: window.width
        )
        return CGSize(
            width: max(
                WindowMetrics.minCanvasWidth,
                window.width - sidebar - WindowMetrics.splitterThickness
            ),
            height: window.height - WindowMetrics.canvasTopInset
        )
    }

    private func sidecarNames(_ folder: String) throws -> Set<String> {
        let dir = AppIdentity.applicationSupportDirectory.appendingPathComponent(folder)
        return Set((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [])
    }
}
