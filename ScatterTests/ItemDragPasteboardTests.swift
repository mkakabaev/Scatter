import AppKit
import XCTest
@testable import Scatter_Dev

final class ItemDragPasteboardTests: XCTestCase {
    private var managedURLs: [URL] = []

    override func tearDown() {
        for url in managedURLs {
            try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
            try? FileManager.default.removeItem(at: url)
        }
        managedURLs.removeAll()
        super.tearDown()
    }

    func testManagedPasteDragOffersTempCopyNotLivePath() throws {
        let live = try makeManagedPaste()
        let item = fileItem(at: live)
        let writer = ItemDragPasteboard.makeDragWriter(itemID: item.id, item: item)
        let pbItem = try XCTUnwrap(writer.pasteboardWriter as? NSPasteboardItem)

        XCTAssertTrue(writer.allowsExternalCopy)
        XCTAssertEqual(pbItem.string(forType: .internalItem), item.id.uuidString)
        let offered = try XCTUnwrap(pbItem.string(forType: .fileURL).flatMap(URL.init(string:)))
        XCTAssertFalse(PastedImageStore.isManaged(offered), "live pasted-images path must never be on the pasteboard")
        XCTAssertNotEqual(offered.resolvingSymlinksInPath().path, live.resolvingSymlinksInPath().path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: offered.path))

        let cleanup = try XCTUnwrap(writer.cleanupAfterDrag)
        cleanup()
        XCTAssertFalse(FileManager.default.fileExists(atPath: offered.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: live.path), "cleanup never touches the owned file")
    }

    func testManagedPasteWithoutTempCopyStaysPrivateOnly() throws {
        let live = try makeManagedPaste()
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: live.path)
        if let temp = PastedImageStore.makeDragTempCopy(of: live) {
            PastedImageStore.cleanupDragTempCopy(temp)
            throw XCTSkip("could not make the temp copy fail on this volume")
        }

        let item = fileItem(at: live)
        let writer = ItemDragPasteboard.makeDragWriter(itemID: item.id, item: item)
        let pbItem = try XCTUnwrap(writer.pasteboardWriter as? NSPasteboardItem)
        XCTAssertFalse(writer.allowsExternalCopy, "no external copy when the temp copy fails")
        XCTAssertNil(pbItem.string(forType: .fileURL), "never fall back to the live path")
        XCTAssertNil(writer.cleanupAfterDrag)
        XCTAssertEqual(pbItem.string(forType: .internalItem), item.id.uuidString)
    }

    func testURLDragOffersTempWeblocAndDefersFaviconStamp() throws {
        let png = try makePNG(width: 32, height: 32)
        let item = LauncherItem(
            kind: .url,
            urlString: "https://example.com/docs",
            displayName: "Docs",
            position: .zero,
            iconPNGData: png
        )
        let writer = ItemDragPasteboard.makeDragWriter(itemID: item.id, item: item)
        let cleanup = try XCTUnwrap(writer.cleanupAfterDrag)

        let pbItem = try XCTUnwrap(writer.pasteboardWriter as? NSPasteboardItem)
        XCTAssertTrue(writer.allowsExternalCopy)
        XCTAssertEqual(pbItem.string(forType: .internalItem), item.id.uuidString)
        let offered = try XCTUnwrap(pbItem.string(forType: .fileURL).flatMap(URL.init(string:)))
        XCTAssertTrue(FileManager.default.fileExists(atPath: offered.path), "temp webloc is on the pasteboard at drag start")
        XCTAssertTrue(offered.path.contains("scatter-webloc-"), "Finder file must be the temp webloc")
        XCTAssertFalse(
            offered.path.hasPrefix(AppIdentity.applicationSupportDirectory.path),
            "live library paths are never offered"
        )
        XCTAssertEqual(offered.pathExtension, "webloc")
        XCTAssertNotNil(writer.stampWeblocIcon, "favicon stamp waits until the session leaves Scatter")
        XCTAssertNotNil(writer.beginWeblocIconPreparation)

        let before = NSWorkspace.shared.icon(forFile: offered.path).tiffRepresentation
        writer.beginWeblocIconPreparation?()
        writer.stampWeblocIcon?()
        XCTAssertNotEqual(
            NSWorkspace.shared.icon(forFile: offered.path).tiffRepresentation,
            before,
            "leave-app stamp applies the tile favicon"
        )
        XCTAssertEqual(
            try offered.resourceValues(forKeys: [.hasHiddenExtensionKey]).hasHiddenExtension,
            true
        )

        cleanup()
        XCTAssertFalse(FileManager.default.fileExists(atPath: offered.path))
    }

    func testURLDragWithoutFaviconHasNoStampHook() throws {
        let item = LauncherItem(
            kind: .url,
            urlString: "https://example.com/plain",
            displayName: "Plain",
            position: .zero
        )
        let writer = ItemDragPasteboard.makeDragWriter(itemID: item.id, item: item)
        let cleanup = try XCTUnwrap(writer.cleanupAfterDrag)

        XCTAssertTrue(writer.allowsExternalCopy)
        XCTAssertNil(writer.stampWeblocIcon)
        XCTAssertNil(writer.beginWeblocIconPreparation)
        let pbItem = try XCTUnwrap(writer.pasteboardWriter as? NSPasteboardItem)
        let offered = try XCTUnwrap(pbItem.string(forType: .fileURL).flatMap(URL.init(string:)))
        XCTAssertTrue(FileManager.default.fileExists(atPath: offered.path))
        cleanup()
    }

    func testUnmanagedFileOffersItsOwnPath() throws {
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("scatter-drag-\(UUID().uuidString).txt")
        try "ok".write(to: file, atomically: true, encoding: .utf8)
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }

        let item = fileItem(at: file)
        let writer = ItemDragPasteboard.makeDragWriter(itemID: item.id, item: item)
        let pbItem = try XCTUnwrap(writer.pasteboardWriter as? NSPasteboardItem)
        XCTAssertTrue(writer.allowsExternalCopy)
        let offered = try XCTUnwrap(pbItem.string(forType: .fileURL).flatMap(URL.init(string:)))
        XCTAssertEqual(offered.resolvingSymlinksInPath().path, file.resolvingSymlinksInPath().path)
        XCTAssertNil(writer.cleanupAfterDrag)
    }

    private func makeManagedPaste() throws -> URL {
        let url = try XCTUnwrap(PastedImageStore.savePNG(Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])))
        managedURLs.append(url)
        XCTAssertTrue(PastedImageStore.isManaged(url))
        return url
    }

    private func fileItem(at url: URL) -> LauncherItem {
        LauncherItem(
            kind: .file,
            bookmarkData: MinimalBookmark.data(for: url),
            urlString: url.absoluteString,
            displayName: url.deletingPathExtension().lastPathComponent,
            position: .zero
        )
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
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.systemBlue.setFill()
        NSBezierPath(rect: NSRect(x: 0, y: 0, width: width, height: height)).fill()
        NSGraphicsContext.restoreGraphicsState()
        return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    }
}

