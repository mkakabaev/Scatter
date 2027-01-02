import XCTest
@testable import Scatter_Dev

@MainActor
final class StatePersisterLogicTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("scatter-persister-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
        tempDir = nil
    }

    func testRawItemCountCountsAllItemsIncludingUndecodable() throws {
        let json = """
        {
          "collections": [
            {
              "id": "\(UUID().uuidString)",
              "name": "A",
              "sortIndex": 0,
              "items": [
                { "id": "\(UUID().uuidString)", "kind": "file", "displayName": "Good" },
                { "id": "\(UUID().uuidString)", "kind": "not-a-real-kind", "displayName": "Bad" }
              ]
            }
          ],
          "settings": {}
        }
        """
        let data = try XCTUnwrap(json.data(using: .utf8))
        XCTAssertEqual(StatePersister.rawCounts(in: data)?.items, 2)
        let decoded = try JSONDecoder().decode(AppState.self, from: data)
        XCTAssertEqual(decoded.collections.first?.items.count, 1)
    }

    func testRawCountsSeeUndecodableEmptyCollectionShell() throws {
        let json = """
        {
          "collections": [
            { "id": "\(UUID().uuidString)", "name": "Kept", "sortIndex": 0, "items": [] },
            { "id": "not-a-uuid", "name": "Broken", "sortIndex": 1, "items": [] }
          ],
          "settings": {}
        }
        """
        let data = try XCTUnwrap(json.data(using: .utf8))
        let raw = try XCTUnwrap(StatePersister.rawCounts(in: data))
        XCTAssertEqual(raw.collections, 2)
        XCTAssertEqual(raw.items, 0)
        let decoded = try JSONDecoder().decode(AppState.self, from: data)
        XCTAssertEqual(decoded.collections.count, 1, "an empty shell that fails decode must be detectable")
    }

    func testLoadProblemMessageForSkippedCollectionOnly() {
        let problem = StatePersister.LoadProblem(
            skippedItemCount: 0,
            skippedCollectionCount: 1,
            backupURL: URL(fileURLWithPath: "/tmp/state.json.bak")
        )
        XCTAssertTrue(problem.message.hasPrefix("1 collection in the saved layout could not be read and was left out."))
    }

    func testLoadProblemMessageForSkippedItemsAndCollections() {
        let problem = StatePersister.LoadProblem(skippedItemCount: 3, skippedCollectionCount: 1, backupURL: nil)
        XCTAssertTrue(problem.message.hasPrefix("3 items and 1 collection in the saved layout could not be read and were left out."))
    }

    func testRotateStateBackupsWritesNewestAndRotatesOlder() throws {
        let stateURL = tempDir.appendingPathComponent("state.json")
        let bak = tempDir.appendingPathComponent("state.json.bak")
        let bak1 = tempDir.appendingPathComponent("state.json.bak.1")
        let bak2 = tempDir.appendingPathComponent("state.json.bak.2")

        try Data("one".utf8).write(to: bak)
        try Data("zero".utf8).write(to: bak1)

        let newest = try XCTUnwrap(
            StatePersister.rotateStateBackups(writing: Data("two".utf8), beside: stateURL)
        )
        XCTAssertEqual(newest.path, bak.path)
        XCTAssertEqual(try String(contentsOf: bak, encoding: .utf8), "two")
        XCTAssertEqual(try String(contentsOf: bak1, encoding: .utf8), "one")
        XCTAssertEqual(try String(contentsOf: bak2, encoding: .utf8), "zero")
    }

    func testRotateStateBackupsNeverOverwritesNewestWhenOlderSlotsAreStuck() throws {
        let stateURL = tempDir.appendingPathComponent("state.json")
        let bak = tempDir.appendingPathComponent("state.json.bak")
        let bak1 = tempDir.appendingPathComponent("state.json.bak.1")
        let bak2 = tempDir.appendingPathComponent("state.json.bak.2")
        try Data("one".utf8).write(to: bak)
        try Data("zero".utf8).write(to: bak1)
        try Data("oldest".utf8).write(to: bak2)
        let fm = FileManager.default
        try fm.setAttributes([.immutable: true], ofItemAtPath: bak2.path)
        defer { try? fm.setAttributes([.immutable: false], ofItemAtPath: bak2.path) }

        let newest = try XCTUnwrap(
            StatePersister.rotateStateBackups(writing: Data("two".utf8), beside: stateURL)
        )
        XCTAssertNotEqual(newest.path, bak.path)
        XCTAssertTrue(newest.lastPathComponent.hasPrefix("state.json.bak."))
        XCTAssertEqual(try String(contentsOf: newest, encoding: .utf8), "two")
        XCTAssertEqual(try String(contentsOf: bak, encoding: .utf8), "one")
        XCTAssertEqual(try String(contentsOf: bak1, encoding: .utf8), "zero")
        XCTAssertEqual(try String(contentsOf: bak2, encoding: .utf8), "oldest")
    }

    func testRotateStateBackupsMovesUnreadableFileAside() throws {
        let stateURL = tempDir.appendingPathComponent("state.json")
        try Data("original".utf8).write(to: stateURL)

        let newest = try XCTUnwrap(
            StatePersister.rotateStateBackups(writing: nil, beside: stateURL)
        )
        XCTAssertEqual(newest.lastPathComponent, "state.json.bak")
        XCTAssertFalse(FileManager.default.fileExists(atPath: stateURL.path))
        XCTAssertEqual(try String(contentsOf: newest, encoding: .utf8), "original")
    }

    func testLoadProblemMessageForSkippedItems() {
        let problem = StatePersister.LoadProblem(
            skippedItemCount: 2,
            backupURL: URL(fileURLWithPath: "/tmp/state.json.bak")
        )
        XCTAssertTrue(problem.message.contains("2 items"))
        XCTAssertTrue(problem.message.contains("state.json.bak"))
    }

    func testBackupReferencesIncludeUndecodableItemsAndFilePaths() throws {
        let stateURL = tempDir.appendingPathComponent("state.json")
        let goodID = UUID()
        let badID = UUID()
        let json = """
        {
          "collections": [
            {
              "id": "\(UUID().uuidString)",
              "name": "A",
              "sortIndex": 0,
              "items": [
                { "id": "\(goodID.uuidString)", "kind": "file", "displayName": "Good",
                  "urlString": "file:///tmp/scatter-bak-ref/a.png" },
                { "id": "\(badID.uuidString)", "kind": "not-a-real-kind", "displayName": "Bad",
                  "urlString": "/tmp/scatter-bak-ref/b.png" },
                { "id": "\(UUID().uuidString)", "kind": "url", "displayName": "Web",
                  "urlString": "https://example.com/" }
              ]
            }
          ]
        }
        """
        try Data(json.utf8).write(to: tempDir.appendingPathComponent("state.json.bak.1"))

        let refs = try XCTUnwrap(StatePersister.backupReferences(beside: stateURL))
        XCTAssertTrue(refs.itemIDs.isSuperset(of: [goodID, badID]))
        XCTAssertEqual(refs.itemIDs.count, 3)
        let resolve = { (path: String) in
            URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
        }
        XCTAssertEqual(refs.filePaths, [resolve("/tmp/scatter-bak-ref/a.png"), resolve("/tmp/scatter-bak-ref/b.png")])
    }

    func testBackupReferencesEmptyWithoutBackups() throws {
        let stateURL = tempDir.appendingPathComponent("state.json")
        try Data("{}".utf8).write(to: stateURL)
        XCTAssertEqual(StatePersister.backupReferences(beside: stateURL), StatePersister.BackupReferences())
    }

    func testBackupReferencesNilWhenABackupIsUnparseable() throws {
        let stateURL = tempDir.appendingPathComponent("state.json")
        try Data("not json".utf8).write(to: tempDir.appendingPathComponent("state.json.bak"))
        XCTAssertNil(StatePersister.backupReferences(beside: stateURL))
    }

    func testBackupReferencesNilWhenSupportDirectoryCannotBeListed() {
        let missing = tempDir.appendingPathComponent("missing-dir/state.json")
        XCTAssertNil(StatePersister.backupReferences(beside: missing))
    }

    func testAdoptRestoredPastesRepointsForeignPasteToLocalCopy() throws {
        let local = try XCTUnwrap(PastedImageStore.savePNG(Data([0x89, 0x50, 0x4E, 0x47])))
        defer { try? FileManager.default.removeItem(at: local) }
        let foreign = URL(fileURLWithPath: "/Users/someone/Library/Application Support/Scatter/pasted-images")
            .appendingPathComponent(local.lastPathComponent)
        let unrelated = URL(fileURLWithPath: "/tmp/scatter-unrelated/\(local.lastPathComponent)")

        let pasted = LauncherItem(kind: .file, urlString: foreign.absoluteString, displayName: "Paste", position: .zero)
        let other = LauncherItem(kind: .file, urlString: unrelated.absoluteString, displayName: "Other", position: .zero)
        var state = AppState(
            collections: [AppState.Collection(name: "A", sortIndex: 0, items: [pasted, other])],
            settings: .default
        )

        XCTAssertTrue(StatePersister.adoptRestoredPastes(&state))
        let items = state.collections[0].items
        XCTAssertEqual(items[0].urlString, local.absoluteString)
        XCTAssertNotNil(items[0].bookmarkData)
        XCTAssertTrue(PastedImageStore.isManaged(try XCTUnwrap(ItemURLResolver.resolve(items[0]))))
        XCTAssertEqual(items[1].urlString, unrelated.absoluteString)

        XCTAssertFalse(StatePersister.adoptRestoredPastes(&state), "already-local pastes stay as they are")
    }

    func testAdoptRestoredPastesPrefersStoredCopyOverBookmarkThatMovedAway() throws {
        let local = try XCTUnwrap(PastedImageStore.savePNG(Data([0x89, 0x50, 0x4E, 0x47])))
        defer { try? FileManager.default.removeItem(at: local) }
        // Stands in for the removed original the bookmark followed into the Trash.
        let moved = tempDir.appendingPathComponent(local.lastPathComponent)
        try Data([0x89]).write(to: moved)

        var pasted = LauncherItem(kind: .file, urlString: local.absoluteString, displayName: "Paste", position: .zero)
        pasted.bookmarkData = MinimalBookmark.data(for: moved)
        XCTAssertFalse(PastedImageStore.isManaged(try XCTUnwrap(ItemURLResolver.resolve(pasted))), "precondition")
        var state = AppState(
            collections: [AppState.Collection(name: "A", sortIndex: 0, items: [pasted])],
            settings: .default
        )

        XCTAssertTrue(StatePersister.adoptRestoredPastes(&state))
        let resolved = try XCTUnwrap(ItemURLResolver.resolve(state.collections[0].items[0]))
        XCTAssertTrue(PastedImageStore.isManaged(resolved))
        XCTAssertEqual(state.collections[0].items[0].urlString, local.absoluteString)
    }

    func testLoadProblemMessageForFullReplace() {
        let problem = StatePersister.LoadProblem(skippedItemCount: nil, backupURL: nil)
        XCTAssertTrue(problem.message.contains("starter layout"))
        XCTAssertTrue(problem.message.contains("could not be made"))
        XCTAssertTrue(problem.message.contains("left in place"))
    }
}
