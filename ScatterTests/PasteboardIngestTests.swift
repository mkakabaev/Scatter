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

    func testVSCodeFileListAllMissingYieldsEmpty() {
        let missing = "file:///tmp/scatter-code-list-\(UUID().uuidString).swift"
        pasteboard.setData(Data(missing.utf8), forType: .vsCodeFileList)
        pasteboard.setString("https://example.com/", forType: .string)

        let contents = PasteboardIngest.read(from: pasteboard)
        XCTAssertTrue(contents.isEmpty, "Missing code/file-list paths must not fall through to http")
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
}
