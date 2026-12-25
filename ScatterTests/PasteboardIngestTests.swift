import AppKit
import UniformTypeIdentifiers
import XCTest
@testable import Scatter_Dev

final class PasteboardIngestTests: XCTestCase {
    private var pasteboard: NSPasteboard!

    override func setUp() {
        super.setUp()
        pasteboard = NSPasteboard.withUniqueName()
        pasteboard.clearContents()
    }

    override func tearDown() {
        pasteboard.releaseGlobally()
        pasteboard = nil
        super.tearDown()
    }

    func testMissingFileURLsDoNotFallThroughToHTTP() {
        let missing = URL(fileURLWithPath: "/tmp/scatter-missing-\(UUID().uuidString).txt")
        pasteboard.writeObjects([missing as NSURL])
        pasteboard.setString("https://example.com/", forType: .string)

        let contents = PasteboardIngest.read(from: pasteboard)
        XCTAssertTrue(contents.isEmpty, "Missing file URLs must not fall through to http text")
    }

    func testShallowPasteCheckAcceptsMissingFileURL() {
        let missing = URL(fileURLWithPath: "/tmp/scatter-missing-\(UUID().uuidString).txt")
        pasteboard.writeObjects([missing as NSURL])

        XCTAssertTrue(PasteboardIngest.containsIngestiblePayload(on: pasteboard))
        XCTAssertTrue(PasteboardIngest.read(from: pasteboard).isEmpty)
    }

    func testShallowPasteCheckAcceptsHTTPStringAndRejectsPlainText() {
        XCTAssertFalse(PasteboardIngest.containsIngestiblePayload(on: pasteboard))

        pasteboard.setString("https://example.com/path", forType: .string)
        XCTAssertTrue(PasteboardIngest.containsIngestiblePayload(on: pasteboard))

        pasteboard.clearContents()
        pasteboard.setString("not a link", forType: .string)
        XCTAssertFalse(PasteboardIngest.containsIngestiblePayload(on: pasteboard))
    }

    func testShallowPasteCheckAcceptsImageTypeWithoutDecoding() {
        pasteboard.setData(Data([0x00]), forType: .png)
        XCTAssertTrue(PasteboardIngest.containsIngestiblePayload(on: pasteboard))
        XCTAssertNil(PasteboardIngest.imagePNGData(from: pasteboard))

        pasteboard.clearContents()
        pasteboard.setData(Data([0xFF]), forType: NSPasteboard.PasteboardType(UTType.jpeg.identifier))
        XCTAssertTrue(PasteboardIngest.containsIngestiblePayload(on: pasteboard))
    }

    func testHTTPStringIsIngestedWhenNoFileURLs() {
        pasteboard.setString("https://example.com/path", forType: .string)

        let contents = PasteboardIngest.read(from: pasteboard)
        XCTAssertEqual(contents.items.count, 1)
        XCTAssertEqual(contents.items[0].url.absoluteString, "https://example.com/path")
    }

    func testHTTPStringWithoutHostIsNotIngested() {
        for text in ["https://", "http: hello world", "https:///path"] {
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
            XCTAssertTrue(PasteboardIngest.read(from: pasteboard).isEmpty, text)
            XCTAssertFalse(PasteboardIngest.containsIngestiblePayload(on: pasteboard), text)
        }
    }

    func testVSCodeFileListAllMissingYieldsEmpty() {
        let missing = "file:///tmp/scatter-code-list-\(UUID().uuidString).swift"
        pasteboard.setData(Data(missing.utf8), forType: .vsCodeFileList)
        pasteboard.setString("https://example.com/", forType: .string)

        let contents = PasteboardIngest.read(from: pasteboard)
        XCTAssertTrue(contents.isEmpty, "Missing code/file-list paths must not fall through to http")
        XCTAssertTrue(contents.offeredFilePaths)
    }

    func testMissingFileURLsWithIconBitmapReportOfferedFilePaths() throws {
        let missing = URL(fileURLWithPath: "/tmp/scatter-missing-\(UUID().uuidString).txt")
        pasteboard.writeObjects([missing as NSURL])
        pasteboard.setData(try XCTUnwrap(Self.tinyPNGData()), forType: .png)

        let contents = PasteboardIngest.read(from: pasteboard)
        XCTAssertTrue(contents.isEmpty)
        XCTAssertTrue(contents.offeredFilePaths, "⌘V must beep, not save the icon bitmap")
    }

    func testBitmapOnlyPasteboardDoesNotReportFilePaths() throws {
        pasteboard.setData(try XCTUnwrap(Self.tinyPNGData()), forType: .png)

        let contents = PasteboardIngest.read(from: pasteboard)
        XCTAssertTrue(contents.isEmpty)
        XCTAssertFalse(contents.offeredFilePaths)
        XCTAssertNotNil(PasteboardIngest.imagePNGData(from: pasteboard))
    }

