import AppKit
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

    func testHTTPStringIsIngestedWhenNoFileURLs() {
        pasteboard.setString("https://example.com/path", forType: .string)

        let contents = PasteboardIngest.read(from: pasteboard)
        XCTAssertEqual(contents.items.count, 1)
        XCTAssertEqual(contents.items[0].url.absoluteString, "https://example.com/path")
    }

    func testVSCodeFileListAllMissingYieldsEmpty() {
        let missing = "file:///tmp/scatter-code-list-\(UUID().uuidString).swift"
        let type = NSPasteboard.PasteboardType("code/file-list")
        pasteboard.setData(Data(missing.utf8), forType: type)
        pasteboard.setString("https://example.com/", forType: .string)

        let contents = PasteboardIngest.read(from: pasteboard)
        XCTAssertTrue(contents.isEmpty, "Missing code/file-list paths must not fall through to http")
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
