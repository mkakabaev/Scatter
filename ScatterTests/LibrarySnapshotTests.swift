import XCTest
@testable import Scatter_Dev

final class LibrarySnapshotTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("scatter-libsnap-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
        tempDir = nil
    }

    func testIsSnapshotURL() {
        XCTAssertTrue(LibrarySnapshot.isSnapshotURL(URL(fileURLWithPath: "/tmp/a.scatterlib")))
        XCTAssertTrue(LibrarySnapshot.isSnapshotURL(URL(fileURLWithPath: "/tmp/a.SCATTERLIB")))
        XCTAssertFalse(LibrarySnapshot.isSnapshotURL(URL(fileURLWithPath: "/tmp/a.zip")))
        XCTAssertFalse(LibrarySnapshot.isSnapshotURL(URL(fileURLWithPath: "/tmp/a.json")))
    }

    func testSoleSnapshotURLRequiresExactlyOne() {
        let snap = URL(fileURLWithPath: "/tmp/one.scatterlib")
        let other = URL(fileURLWithPath: "/tmp/file.txt")
        XCTAssertEqual(
            LibrarySnapshot.soleSnapshotURL(
                in: PasteboardContents(items: [.init(url: snap, title: nil)])
            )?.path,
            snap.path
        )
        XCTAssertNil(
            LibrarySnapshot.soleSnapshotURL(
                in: PasteboardContents(items: [
                    .init(url: snap, title: nil),
                    .init(url: other, title: nil),
                ])
            )
        )
        XCTAssertNil(
            LibrarySnapshot.soleSnapshotURL(
                in: PasteboardContents(items: [.init(url: other, title: nil)])
            )
        )
    }

    func testExportRestoreRoundTrip() throws {
        let support = tempDir.appendingPathComponent("support", isDirectory: true)
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)

        var state = AppState.empty
        let collection = AppState.Collection(name: "Apps", sortIndex: 0, items: [])
        state.collections = [collection]
        state.settings.selectedCollectionID = collection.id
        let stateData = try JSONEncoder().encode(state)
        try stateData.write(to: support.appendingPathComponent("state.json"))

        let icons = support.appendingPathComponent("icons", isDirectory: true)
        try FileManager.default.createDirectory(at: icons, withIntermediateDirectories: true)
        let iconID = UUID()
        try Data([0x89, 0x50, 0x4E, 0x47]).write(
            to: icons.appendingPathComponent("\(iconID.uuidString).png")
        )

        let archive = tempDir.appendingPathComponent("roundtrip.scatterlib")
        try LibrarySnapshot.export(from: support, to: archive)
        XCTAssertTrue(FileManager.default.fileExists(atPath: archive.path))

        // Corrupt live library, then restore.
        try Data("broken".utf8).write(to: support.appendingPathComponent("state.json"))
        try LibrarySnapshot.restore(from: archive, into: support)

        let restoredData = try Data(contentsOf: support.appendingPathComponent("state.json"))
        let restored = try JSONDecoder().decode(AppState.self, from: restoredData)
        XCTAssertEqual(restored.collections.first?.name, "Apps")
        XCTAssertTrue(
            FileManager.default.fileExists(
                atPath: icons.appendingPathComponent("\(iconID.uuidString).png").path
            )
        )
    }

    func testRestoreRejectsMissingManifest() throws {
        let support = tempDir.appendingPathComponent("support2", isDirectory: true)
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        var state = AppState.empty
        let collection = AppState.Collection(name: "A", sortIndex: 0, items: [])
        state.collections = [collection]
        try JSONEncoder().encode(state).write(to: support.appendingPathComponent("state.json"))

        let staging = tempDir.appendingPathComponent("bad-stage", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        try FileManager.default.copyItem(
            at: support.appendingPathComponent("state.json"),
            to: staging.appendingPathComponent("state.json")
        )
        // No manifest.json — zip manually.
        let badZip = tempDir.appendingPathComponent("bad.scatterlib")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        process.arguments = ["-r", "-X", "-q", badZip.path, "state.json"]
        process.currentDirectoryURL = staging
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)

        XCTAssertThrowsError(try LibrarySnapshot.restore(from: badZip, into: support)) { error in
            guard let snapError = error as? LibrarySnapshot.SnapshotError else {
                return XCTFail("expected SnapshotError, got \(error)")
            }
            XCTAssertEqual(snapError, .invalidManifest)
        }
    }
}
