import XCTest
@testable import Scatter_Dev

final class ItemURLWeblocTests: XCTestCase {
    func testLongCyrillicTitleFitsFileNameByteLimit() {
        let title = String(repeating: "Привет мир ", count: 40)
        XCTAssertGreaterThan(title.count, 200)
        let name = ItemURLWebloc.sanitizedFileName(title: title, fallbackHost: nil)
        XCTAssertTrue(name.hasSuffix(".webloc"))
        XCTAssertLessThanOrEqual(name.utf8.count, 255)
    }

    func testTruncationKeepsWholeCharacters() {
        let text = "аб👍🏽"
        let truncated = ItemURLWebloc.truncated(text, toUTF8Bytes: 6)
        XCTAssertEqual(truncated, "аб")
        XCTAssertEqual(ItemURLWebloc.truncated(text, toUTF8Bytes: 100), text)
    }

    func testLongTitleEndingInWeblocGetsOneSuffix() {
        let title = String(repeating: "x", count: 300) + ".webloc"
        let name = ItemURLWebloc.sanitizedFileName(title: title, fallbackHost: nil)
        XCTAssertTrue(name.hasSuffix(".webloc"))
        XCTAssertFalse(name.dropLast(".webloc".count).hasSuffix(".webloc"))
        XCTAssertLessThanOrEqual(name.utf8.count, 255)
    }

    func testShortTitleIsUnchanged() {
        XCTAssertEqual(ItemURLWebloc.sanitizedFileName(title: "Docs", fallbackHost: nil), "Docs.webloc")
    }
}
