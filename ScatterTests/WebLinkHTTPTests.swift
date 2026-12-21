import AppKit
import XCTest
@testable import Scatter_Dev

final class WebLinkHTTPTests: XCTestCase {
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
        XCTAssertEqual(max(image.pixelsWide, image.pixelsHigh), WebFavicon.maxIconPixels)
    }

    func testRenderedPNGKeepsSmallIconSize() async throws {
        let png = try makePNG(width: 32, height: 32)
        let result = await WebFavicon.renderedPNG(from: png)
        let rendered = try XCTUnwrap(result)
        let image = try XCTUnwrap(NSBitmapImageRep(data: rendered.png))
        XCTAssertEqual(image.pixelsWide, 32)
        XCTAssertEqual(image.pixelsHigh, 32)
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
