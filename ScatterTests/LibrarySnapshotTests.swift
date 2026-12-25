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

    func testRestoreListingFitsDefaultCapsAndRejectsTinyCaps() throws {
        let support = tempDir.appendingPathComponent("caps", isDirectory: true)
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        var state = AppState.empty
        state.collections = [AppState.Collection(name: "Apps", sortIndex: 0, items: [])]
        try JSONEncoder().encode(state).write(to: support.appendingPathComponent("state.json"))
        let archive = tempDir.appendingPathComponent("caps.scatterlib")
        try LibrarySnapshot.export(from: support, to: archive)

        let listing = try LibrarySnapshot.unzipListing(archive)
        XCTAssertEqual(listing.entries, 2)
        XCTAssertGreaterThan(listing.bytes, 0)
        XCTAssertTrue(
            LibrarySnapshot.archiveFitsRestoreLimits(
                entryCount: listing.entries,
                uncompressedBytes: listing.bytes
            )
        )
        XCTAssertFalse(
            LibrarySnapshot.archiveFitsRestoreLimits(
                entryCount: listing.entries,
                uncompressedBytes: listing.bytes,
                maxEntries: 1,
                maxBytes: 1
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
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: support.path)
            .filter { $0.hasPrefix(".restore-backup-") }
        XCTAssertEqual(leftovers, [], "successful restore must not keep its backup folder")
    }

    func testRestoreRejectsArchiveWithNoCollections() throws {
        let support = tempDir.appendingPathComponent("support3", isDirectory: true)
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        var state = AppState.empty
        state.collections = [AppState.Collection(name: "Live", sortIndex: 0, items: [])]
        let liveData = try JSONEncoder().encode(state)
        try liveData.write(to: support.appendingPathComponent("state.json"))

        let archive = tempDir.appendingPathComponent("empty.scatterlib")
        try LibrarySnapshot.export(from: support, to: archive)

        // Same archive, but its state.json decodes to an empty layout.
        let staging = tempDir.appendingPathComponent("empty-stage", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        try runTool("/usr/bin/unzip", ["-q", archive.path, "-d", staging.path], in: tempDir)
        try Data("{}".utf8).write(to: staging.appendingPathComponent("state.json"))
        try FileManager.default.removeItem(at: archive)
        try runTool("/usr/bin/zip", ["-r", "-X", "-q", archive.path, "."], in: staging)

        XCTAssertThrowsError(try LibrarySnapshot.restore(from: archive, into: support)) { error in
            XCTAssertEqual(error as? LibrarySnapshot.SnapshotError, .noCollections)
        }
        XCTAssertEqual(try Data(contentsOf: support.appendingPathComponent("state.json")), liveData)
    }

    func testRestoreRejectsArchiveWithSymlinkedSidecarDirectory() throws {
        let support = tempDir.appendingPathComponent("support4", isDirectory: true)
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        var state = AppState.empty
        state.collections = [AppState.Collection(name: "Live", sortIndex: 0, items: [])]
        let liveData = try JSONEncoder().encode(state)
        try liveData.write(to: support.appendingPathComponent("state.json"))

        let archive = tempDir.appendingPathComponent("link.scatterlib")
        try LibrarySnapshot.export(from: support, to: archive)

        let staging = tempDir.appendingPathComponent("link-stage", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        try runTool("/usr/bin/unzip", ["-q", archive.path, "-d", staging.path], in: tempDir)
        try FileManager.default.createDirectory(
            at: staging.appendingPathComponent("icons", isDirectory: true),
            withIntermediateDirectories: true
        )
        // macOS `unzip` refuses links that leave the archive; one that stays inside still unpacks.
        try FileManager.default.createSymbolicLink(
            atPath: staging.appendingPathComponent("pasted-images").path,
            withDestinationPath: "icons"
        )
        try FileManager.default.removeItem(at: archive)
        // `-y` stores the link itself rather than its target.
        try runTool("/usr/bin/zip", ["-r", "-y", "-X", "-q", archive.path, "."], in: staging)

        XCTAssertThrowsError(try LibrarySnapshot.restore(from: archive, into: support)) { error in
            XCTAssertEqual(error as? LibrarySnapshot.SnapshotError, .unsafeEntry("pasted-images"))
        }
        XCTAssertEqual(try Data(contentsOf: support.appendingPathComponent("state.json")), liveData)
        XCTAssertFalse(FileManager.default.fileExists(atPath: support.appendingPathComponent("pasted-images").path))
    }

    /// `state.json` is already moved aside when `icons/` refuses to move: the restore must fail
    /// and put the live library back, without leaving its backup folder behind.
    func testFailedInstallPutsLiveLibraryBack() throws {
        let fm = FileManager.default
        let source = tempDir.appendingPathComponent("source", isDirectory: true)
        try fm.createDirectory(at: source, withIntermediateDirectories: true)
        var incoming = AppState.empty
        incoming.collections = [AppState.Collection(name: "Incoming", sortIndex: 0)]
        try JSONEncoder().encode(incoming).write(to: source.appendingPathComponent("state.json"))
        let archive = tempDir.appendingPathComponent("incoming.scatterlib")
        try LibrarySnapshot.export(from: source, to: archive)

        let support = tempDir.appendingPathComponent("live", isDirectory: true)
        let icons = support.appendingPathComponent("icons", isDirectory: true)
        try fm.createDirectory(at: icons, withIntermediateDirectories: true)
        var live = AppState.empty
        live.collections = [AppState.Collection(name: "Live", sortIndex: 0)]
        let liveData = try JSONEncoder().encode(live)
        try liveData.write(to: support.appendingPathComponent("state.json"))
        let icon = icons.appendingPathComponent("\(UUID().uuidString).png")
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: icon)

        try fm.setAttributes([.immutable: true], ofItemAtPath: icons.path)
        defer { try? fm.setAttributes([.immutable: false], ofItemAtPath: icons.path) }

        XCTAssertThrowsError(try LibrarySnapshot.restore(from: archive, into: support)) { error in
            if case .rollbackFailed = error as? LibrarySnapshot.SnapshotError {
                XCTFail("rollback should have succeeded")
            }
        }
        XCTAssertEqual(try Data(contentsOf: support.appendingPathComponent("state.json")), liveData)
        XCTAssertTrue(fm.fileExists(atPath: icon.path))
        let leftovers = try fm.contentsOfDirectory(atPath: support.path).filter { $0.hasPrefix(".restore-backup-") }
        XCTAssertEqual(leftovers, [])
    }

    private func runTool(_ path: String, _ arguments: [String], in directory: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.currentDirectoryURL = directory
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, "\(path) failed")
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
