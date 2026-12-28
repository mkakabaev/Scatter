import AppKit
import XCTest
@testable import Scatter_Dev

final class CanvasItemToolTipTests: XCTestCase {
    private var createdManagedURLs: [URL] = []
    private var createdTempURLs: [URL] = []

    override func tearDown() {
        for url in createdManagedURLs {
            try? FileManager.default.removeItem(at: url)
        }
        createdManagedURLs.removeAll()
        for url in createdTempURLs {
            try? FileManager.default.removeItem(at: url)
        }
        createdTempURLs.removeAll()
        super.tearDown()
    }

    func testManagedPasteTooltipIncludesPixelAndByteSize() throws {
        let png = try XCTUnwrap(Self.pngData(width: 32, height: 16))
        let url = try XCTUnwrap(PastedImageStore.savePNG(png))
        createdManagedURLs.append(url)
        let item = pasteItem(url: url, name: "Shot")

        let tooltip = CanvasItemToolTip.string(for: item)
        let bytes = try XCTUnwrap(
            (try url.resourceValues(forKeys: [.fileSizeKey])).fileSize
        )
        let sizeText = ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)

        XCTAssertEqual(tooltip, "Shot\n32 × 16 · PNG · \(sizeText)")
        XCTAssertEqual(CanvasItemToolTip.pasteSubtitle(for: item), "32 × 16 · PNG · \(sizeText)")
    }

    func testManagedJPEGPasteTooltipIncludesJPEGType() throws {
        let jpeg = try XCTUnwrap(Self.jpegData(width: 20, height: 10))
        let url = try XCTUnwrap(PastedImageStore.save(jpeg, fileExtension: "jpeg"))
        createdManagedURLs.append(url)
        let item = pasteItem(url: url, name: "Photo")

        let tooltip = CanvasItemToolTip.string(for: item)
        let bytes = try XCTUnwrap(
            (try url.resourceValues(forKeys: [.fileSizeKey])).fileSize
        )
        let sizeText = ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)

        XCTAssertEqual(tooltip, "Photo\n20 × 10 · JPEG · \(sizeText)")
    }

    func testManagedRetinaPasteTooltipIncludesDPI() throws {
        let png = try XCTUnwrap(Self.pngData(width: 32, height: 16, dpi: 144))
        let url = try XCTUnwrap(PastedImageStore.savePNG(png))
        createdManagedURLs.append(url)
        let item = pasteItem(url: url, name: "Shot")

        let tooltip = CanvasItemToolTip.string(for: item)
        let bytes = try XCTUnwrap(
            (try url.resourceValues(forKeys: [.fileSizeKey])).fileSize
        )
        let sizeText = ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)

        XCTAssertEqual(tooltip, "Shot\n32 × 16 · PNG · 144 DPI · \(sizeText)")
        XCTAssertEqual(CanvasItemToolTip.pasteSubtitle(for: item), "32 × 16 · PNG · 144 DPI · \(sizeText)")
    }

    func testManagedWebPPasteTooltipIncludesWebPType() throws {
        let webp = try XCTUnwrap(Data(base64Encoded: "UklGRiIAAABXRUJQVlA4IBYAAAAwAQCdASoBAAEADsD+JaQAA3AAAAAA"))
        let url = try XCTUnwrap(PastedImageStore.save(webp, fileExtension: "webp"))
        createdManagedURLs.append(url)
        let item = pasteItem(url: url, name: "Cat")

        let tooltip = CanvasItemToolTip.string(for: item)
        let bytes = try XCTUnwrap(
            (try url.resourceValues(forKeys: [.fileSizeKey])).fileSize
        )
        let sizeText = ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)

        XCTAssertTrue(tooltip.hasPrefix("Cat\n"), tooltip)
        XCTAssertTrue(tooltip.contains(" · WEBP · "), tooltip)
        XCTAssertTrue(tooltip.hasSuffix(sizeText), tooltip)
    }

    func testUnmanagedImageKeepsDisplayNameOnly() throws {
        let png = try XCTUnwrap(Self.pngData(width: 8, height: 8))
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("scatter-tooltip-\(UUID().uuidString).png")
        try png.write(to: url)
        createdTempURLs.append(url)
        let item = LauncherItem(
            kind: .file,
            urlString: url.absoluteString,
            displayName: "Photo",
            position: .zero
        )

        XCTAssertFalse(PastedImageStore.isManaged(url))
        XCTAssertEqual(CanvasItemToolTip.string(for: item), "Photo")
        XCTAssertNil(CanvasItemToolTip.pasteSubtitle(for: item))
    }

    func testMissingPasteFallsBackToDisplayName() {
        let missing = AppIdentity.applicationSupportDirectory
            .appendingPathComponent("pasted-images", isDirectory: true)
            .appendingPathComponent("gone-\(UUID().uuidString).png")
        let item = LauncherItem(
            kind: .file,
            urlString: missing.absoluteString,
            displayName: "Gone",
            position: .zero
        )

        XCTAssertEqual(CanvasItemToolTip.string(for: item), "Gone")
    }

    func testUnreadableManagedPasteFallsBackToDisplayName() throws {
        let url = try XCTUnwrap(PastedImageStore.savePNG(Data([0x00, 0x01, 0x02, 0x03])))
        createdManagedURLs.append(url)
        let item = pasteItem(url: url, name: "Broken")

        XCTAssertEqual(CanvasItemToolTip.string(for: item), "Broken")
    }

    func testNonFileItemKeepsDisplayName() {
        let item = LauncherItem(
            kind: .url,
            urlString: "https://example.com/",
            displayName: "Example",
            position: .zero
        )
        XCTAssertEqual(CanvasItemToolTip.string(for: item), "Example")
    }

    private func pasteItem(url: URL, name: String) -> LauncherItem {
        LauncherItem(
            kind: .file,
            bookmarkData: MinimalBookmark.data(for: url),
            urlString: url.absoluteString,
            displayName: name,
            position: .zero
        )
    }

    private static func pngData(width: Int, height: Int, dpi: CGFloat? = nil) -> Data? {
        guard let rep = bitmapRep(width: width, height: height, dpi: dpi) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }

    private static func jpegData(width: Int, height: Int) -> Data? {
        guard let rep = bitmapRep(width: width, height: height, dpi: nil) else { return nil }
        return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.8])
    }

    private static func bitmapRep(width: Int, height: Int, dpi: CGFloat?) -> NSBitmapImageRep? {
        guard let rep = NSBitmapImageRep(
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
        ) else { return nil }
        if let dpi, dpi > 0 {
            let scale = dpi / 72
            rep.size = NSSize(width: CGFloat(width) / scale, height: CGFloat(height) / scale)
        }
        return rep
    }
}
