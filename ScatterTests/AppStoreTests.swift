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

    func testHideKeepsSingleSelectionButClearsMultiAndSearch() {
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
        XCTAssertTrue(f.store.selectedItemIDs.isEmpty)
    }

    func testOpeningSettingsEndsSearchAndClearsSelection() {
        let f = makeFixture()
        f.store.setCanvasSelection(f.items[0])
        f.store.appendTypedCharacter("i")

        f.store.requestSettings()
        XCTAssertTrue(f.store.selectedItemIDs.isEmpty)
        XCTAssertFalse(f.store.isSearching)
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

        f.store.copyItems([iconItem.id, pasteItem.id], toCollection: f.other)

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

    private func sidecarNames(_ folder: String) throws -> Set<String> {
        let dir = AppIdentity.applicationSupportDirectory.appendingPathComponent(folder)
        return Set((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [])
    }
}
