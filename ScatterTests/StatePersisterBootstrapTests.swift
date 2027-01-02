import XCTest
@testable import Scatter_Dev

/// `bootstrap` end to end (load → backup → seed / rewrite → prune) and the debounced save.
/// `state.json` lives in a per-test folder; icon and paste sidecars use the test host's
/// throwaway Application Support.
@MainActor
final class StatePersisterBootstrapTests: XCTestCase {
    private let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("scatter-bootstrap-\(UUID().uuidString)", isDirectory: true)
    private var stateURL: URL { tempDir.appendingPathComponent("state.json") }

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    // MARK: - Bootstrap

    func testMissingFileSeedsStarterWithoutLoadProblem() throws {
        let persister = StatePersister(fileURL: stateURL)
        let state = persister.bootstrap()

        XCTAssertNil(persister.loadProblem)
        XCTAssertEqual(state.collections.map(\.name), ["Apps"])
        XCTAssertEqual(try savedState().collections.map(\.name), ["Apps"])
    }

    func testUndecodableFileIsBackedUpBeforeStarterSeed() throws {
        try Data("not json".utf8).write(to: stateURL)

        let persister = StatePersister(fileURL: stateURL)
        let state = persister.bootstrap()

        let problem = try XCTUnwrap(persister.loadProblem)
        XCTAssertNil(problem.skippedItemCount, "whole file replaced")
        let backup = try XCTUnwrap(problem.backupURL)
        XCTAssertEqual(backup.lastPathComponent, "state.json.bak")
        XCTAssertEqual(try String(contentsOf: backup, encoding: .utf8), "not json")
        XCTAssertEqual(state.collections.map(\.name), ["Apps"])
        XCTAssertEqual(try savedState().collections.map(\.name), ["Apps"])
    }

