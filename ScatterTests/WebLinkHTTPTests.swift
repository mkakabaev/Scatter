import AppKit
import XCTest
@testable import Scatter_Dev

final class WebLinkHTTPTests: XCTestCase {
    func testFetchPolicyClassifiesLocalHosts() {
        let local = [
            "localhost", "127.0.0.1", "10.1.2.3", "172.16.0.1", "172.31.255.255", "192.168.1.1",
            "169.254.169.254", "100.64.0.1", "0.0.0.0", "::1", "[::1]", "fe80::1", "fd00::1",
            "::ffff:192.168.0.1", "router", "printer.local", "nas.lan", "dev.localhost", "2130706433",
        ]
        for host in local {
            XCTAssertTrue(WebLinkHTTP.FetchPolicy.isLocal(host: host), host)
        }
        let remote = [
            "example.com", "8.8.8.8", "172.32.0.1", "100.128.0.1", "2606:4700::1111", "1e100.net",
            "::ffff:8.8.8.8", "2002:0808:0808::1",
        ]
        for host in remote {
            XCTAssertFalse(WebLinkHTTP.FetchPolicy.isLocal(host: host), host)
        }
        let embeddedLocal = ["::127.0.0.1", "64:ff9b::127.0.0.1", "2002:7f00:1::1", "2002:c0a8:1::"]
        for host in embeddedLocal {
            XCTAssertTrue(WebLinkHTTP.FetchPolicy.isLocal(host: host), host)
        }
    }

    func testFetchPolicyKeepsPublicPagesOffLocalHosts() throws {
        let policy = WebLinkHTTP.FetchPolicy(
            pageURL: try XCTUnwrap(URL(string: "https://example.com/")),
            resolveAddresses: { _ in ["1.1.1.1"] }
        )
        XCTAssertTrue(policy.permits(try XCTUnwrap(URL(string: "https://cdn.example.com/icon.png"))))
        XCTAssertFalse(policy.permits(try XCTUnwrap(URL(string: "http://192.168.1.1/favicon.ico"))))
        XCTAssertFalse(policy.permits(try XCTUnwrap(URL(string: "http://[::1]:8080/icon.png"))))
        XCTAssertFalse(policy.permits(try XCTUnwrap(URL(string: "file:///etc/hosts"))))

        let localPolicy = WebLinkHTTP.FetchPolicy(pageURL: try XCTUnwrap(URL(string: "http://localhost:3000/")))
        XCTAssertTrue(localPolicy.permits(try XCTUnwrap(URL(string: "http://127.0.0.1:3000/favicon.ico"))))
    }

    func testFetchPolicyRefusesHostnameResolvingToLoopbackUnlessPageIsLocal() throws {
        let resolve: @Sendable (String) -> [String] = { host in
            host == "rebind.example" ? ["127.0.0.1"] : ["1.1.1.1"]
        }
        let policy = WebLinkHTTP.FetchPolicy(
            pageURL: try XCTUnwrap(URL(string: "https://example.com/")),
            resolveAddresses: resolve
        )
        XCTAssertFalse(policy.permits(try XCTUnwrap(URL(string: "https://rebind.example/icon.png"))))

        let unresolved = WebLinkHTTP.FetchPolicy(
            pageURL: try XCTUnwrap(URL(string: "https://example.com/")),
            resolveAddresses: { _ in [] }
        )
        XCTAssertFalse(unresolved.permits(try XCTUnwrap(URL(string: "https://cdn.example.com/icon.png"))))

        let localPolicy = WebLinkHTTP.FetchPolicy(
            pageURL: try XCTUnwrap(URL(string: "http://localhost:3000/")),
            resolveAddresses: resolve
        )
        XCTAssertTrue(localPolicy.permits(try XCTUnwrap(URL(string: "https://rebind.example/icon.png"))))
    }

