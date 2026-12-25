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

    func testIsManagedRejectsPasteDirectoryItself() throws {
        let file = try makeManagedFile(byteCount: 8)
        let directory = file.deletingLastPathComponent()
        XCTAssertTrue(PastedImageStore.isManaged(file))
        XCTAssertFalse(PastedImageStore.isManaged(directory), "the store folder is not a managed paste")
        XCTAssertTrue(PastedImageStore.isUnsafeTileTarget(directory))
        XCTAssertTrue(PastedImageStore.isUnsafeTileTarget(AppIdentity.applicationSupportDirectory))
        XCTAssertFalse(PastedImageStore.isUnsafeTileTarget(file))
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

    func testLargeManagedPasteDragTempIsCopyNotSymlink() throws {
        let byteCount: Int64 = 2 * 1_048_576
        let source = try makeManagedFile(byteCount: byteCount)
        let temp = try XCTUnwrap(PastedImageStore.makeDragTempCopy(of: source))
        createdDragTemps.append(temp)

        assertDragTempIsUnderTemporaryDirectory(temp)
        XCTAssertFalse(PastedImageStore.isManaged(temp))
        let values = try temp.resourceValues(forKeys: [.isSymbolicLinkKey, .fileSizeKey])
        XCTAssertEqual(values.isSymbolicLink, false)
        XCTAssertEqual(Int64(values.fileSize ?? -1), byteCount)
    }

    func testCleanupDragTempCopyRemovesFolder() throws {
        let source = try makeManagedFile(byteCount: 32)
        let temp = try XCTUnwrap(PastedImageStore.makeDragTempCopy(of: source))
        let folder = temp.deletingLastPathComponent()
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path))
        PastedImageStore.cleanupDragTempCopy(temp)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }

    func testIngestOfExistingManagedPasteGetsItsOwnCopy() throws {
        let source = try makeManagedFile(byteCount: 16)
        let foreign = FileManager.default.temporaryDirectory
            .appendingPathComponent("scatter-foreign-\(UUID().uuidString).png")
        try Data([0x89]).write(to: foreign)
        defer { try? FileManager.default.removeItem(at: foreign) }

        let contents = PasteboardContents(items: [
            .init(url: source, title: nil),
            .init(url: foreign, title: nil),
        ])
        let owned = try XCTUnwrap(contents.owningManagedPastes())
        createdManagedURLs.append(contentsOf: owned.materializedPastes)

        XCTAssertEqual(owned.materializedPastes.count, 1)
        let copy = owned.items[0].url
        XCTAssertEqual(copy, owned.materializedPastes.first)
        XCTAssertTrue(PastedImageStore.isManaged(copy))
        XCTAssertNotEqual(copy.standardizedFileURL, source.standardizedFileURL)
        XCTAssertEqual(owned.items[1].url, foreign, "unmanaged files are ingested as-is")
    }

    func testSaveAndDuplicateKeepJPEGExtension() throws {
        let jpeg = Data([0xFF, 0xD8, 0xFF, 0xD9])
        let url = try XCTUnwrap(PastedImageStore.save(jpeg, fileExtension: "jpeg"))
        createdManagedURLs.append(url)
        XCTAssertEqual(url.pathExtension.lowercased(), "jpeg")
        XCTAssertEqual(try Data(contentsOf: url), jpeg)

        let copy = try XCTUnwrap(PastedImageStore.duplicateIfManaged(url))
        createdManagedURLs.append(copy)
        XCTAssertEqual(copy.pathExtension.lowercased(), "jpeg")
        XCTAssertNotEqual(copy.standardizedFileURL, url.standardizedFileURL)
        XCTAssertEqual(try Data(contentsOf: copy), jpeg)
    }

    func testFreshlyMaterializedPasteIsNotCopiedAgain() throws {
        let fresh = try makeManagedFile(byteCount: 16)
        let owned = try XCTUnwrap(PasteboardContents.materializedPaste(fresh).owningManagedPastes())
        XCTAssertEqual(owned.items.map(\.url), [fresh])
        XCTAssertEqual(owned.materializedPastes, [fresh])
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
