import XCTest
@testable import Scatter_Dev

final class WebHTMLTests: XCTestCase {
    func testEntitiesDecodeOnce() {
        XCTAssertEqual(WebHTML.decodeHTMLEntities("Tom &amp;lt;3 &amp; Jerry"), "Tom &lt;3 & Jerry")
        XCTAssertEqual(WebHTML.decodeHTMLEntities("&lt;b&gt; &quot;x&quot; &#39;y&apos;"), "<b> \"x\" 'y'")
        XCTAssertEqual(WebHTML.decodeHTMLEntities("&#1055;&#x440;&#X438;"), "При")
    }

    func testUnknownOrInvalidEntitiesStayLiteral() {
        XCTAssertEqual(WebHTML.decodeHTMLEntities("&copy; &#xZZ; &#99999999;"), "&copy; &#xZZ; &#99999999;")
    }

    func testControlCharactersNeverReachTheTitle() {
        let title = WebHTML.pageTitle(in: "<title>A&#0;B&#x7;C</title>")
        XCTAssertEqual(title, "A B C")
    }

    func testPageTitleIsCapped() {
        let long = String(repeating: "x", count: 10_000)
        let title = WebHTML.pageTitle(in: "<title>\(long)</title>")
        XCTAssertEqual(title?.count, WebHTML.maxTitleLength)
    }

    // MARK: - Charset

    private static let russian = "Привет, мир"

    private func cp1251Page(head: String = "") throws -> Data {
        try XCTUnwrap("<html><head>\(head)<title>\(Self.russian)</title></head></html>".data(using: .windowsCP1251))
    }

    func testMetaCharsetPicksTheEncoding() throws {
        let html = WebHTML.decode(try cp1251Page(head: #"<meta charset="windows-1251">"#))
        XCTAssertEqual(html.flatMap(WebHTML.pageTitle(in:)), Self.russian)
    }

    func testHTTPEquivCharsetPicksTheEncoding() throws {
        let page = try cp1251Page(head: #"<meta http-equiv="Content-Type" content="text/html; charset=windows-1251">"#)
        XCTAssertEqual(WebHTML.decode(page).flatMap(WebHTML.pageTitle(in:)), Self.russian)
    }

    func testContentTypeCharsetUsedWithoutMeta() throws {
        let html = WebHTML.decode(try cp1251Page(), contentTypeCharset: "cp1251")
        XCTAssertEqual(html.flatMap(WebHTML.pageTitle(in:)), Self.russian)
    }

    func testUndeclaredNonUTF8FallsBackToCP1251() throws {
        XCTAssertEqual(WebHTML.decode(try cp1251Page()).flatMap(WebHTML.pageTitle(in:)), Self.russian)
    }

    func testUTF8CutMidCharacterStaysUTF8() throws {
        let full = Data("<title>\(Self.russian)</title><p>Ж".utf8)
        let html = try XCTUnwrap(WebHTML.decode(full.dropLast()))
        XCTAssertEqual(WebHTML.pageTitle(in: html), Self.russian)
    }

    func testPageTitleFallsBackToOpenGraph() {
        let html = #"<head><meta property="og:title" content="Caf&eacute; &amp; Bar"></head>"#
        XCTAssertEqual(WebHTML.pageTitle(in: html), "Caf&eacute; & Bar")
    }
}
