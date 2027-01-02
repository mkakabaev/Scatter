import AppKit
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

    func testWriteHidesExtensionWithoutStampingIcon() throws {
        let package = try makePackage()
        defer { package.cleanup() }
        let control = try makePackage(title: "Other", page: "https://example.com/other", iconPNGData: .some(nil))
        defer { control.cleanup() }

        XCTAssertTrue(FileManager.default.fileExists(atPath: package.weblocFileURL.path))
        XCTAssertTrue(hasHiddenExtension(package.weblocFileURL))
        XCTAssertEqual(
            iconTIFF(package.weblocFileURL),
            iconTIFF(control.weblocFileURL),
            "drag-start write must not stamp a favicon"
        )
    }

    func testStampAppliesIconAndKeepsHiddenExtension() throws {
        let package = try makePackage()
        defer { package.cleanup() }
        let before = iconTIFF(package.weblocFileURL)

        package.stampIcon()

        XCTAssertTrue(hasHiddenExtension(package.weblocFileURL), "stamp must not leave .webloc visible")
        XCTAssertNotEqual(iconTIFF(package.weblocFileURL), before, "deferred stamp should apply the favicon")
        XCTAssertEqual(customIconFlag(package.weblocFileURL), true)
    }

    func testStampCapsIconFamilyAtSourcePixelsAndOmits1024() throws {
        let package = try makePackage(iconPNGData: try makePNG(width: 600, height: 600))
        defer { package.cleanup() }

        package.stampIcon()

        let members = try icnsMembers(package.weblocFileURL)
        XCTAssertFalse(members.isEmpty)
        XCTAssertFalse(members.contains(where: { $0.type == "ic10" }), "256@2 cap must omit the 1024 px member")
        XCTAssertLessThanOrEqual(members.map(\.side).max() ?? 0, 512)
        XCTAssertTrue(members.contains(where: { $0.side == 512 }))
    }

    func testStampDoesNotUpscaleASmallFavicon() throws {
        let package = try makePackage(iconPNGData: try makePNG(width: 32, height: 32))
        defer { package.cleanup() }

        package.stampIcon()

        let members = try icnsMembers(package.weblocFileURL)
        XCTAssertEqual(members.map(\.side).max(), 32)
        XCTAssertFalse(members.contains(where: { $0.side > 32 }))
    }

    func testStampWithoutIconLeavesTheFileUnchanged() throws {
        let package = try makePackage(iconPNGData: .some(nil))
        defer { package.cleanup() }
        let before = iconTIFF(package.weblocFileURL)

        package.stampIcon()

        XCTAssertTrue(hasHiddenExtension(package.weblocFileURL))
        XCTAssertEqual(iconTIFF(package.weblocFileURL), before)
        XCTAssertNotEqual(customIconFlag(package.weblocFileURL), true)
    }

    private func makePackage(
        title: String = "Docs",
        page: String = "https://example.com/docs",
        iconPNGData: Data?? = nil
    ) throws -> ItemURLWebloc {
        let pageURL = try XCTUnwrap(URL(string: page))
        let png: Data?
        if let iconPNGData {
            png = iconPNGData
        } else {
            png = try makePNG(width: 32, height: 32)
        }
        return try XCTUnwrap(
            ItemURLWebloc.make(
                itemID: UUID(),
                pageURL: pageURL,
                title: title,
                iconPNGData: png
            )
        )
    }

    private func hasHiddenExtension(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.hasHiddenExtensionKey]).hasHiddenExtension) == true
    }

    private func iconTIFF(_ url: URL) -> Data? {
        NSWorkspace.shared.icon(forFile: url.path).tiffRepresentation
    }

    private func customIconFlag(_ url: URL) -> Bool? {
        url.path.withCString { cPath in
            var info = [UInt8](repeating: 0, count: 32)
            let size = getxattr(cPath, "com.apple.FinderInfo", &info, info.count, 0, 0)
            guard size >= 10 else { return false }
            let flags = UInt16(info[8]) << 8 | UInt16(info[9])
            return flags & 0x0400 != 0
        }
    }

    private func icnsMembers(_ url: URL) throws -> [(type: String, side: Int)] {
        let fork = url.path.withCString { cPath -> Data in
            let size = getxattr(cPath, "com.apple.ResourceFork", nil, 0, 0, 0)
            XCTAssertGreaterThan(size, 0, "stamped webloc must carry a custom-icon resource fork")
            var data = Data(count: max(size, 0))
            let bufferCount = data.count
            let read = data.withUnsafeMutableBytes { buffer in
                getxattr(cPath, "com.apple.ResourceFork", buffer.baseAddress, bufferCount, 0, 0)
            }
            XCTAssertEqual(read, size)
            return data
        }
        let marker = Data("icns".utf8)
        let start = try XCTUnwrap(fork.range(of: marker)?.lowerBound)
        let declared = Int(fork[start + 4]) << 24
            | Int(fork[start + 5]) << 16
            | Int(fork[start + 6]) << 8
            | Int(fork[start + 7])
        var offset = start + 8
        let end = min(fork.count, start + declared)
        var members: [(type: String, side: Int)] = []
        let sides: [String: Int] = [
            "icp4": 16, "ic11": 32, "ic12": 64, "ic07": 128, "ic08": 256, "ic09": 512, "ic10": 1024,
        ]
        while offset + 8 <= end {
            let type = String(bytes: fork[offset..<(offset + 4)], encoding: .ascii) ?? ""
            let size = Int(fork[offset + 4]) << 24
                | Int(fork[offset + 5]) << 16
                | Int(fork[offset + 6]) << 8
                | Int(fork[offset + 7])
            if let side = sides[type] {
                members.append((type, side))
            }
            guard size >= 8 else { break }
            offset += size
        }
        return members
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
        NSColor.systemRed.setFill()
        NSBezierPath(rect: NSRect(x: 0, y: 0, width: width, height: height)).fill()
        NSGraphicsContext.restoreGraphicsState()
        return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    }
}