    func testCopyLinkRoundTripKeepsTitleAndURLText() {
        let url = URL(string: "https://example.com/docs")!
        XCTAssertTrue(PasteboardIngest.writeLink(url: url, title: "Docs", to: pasteboard))

        let contents = PasteboardIngest.read(from: pasteboard)
        XCTAssertEqual(contents.items.count, 1)
        XCTAssertEqual(contents.items[0].url.absoluteString, "https://example.com/docs")
        XCTAssertEqual(contents.items[0].title, "Docs")
        XCTAssertEqual(pasteboard.string(forType: .string), "https://example.com/docs")
        XCTAssertNil(pasteboard.string(forType: .internalItem))
        XCTAssertNil(pasteboard.string(forType: .fileURL))
        XCTAssertFalse(PasteboardIngest.containsLinkPresentationMetadata(on: pasteboard))

        let titles = pasteboard.propertyList(forType: .webURLsWithTitles) as? [[String]]
        XCTAssertEqual(titles, [["https://example.com/docs"], ["Docs"]])
    }

    func testCopyLinkOmitsTitleWhenNameIsTheURL() {
        let url = URL(string: "https://example.com/docs")!
        XCTAssertTrue(PasteboardIngest.writeLink(url: url, title: "  https://example.com/docs  ", to: pasteboard))

        let contents = PasteboardIngest.read(from: pasteboard)
        XCTAssertEqual(contents.items.count, 1)
        XCTAssertNil(contents.items[0].title)
        XCTAssertNil(pasteboard.string(forType: .urlName))
        XCTAssertNil(pasteboard.propertyList(forType: .webURLsWithTitles))
    }

    func testCopyLinkRejectsNonHTTP() {
        let url = URL(fileURLWithPath: "/tmp/not-a-link")
        XCTAssertFalse(PasteboardIngest.writeLink(url: url, title: "File", to: pasteboard))
        XCTAssertTrue(PasteboardIngest.read(from: pasteboard).isEmpty)
    }

    func testNonFileNonHTTPURLIsNotIngested() {
        pasteboard.writeObjects([URL(string: "vnc://host/")! as NSURL])
        XCTAssertTrue(PasteboardIngest.read(from: pasteboard).isEmpty)
    }

    func testFactoryRejectsNonFileNonHTTPURL() {
        // `vnc://host/` has path "/" — an existing folder — and must not become a folder tile.
        XCTAssertNil(LauncherItemFactory.makeItem(from: URL(string: "vnc://host/")!, at: .zero))
        XCTAssertNil(LauncherItemFactory.makeItem(from: URL(string: "https://")!, at: .zero))
    }

    func testExistingFileURLIsKept() {
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("scatter-ingest-\(UUID().uuidString).txt")
        XCTAssertNoThrow(try "ok".write(to: file, atomically: true, encoding: .utf8))
        defer { try? FileManager.default.removeItem(at: file) }

        pasteboard.writeObjects([file as NSURL])
        let contents = PasteboardIngest.read(from: pasteboard)
        XCTAssertEqual(contents.items.count, 1)
        XCTAssertEqual(
            contents.items[0].url.resolvingSymlinksInPath().path,
            file.resolvingSymlinksInPath().path
        )
    }

    func testFilePromiseWithPNGMaterializesManagedPaste() throws {
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("scatter-screenshot-\(UUID().uuidString).png")
        let png = try XCTUnwrap(Self.tinyPNGData())
        XCTAssertNoThrow(try png.write(to: temp))
        defer { try? FileManager.default.removeItem(at: temp) }

        pasteboard.writeObjects([temp as NSURL])
        pasteboard.setData(png, forType: .png)
        pasteboard.setString("public.png", forType: .promisedFileContentType)
        pasteboard.setData(Data([0x00]), forType: .filePromiseItemMetaData)

        XCTAssertTrue(PasteboardIngest.containsFilePromise(on: pasteboard))
        XCTAssertTrue(PasteboardIngest.canAcceptDrop(on: pasteboard))

        // Pure read still sees the temp path (drag-update must not write).
        let raw = PasteboardIngest.read(from: pasteboard)
        XCTAssertEqual(raw.items.count, 1)
        XCTAssertEqual(
            raw.items[0].url.resolvingSymlinksInPath().path,
            temp.resolvingSymlinksInPath().path
        )
        XCTAssertFalse(PastedImageStore.isManaged(raw.items[0].url))

        let materialized = PasteboardIngest.readMaterializingFilePromises(from: pasteboard)
        XCTAssertEqual(materialized.items.count, 1)
        let managed = materialized.items[0].url
        defer { PastedImageStore.removeIfManaged(managed) }
        XCTAssertTrue(PastedImageStore.isManaged(managed))
        XCTAssertNotEqual(
            managed.resolvingSymlinksInPath().path,
            temp.resolvingSymlinksInPath().path
        )
    }

