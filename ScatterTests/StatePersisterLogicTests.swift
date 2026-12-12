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
                { "id": "\(UUID().uuidString)", "kind": "file", "displayName": "Good",
                  "position": { "x": 0, "y": 0 } },
                { "id": "\(UUID().uuidString)", "kind": "not-a-real-kind", "displayName": "Bad",
                  "position": { "x": 0, "y": 0 } }
              ]
            }
          ],
          "settings": {}
        }
        """
        let data = try XCTUnwrap(json.data(using: .utf8))
        XCTAssertEqual(StatePersister.rawItemCount(in: data), 2)
        let decoded = try JSONDecoder().decode(AppState.self, from: data)
        XCTAssertEqual(decoded.collections.first?.items.count, 1)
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

    func testLoadProblemMessageForFullReplace() {
        let problem = StatePersister.LoadProblem(skippedItemCount: nil, backupURL: nil)
        XCTAssertTrue(problem.message.contains("starter layout"))
        XCTAssertTrue(problem.message.contains("could not be made"))
    }
}