    func testUndecodableFileIsLeftInPlaceWhenBackupFails() throws {
        try Data("not json".utf8).write(to: stateURL)

        let persister = StatePersister(fileURL: stateURL)
        persister.failBackupsForTesting = true
        let state = persister.bootstrap()

        let problem = try XCTUnwrap(persister.loadProblem)
        XCTAssertNil(problem.skippedItemCount)
        XCTAssertNil(problem.backupURL)
        XCTAssertTrue(problem.message.contains("left in place"))
        XCTAssertEqual(state.collections.map(\.name), ["Apps"], "session still gets the starter layout")
        XCTAssertEqual(try String(contentsOf: stateURL, encoding: .utf8), "not json")
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: tempDir.appendingPathComponent("state.json.bak").path)
        )

        XCTAssertFalse(persister.flush(state), "later writes must not replace the unpreserved original")
        XCTAssertEqual(try String(contentsOf: stateURL, encoding: .utf8), "not json")

        persister.failBackupsForTesting = false
        XCTAssertTrue(persister.flush(state))
        XCTAssertEqual(try String(contentsOf: tempDir.appendingPathComponent("state.json.bak"), encoding: .utf8), "not json")
        XCTAssertEqual(try savedState().collections.map(\.name), ["Apps"])
    }

    func testUnreadableFileIsLeftInPlaceWhenBackupFails() throws {
        try Data("secret-layout".utf8).write(to: stateURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: stateURL.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: stateURL.path)
        }

        let persister = StatePersister(fileURL: stateURL)
        persister.failBackupsForTesting = true
        let state = persister.bootstrap()

        let problem = try XCTUnwrap(persister.loadProblem)
        XCTAssertNil(problem.backupURL)
        XCTAssertEqual(state.collections.map(\.name), ["Apps"])
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: stateURL.path)
        XCTAssertEqual(try String(contentsOf: stateURL, encoding: .utf8), "secret-layout")
        XCTAssertFalse(persister.flush(state))
        XCTAssertEqual(try String(contentsOf: stateURL, encoding: .utf8), "secret-layout")
    }

    func testLossyLoadDoesNotRewriteWhenBackupFails() throws {
        let goodID = UUID()
        let skippedID = UUID()
        let json = """
        {
          "collections": [
            {
              "id": "\(UUID().uuidString)",
              "name": "Mine",
              "sortIndex": 0,
              "items": [
                { "id": "\(goodID.uuidString)", "kind": "url", "displayName": "Good",
                  "urlString": "https://example.com/" },
                { "id": "\(skippedID.uuidString)", "kind": "from-a-newer-build", "displayName": "Skipped" }
              ]
            }
          ],
          "settings": {}
        }
        """
        try Data(json.utf8).write(to: stateURL)

        let persister = StatePersister(fileURL: stateURL)
        persister.failBackupsForTesting = true
        let state = persister.bootstrap()

        let problem = try XCTUnwrap(persister.loadProblem)
        XCTAssertEqual(problem.skippedItemCount, 1)
        XCTAssertNil(problem.backupURL)
        XCTAssertEqual(state.collections.first?.items.map(\.id), [goodID])
        XCTAssertEqual(StatePersister.rawCounts(in: try Data(contentsOf: stateURL))?.items, 2, "original bytes stay")
    }

    func testMissingStateBesideBackupIsALoadProblemNotFirstLaunch() throws {
        try Data("not json".utf8).write(to: stateURL)
        let first = StatePersister(fileURL: stateURL)
        _ = first.bootstrap()
        XCTAssertNotNil(first.loadProblem)
        try FileManager.default.removeItem(at: stateURL)

        let second = StatePersister(fileURL: stateURL)
        _ = second.bootstrap()

        let problem = try XCTUnwrap(second.loadProblem)
        XCTAssertNil(problem.skippedItemCount)
        XCTAssertEqual(problem.backupURL?.lastPathComponent, "state.json.bak")
        XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(problem.backupURL).path))
    }

    /// A lossy load keeps every sidecar (the skipped item may come back from the backup). The next,
    /// clean launch prunes true orphans but keeps what the backup still references.
    func testLossyLoadSkipsPruneAndBackupKeepsSkippedSidecarsLater() throws {
        let goodID = UUID()
        let skippedID = UUID()
        let orphanID = UUID()
        let png = Data([0x89, 0x50, 0x4E, 0x47])
        for id in [goodID, skippedID, orphanID] {
            XCTAssertTrue(ItemIconStore.save(itemID: id, pngData: png))
        }
        let skippedPaste = try XCTUnwrap(PastedImageStore.savePNG(png))
        addTeardownBlock {
            ItemIconStore.remove(itemIDs: [goodID, skippedID, orphanID])
            try? FileManager.default.removeItem(at: skippedPaste)
        }
        let json = """
        {
          "collections": [
            {
              "id": "\(UUID().uuidString)",
              "name": "Mine",
              "sortIndex": 0,
              "items": [
                { "id": "\(goodID.uuidString)", "kind": "url", "displayName": "Good",
                  "urlString": "https://example.com/" },
                { "id": "\(skippedID.uuidString)", "kind": "from-a-newer-build", "displayName": "Skipped",
                  "urlString": "\(skippedPaste.absoluteString)" }
              ]
            }
          ],
          "settings": {}
        }
        """
        try Data(json.utf8).write(to: stateURL)

        let lossy = StatePersister(fileURL: stateURL)
        let state = lossy.bootstrap()

        let problem = try XCTUnwrap(lossy.loadProblem)
        XCTAssertEqual(problem.skippedItemCount, 1)
        XCTAssertEqual(problem.backupURL?.lastPathComponent, "state.json.bak")
        XCTAssertEqual(state.collections.first?.items.map(\.id), [goodID])
        XCTAssertEqual(state.collections.first?.items.first?.iconPNGData, png, "sidecar hydrated")
        XCTAssertEqual(StatePersister.rawCounts(in: try Data(contentsOf: stateURL))?.items, 1, "rewritten clean")
        for id in [goodID, skippedID, orphanID] {
            XCTAssertNotNil(ItemIconStore.load(itemID: id), "no prune after a load problem")
        }

        let clean = StatePersister(fileURL: stateURL)
        _ = clean.bootstrap()

        XCTAssertNil(clean.loadProblem)
        XCTAssertNotNil(ItemIconStore.load(itemID: goodID))
        XCTAssertNotNil(ItemIconStore.load(itemID: skippedID), "still referenced by state.json.bak")
        XCTAssertNil(ItemIconStore.load(itemID: orphanID))
        XCTAssertTrue(FileManager.default.fileExists(atPath: skippedPaste.path), "paste referenced by the backup")
    }

    // MARK: - Debounced save

    func testCancelledDebounceNeverWrites() async throws {
        let persister = StatePersister(fileURL: stateURL)
        persister.scheduleSave { Self.state(named: "Stale") }
        persister.cancelPendingSave()

        try await waitPastDebounce()
        XCTAssertFalse(FileManager.default.fileExists(atPath: stateURL.path))
    }

    func testFlushSupersedesPendingDebounce() async throws {
        let persister = StatePersister(fileURL: stateURL)
        persister.scheduleSave { Self.state(named: "Stale") }
        XCTAssertTrue(persister.flush(Self.state(named: "Fresh")))

        try await waitPastDebounce()
        XCTAssertEqual(try savedState().collections.map(\.name), ["Fresh"])
    }

    func testDebounceWritesStateCurrentAtFireTime() async throws {
        let persister = StatePersister(fileURL: stateURL)
        var current = Self.state(named: "First")
        persister.scheduleSave { current }
        current = Self.state(named: "Second")

        try await waitPastDebounce()
        XCTAssertEqual(try savedState().collections.map(\.name), ["Second"])
    }

    func testDebounceSkipsWriteWhenProviderIsGone() async throws {
        let persister = StatePersister(fileURL: stateURL)
        persister.scheduleSave { nil }

        try await waitPastDebounce()
        XCTAssertFalse(FileManager.default.fileExists(atPath: stateURL.path))
    }

    // MARK: - Helpers

    private static func state(named name: String) -> AppState {
        AppState(collections: [AppState.Collection(name: name, sortIndex: 0)], settings: .default)
    }

    private func savedState() throws -> AppState {
        try JSONDecoder().decode(AppState.self, from: Data(contentsOf: stateURL))
    }

    /// The debounce is 200 ms.
    private func waitPastDebounce() async throws {
        try await Task.sleep(nanoseconds: 500_000_000)
    }
}
