import AppKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Builds a grid-look `.icns` for a URL webloc and writes it as the file’s custom icon.
enum ItemURLWeblocIcon {
    /// Largest custom-icon canvas. Matches stored favicon pixels (`IconMetrics.maxStoredPixels`).
    static let maxPixelSide = IconMetrics.maxStoredPixels

    /// Standard icns members, unique pixel sizes only. 512 is 256 pt @2x; 1024 is omitted.
    private static let members: [(type: String, side: Int)] = [
        ("icp4", 16),
        ("ic11", 32),
        ("ic12", 64),
        ("ic07", 128),
        ("ic08", 256),
        ("ic09", 512),
    ]

    /// Canvas side for this favicon: source pixels, never above `maxPixelSide`, never upscaled.
    static func canvasPixelSide(forPNG pngData: Data) -> Int? {
        guard let source = CGImageSourceCreateWithData(pngData as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = intValue(properties[kCGImagePropertyPixelWidth]),
              let height = intValue(properties[kCGImagePropertyPixelHeight]),
              width >= 1, height >= 1
        else { return nil }
        return min(max(width, height), maxPixelSide)
    }

    /// `.icns` bytes from a grid-framed master. Members larger than `maxPixels` are omitted.
    static func icnsData(from master: CGImage, maxPixels: Int) -> Data? {
        let cap = min(maxPixels, maxPixelSide)
        var body = Data()
        for member in members where member.side <= cap {
            guard let scaled = scaled(master, side: member.side),
                  let payload = pngData(from: scaled)
            else { return nil }
            appendChunk(&body, type: member.type, payload: payload)
        }
        guard !body.isEmpty else { return nil }
        var out = Data("icns".utf8)
        var total = UInt32(body.count + 8).bigEndian
        withUnsafeBytes(of: &total) { out.append(contentsOf: $0) }
        out.append(body)
        return out
    }

    /// Write `icns` as the custom icon resource and set the Finder custom-icon flag.
    static func assign(_ icns: Data, to fileURL: URL) -> Bool {
        let fork = resourceFork(containingICNS: icns)
        let path = fileURL.path
        let wroteFork = path.withCString { cPath in
            fork.withUnsafeBytes { buffer in
                setxattr(cPath, "com.apple.ResourceFork", buffer.baseAddress, fork.count, 0, 0) == 0
            }
        }
        guard wroteFork else { return false }
        return setCustomIconFlag(at: path)
    }

    private static func scaled(_ image: CGImage, side: Int) -> CGImage? {
        guard let context = CGContext(
            data: nil,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        context.clear(CGRect(x: 0, y: 0, width: side, height: side))
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        return context.makeImage()
    }

    private static func pngData(from image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    private static func appendChunk(_ out: inout Data, type: String, payload: Data) {
        out.append(contentsOf: type.utf8)
        var length = UInt32(payload.count + 8).bigEndian
        withUnsafeBytes(of: &length) { out.append(contentsOf: $0) }
        out.append(payload)
    }

    /// Classic resource fork with one `icns` resource, id -16455 (`kCustomIconResource`).
    private static func resourceFork(containingICNS icns: Data) -> Data {
        var dataSection = Data()
        dataSection.append(be32(UInt32(icns.count)))
        dataSection.append(icns)
        if dataSection.count % 2 == 1 { dataSection.append(0) }

        let dataOffset: UInt32 = 256
        let mapOffset = dataOffset + UInt32(dataSection.count)

        var typeList = Data()
        typeList.append(be16(0))
        typeList.append(contentsOf: Array("icns".utf8))
        typeList.append(be16(0))
        typeList.append(be16(10))

        var refList = Data()
        refList.append(be16(UInt16(bitPattern: Int16(-16455))))
        refList.append(be16(0xFFFF))
        refList.append(0)
        refList.append(contentsOf: [0, 0, 0])
        refList.append(contentsOf: [0x01, 0x00, 0x00, 0x00])

        var map = Data()
        map.append(Data(count: 16))
        map.append(contentsOf: [0x03, 0x00, 0x00, 0x00])
        map.append(contentsOf: [0x0B, 0x00])
        map.append(be16(0))
        map.append(be16(28))
        map.append(be16(50))
        map.append(typeList)
        map.append(refList)

        var header = Data()
        header.append(be32(dataOffset))
        header.append(be32(mapOffset))
        header.append(be32(UInt32(dataSection.count)))
        header.append(be32(UInt32(map.count)))
        header.append(Data(count: 240))
        map.replaceSubrange(0..<16, with: header.prefix(16))

        var fork = Data()
        fork.append(header)
        fork.append(dataSection)
        fork.append(map)
        return fork
    }

    private static func setCustomIconFlag(at path: String) -> Bool {
        path.withCString { cPath in
            var info = [UInt8](repeating: 0, count: 32)
            _ = getxattr(cPath, "com.apple.FinderInfo", &info, info.count, 0, 0)
            info[8] |= 0x04
            return setxattr(cPath, "com.apple.FinderInfo", info, info.count, 0, 0) == 0
        }
    }

    private static func be32(_ value: UInt32) -> Data {
        var value = value.bigEndian
        return Data(bytes: &value, count: 4)
    }

    private static func be16(_ value: UInt16) -> Data {
        var value = value.bigEndian
        return Data(bytes: &value, count: 2)
    }

    private static func intValue(_ raw: Any?) -> Int? {
        if let number = raw as? NSNumber { return number.intValue }
        if let value = raw as? Int { return value }
        return nil
    }
}