@MainActor
final class SidebarDropTargetTests: XCTestCase {
    private let top = UUID()
    private let middle = UUID()
    private let bottom = UUID()

    /// Screen coordinates (Y up): rows 20 tall with a 10pt gap between them.
    private var frames: [(id: UUID, frame: CGRect)] {
        [
            (top, CGRect(x: 0, y: 100, width: 200, height: 20)),
            (middle, CGRect(x: 0, y: 70, width: 200, height: 20)),
            (bottom, CGRect(x: 0, y: 40, width: 200, height: 20)),
        ]
    }

    private func target(_ x: CGFloat, _ y: CGFloat) -> UUID? {
        ItemDragSessionController.collectionID(atScreenPoint: CGPoint(x: x, y: y), rowFrames: frames)
    }

    func testPointInsideRowHitsThatRow() {
        XCTAssertEqual(target(50, 110), top)
        XCTAssertEqual(target(50, 80), middle)
        XCTAssertEqual(target(50, 45), bottom)
    }

    func testGapBetweenRowsGoesToNearerNeighbor() {
        // Gap between top (minY 100) and middle (maxY 90) splits at 95.
        XCTAssertEqual(target(50, 97), top)
        XCTAssertEqual(target(50, 93), middle)
        XCTAssertEqual(target(50, 95), top, "the midpoint belongs to the row above")
    }

    func testChromeAboveFirstAndBelowLastRowMisses() {
        XCTAssertNil(target(50, 125))
        XCTAssertNil(target(50, 35))
    }

    func testOutsideRowColumnMisses() {
        XCTAssertNil(target(-5, 97))
        XCTAssertNil(target(205, 80))
    }

    func testNoRowsMisses() {
        XCTAssertNil(ItemDragSessionController.collectionID(atScreenPoint: .zero, rowFrames: []))
    }
}