    func testFetchPolicyRefusesDowngradeRedirects() throws {
        let policy = WebLinkHTTP.FetchPolicy(
            pageURL: try XCTUnwrap(URL(string: "https://example.com/")),
            resolveAddresses: { _ in ["1.1.1.1"] }
        )
        let secure = try XCTUnwrap(URL(string: "https://example.com/a"))
        XCTAssertFalse(policy.permitsRedirect(from: secure, to: try XCTUnwrap(URL(string: "http://example.com/b"))))
        XCTAssertTrue(policy.permitsRedirect(from: secure, to: try XCTUnwrap(URL(string: "https://www.example.com/b"))))
        XCTAssertFalse(policy.permitsRedirect(from: secure, to: try XCTUnwrap(URL(string: "https://10.0.0.1/b"))))
    }

    func testCollectReturnsWholeBodyAtLimit() async throws {
        let body = Data(repeating: 7, count: 64)
        let data = try await WebLinkHTTP.collect(CountingBytes(count: 64), limit: 64)
        XCTAssertEqual(data, body)
    }

    func testCollectRejectsBodyOverLimitInsteadOfTruncating() async throws {
        let data = try await WebLinkHTTP.collect(CountingBytes(count: 65), limit: 64)
        XCTAssertNil(data)
    }

    func testCollectStopsReadingOnceOverLimit() async throws {
        let bytes = CountingBytes(count: 10_000)
        let data = try await WebLinkHTTP.collect(bytes, limit: 16)
        XCTAssertNil(data)
        XCTAssertEqual(bytes.reads.value, 17)
    }

    func testRenderedPNGDownscalesLargeIcon() async throws {
        let png = try makePNG(width: 1024, height: 1024)
        let result = await WebFavicon.renderedPNG(from: png)
        let rendered = try XCTUnwrap(result)
        XCTAssertEqual(rendered.sourceSide, 1024)
        let image = try XCTUnwrap(NSBitmapImageRep(data: rendered.png))
        XCTAssertEqual(max(image.pixelsWide, image.pixelsHigh), IconMetrics.maxStoredPixels)
    }

    func testRenderedPNGKeepsSmallIconSize() async throws {
        let png = try makePNG(width: 32, height: 32)
        let result = await WebFavicon.renderedPNG(from: png)
        let rendered = try XCTUnwrap(result)
        let image = try XCTUnwrap(NSBitmapImageRep(data: rendered.png))
        XCTAssertEqual(image.pixelsWide, 32)
        XCTAssertEqual(image.pixelsHigh, 32)
    }

    func testImageLinkIconIsSquareCroppedLikeFileThumbnails() throws {
        let png = try makePNG(width: 280, height: 186)
        let square = try XCTUnwrap(FileThumbnailGenerator.squarePNGData(fromImageData: png))
        let image = try XCTUnwrap(NSBitmapImageRep(data: square))
        XCTAssertEqual(image.pixelsWide, 186)
        XCTAssertEqual(image.pixelsHigh, 186)
    }

    func testRenderedPNGRejectsOversizedSource() async throws {
        let png = try makePNG(width: WebFavicon.maxSourcePixels + 1, height: 1)
        let result = await WebFavicon.renderedPNG(from: png)
        XCTAssertNil(result)
    }

    private func makePNG(width: Int, height: Int) throws -> Data {
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: height,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    }
}

private final class Counter: @unchecked Sendable {
    var value = 0
}

/// `count` bytes of 7; counts every element handed out.
private struct CountingBytes: AsyncSequence {
    typealias Element = UInt8
    let count: Int
    let reads = Counter()

    struct AsyncIterator: AsyncIteratorProtocol {
        let count: Int
        let reads: Counter
        mutating func next() async -> UInt8? {
            guard reads.value < count else { return nil }
            reads.value += 1
            return 7
        }
    }

    func makeAsyncIterator() -> AsyncIterator {
        AsyncIterator(count: count, reads: reads)
    }
}