    func testBrowserImageDragBecomesManagedPasteNotLink() throws {
        let png = try XCTUnwrap(Self.tinyPNGData())
        pasteboard.setString("https://example.com/cat.webp", forType: .URL)
        pasteboard.setData(png, forType: .png)
        pasteboard.setString("public.png", forType: .promisedFileContentType)
        pasteboard.setData(Data([0x00]), forType: .filePromiseItemMetaData)

        let contents = PasteboardIngest.readMaterializingFilePromises(from: pasteboard)
        XCTAssertEqual(contents.items.count, 1)
        let managed = contents.items[0].url
        defer { PastedImageStore.removeIfManaged(managed) }
        XCTAssertTrue(PastedImageStore.isManaged(managed))
        XCTAssertEqual(contents.materializedPastes, [managed])
    }

    func testFilePromiseWithDurableFileKeepsFile() throws {
        let file = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".scatter-durable-\(UUID().uuidString).png")
        let png = try XCTUnwrap(Self.tinyPNGData())
        try png.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }

        pasteboard.writeObjects([file as NSURL])
        pasteboard.setData(png, forType: .png)
        pasteboard.setData(Data([0x00]), forType: .filePromiseItemMetaData)

        let contents = PasteboardIngest.readMaterializingFilePromises(from: pasteboard)
        XCTAssertEqual(contents.items.map { $0.url.resolvingSymlinksInPath().path }, [file.resolvingSymlinksInPath().path])
        XCTAssertEqual(contents.materializedPastes, [])
    }

    func testPasteDirectoryIsNotIngested() throws {
        let pastes = AppIdentity.applicationSupportDirectory.appendingPathComponent("pasted-images", isDirectory: true)
        try FileManager.default.createDirectory(at: pastes, withIntermediateDirectories: true)
        pasteboard.writeObjects([pastes as NSURL])

        let contents = PasteboardIngest.read(from: pasteboard)
        XCTAssertTrue(contents.items.isEmpty)
        XCTAssertTrue(contents.offeredFilePaths)
        XCTAssertNil(LauncherItemFactory.makeItem(from: pastes, at: .zero))
    }

    func testFilePromiseFallbackRefusesTemporaryPromisePath() throws {
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("scatter-screenshot-fallback-\(UUID().uuidString).png")
        let png = try XCTUnwrap(Self.tinyPNGData())
        try png.write(to: temp)
        defer { try? FileManager.default.removeItem(at: temp) }

        pasteboard.writeObjects([temp as NSURL])
        pasteboard.setString("public.png", forType: .promisedFileContentType)
        pasteboard.setData(Data([0x00]), forType: .filePromiseItemMetaData)

        XCTAssertTrue(PasteboardIngest.containsFilePromise(on: pasteboard))
        let contents = PasteboardIngest.readMaterializingFilePromises(from: pasteboard)
        XCTAssertTrue(contents.items.isEmpty, "a /var/folders promise URL must not be bookmarked")
        XCTAssertTrue(contents.materializedPastes.isEmpty)
    }

    func testFilePromiseAbsentKeepsNormalFileURL() throws {
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("scatter-normal-\(UUID().uuidString).png")
        let png = try XCTUnwrap(Self.tinyPNGData())
        XCTAssertNoThrow(try png.write(to: file))
        defer { try? FileManager.default.removeItem(at: file) }

        pasteboard.writeObjects([file as NSURL])
        pasteboard.setData(png, forType: .png)

        XCTAssertFalse(PasteboardIngest.containsFilePromise(on: pasteboard))
        let contents = PasteboardIngest.readMaterializingFilePromises(from: pasteboard)
        XCTAssertEqual(contents.items.count, 1)
        XCTAssertEqual(
            contents.items[0].url.resolvingSymlinksInPath().path,
            file.resolvingSymlinksInPath().path
        )
        XCTAssertFalse(PastedImageStore.isManaged(contents.items[0].url))
    }

    private static func tinyPNGData() -> Data? {
        let image = NSImage(size: NSSize(width: 1, height: 1))
        image.lockFocus()
        NSColor.red.setFill()
        NSRect(x: 0, y: 0, width: 1, height: 1).fill()
        image.unlockFocus()
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }
}
