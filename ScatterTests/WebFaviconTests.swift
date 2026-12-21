import XCTest
@testable import Scatter_Dev

/// Candidate order only — pages without a manifest need no network.
final class WebFaviconTests: XCTestCase {
    private let page = URL(string: "https://example.com/page")!

    private func candidates(_ html: String?, finalURL: URL? = nil) async -> [String] {
        await WebFavicon.iconCandidates(
            html: html,
            pageURL: page,
            finalURL: finalURL ?? page,
            policy: WebLinkHTTP.FetchPolicy(pageURL: page)
        ).map(\.absoluteString)
    }

    func testSafariLikeOrder() async {
        let html = """
        <head>
        <meta property="og:image" content="/img/og-icon.png">
        <link rel="icon" href="/fav-16.png" sizes="16x16">
        <link rel="icon" href="/fav-32.png" sizes="32x32">
        <link rel="shortcut icon" href="/fav.png">
        <link rel="apple-touch-icon" href="/touch-120.png" sizes="120x120">
        <link rel="apple-touch-icon-precomposed" href="/touch-180.png" sizes="180x180">
        <link rel="mask-icon" href="/mask.png">
        <link rel="icon" href="/vector.svg">
        <link rel="icon" href="data:image/png;base64,AAAA">
        </head>
        """
        let result = await candidates(html)
        XCTAssertEqual(result, [
            "https://example.com/img/og-icon.png",
            "https://example.com/touch-180.png",
            "https://example.com/touch-120.png",
            "https://example.com/fav-32.png",
            "https://example.com/fav.png",
            "https://example.com/fav-16.png",
            "https://example.com/apple-touch-icon.png",
            "https://example.com/apple-touch-icon-precomposed.png",
            "https://example.com/favicon.ico",
        ])
    }

    func testWideShareCardIsNotAnIcon() async {
        let html = """
        <meta property="og:image" content="https://example.com/card.png">
        <meta property="og:image:width" content="1200">
        <meta property="og:image:height" content="630">
        """
        let result = await candidates(html)
        XCTAssertFalse(result.contains("https://example.com/card.png"))
    }

    func testRedirectAddsFallbacksForBothHosts() async {
        let result = await candidates(nil, finalURL: URL(string: "https://login.example.org/sso?next=1")!)
        XCTAssertEqual(result, [
            "https://example.com/apple-touch-icon.png",
            "https://example.com/apple-touch-icon-precomposed.png",
            "https://example.com/favicon.ico",
            "https://login.example.org/apple-touch-icon.png",
            "https://login.example.org/apple-touch-icon-precomposed.png",
            "https://login.example.org/favicon.ico",
        ])
    }
}
