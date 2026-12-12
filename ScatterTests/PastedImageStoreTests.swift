import XCTest
@testable import Scatter_Dev

final class PastedImageStoreTests: XCTestCase {
    private var createdManagedURLs: [URL] = []
    private var createdDragTemps: [URL] = []

    override func tearDown() {
        for temp in createdDragTemps {
            PastedImageStore.cleanupDragTempCopy(temp)
        }
        createdDragTemps.removeAll()
        for url in createdManagedURLs {
            try? FileManager.default.removeItem(at: url)
        }
        createdManagedURLs.removeAll()
        super.tearDown()
    }

    func testIsManagedRejectsNonFileAndForeignPaths() {
        XCTAssertFalse(PastedImageStore.isManaged(URL(string: "https://example.com")!))
        let foreign = FileManager.default.temporaryDirectory
            .appendingPathComponent("scatter-not-managed-\(UUID().uuidString).png")
        XCTAssertFalse(PastedImageStore.isManaged(foreign))
    }

    func testMakeDragTempCopyReturnsNilForUnmanaged() {
        let foreign = FileManager.default.temporaryDirectory
            .appendingPathComponent("scatter-unmanaged-\(UUID().uuidString).png")
        XCTAssertNoThrow(try Data([0x89, 0x50, 0x4E, 0x47]).write(to: foreign))
        defer { try? FileManager.default.removeItem(at: foreign) }
        XCTAssertNil(PastedImageStore.makeDragTempCopy(of: foreign))
    }

    func testSmallManagedPasteDragTempIsCopyNotSymlink() throws {
        let source = try makeManagedFile(byteCount: 64)
        let temp = try XCTUnwrap(PastedImageStore.makeDragTempCopy(of: source))
        createdDragTemps.append(temp)

        assertDragTempIsUnderTemporaryDirectory(temp)
        let values = try temp.resourceValues(forKeys: [.isSymbolicLinkKey, .fileSizeKey])
        XCTAssertEqual(values.isSymbolicLink, false)
        XCTAssertEqual(Int64(values.fileSize ?? -1), 64)
        XCTAssertNotEqual(
            temp.resolvingSymlinksInPath().standardizedFileURL.path,
            source.resolvingSymlinksInPath().standardizedFileURL.path
        )
    }

    func testLargeManagedPasteDragTempIsSymlink() throws {
        let source = try makeManagedFile(byteCount: PastedImageStore.dragTempSymlinkMinByteCount)
        let temp = try XCTUnwrap(PastedImageStore.makeDragTempCopy(of: source))
        createdDragTemps.append(temp)

        // Pasteboard URL must be the temp path (not App Support). `isManaged` follows
        // symlinks, so it returns true for a symlink into pasted-images — check the link path.
        assertDragTempIsUnderTemporaryDirectory(temp)
        let values = try temp.resourceValues(forKeys: [.isSymbolicLinkKey])
        XCTAssertEqual(values.isSymbolicLink, true)
        XCTAssertEqual(
            temp.resolvingSymlinksInPath().standardizedFileURL.path,
            source.resolvingSymlinksInPath().standardizedFileURL.path
        )
    }

    func testCleanupDragTempCopyRemovesFolder() throws {
        let source = try makeManagedFile(byteCount: 32)
        let temp = try XCTUnwrap(PastedImageStore.makeDragTempCopy(of: source))
        let folder = temp.deletingLastPathComponent()
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path))
        PastedImageStore.cleanupDragTempCopy(temp)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }

    private func assertDragTempIsUnderTemporaryDirectory(_ temp: URL) {
        let folder = temp.deletingLastPathComponent().lastPathComponent
        XCTAssertTrue(folder.hasPrefix("scatter-paste-"), "expected scatter-paste-* temp folder, got \(folder)")
        let tmp = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().standardizedFileURL.path
        let parent = temp.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path
        XCTAssertTrue(parent.hasPrefix(tmp), "drag temp must live under temporaryDirectory")
    }

    /// Write a sized file under managed `pasted-images/` via `savePNG`, then pad to `byteCount`.
    private func makeManagedFile(byteCount: Int64) throws -> URL {
        let url = try XCTUnwrap(PastedImageStore.savePNG(Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])))
        createdManagedURLs.append(url)
        XCTAssertTrue(PastedImageStore.isManaged(url))

        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.truncate(atOffset: 0)
        try handle.write(contentsOf: Data(count: Int(byteCount)))
        return url
    }
}
