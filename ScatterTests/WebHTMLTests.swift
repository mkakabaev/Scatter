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

    func testPageTitleFallsBackToOpenGraph() {
        let html = #"<head><meta property="og:title" content="Caf&eacute; &amp; Bar"></head>"#
        XCTAssertEqual(WebHTML.pageTitle(in: html), "Caf&eacute; & Bar")
    }
}
