import Foundation
import ImageIO
import UniformTypeIdentifiers

/// ImageIO header reads (pixels, type, DPI) without decoding pixels.
enum ImageHeaderReader {
    struct Header: Equatable {
        var pixelWidth: Int
        var pixelHeight: Int
        var typeLabel: String
        /// Dots per inch from ImageIO, when the file reports a positive value.
        var dpi: Double?
    }

    private static var noCache: CFDictionary {
        [kCGImageSourceShouldCache: false] as CFDictionary
    }

    static func read(at url: URL) -> Header? {
        let options = noCache
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any],
              let width = intValue(properties[kCGImagePropertyPixelWidth]),
              let height = intValue(properties[kCGImagePropertyPixelHeight]),
              width >= 1, height >= 1
        else { return nil }
        return Header(
            pixelWidth: width,
            pixelHeight: height,
            typeLabel: typeLabel(source: source, url: url),
            dpi: dpi(from: properties)
        )
    }

    static func dpi(from data: Data) -> Double? {
        guard let source = CGImageSourceCreateWithData(data as CFData, noCache) else { return nil }
        return dpi(from: source)
    }

    static func dpi(at url: URL) -> Double? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, noCache) else { return nil }
        return dpi(from: source)
    }

    private static func dpi(from source: CGImageSource) -> Double? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, noCache) as? [CFString: Any]
        else { return nil }
        return dpi(from: properties)
    }

    private static func dpi(from properties: [CFString: Any]) -> Double? {
        let raw = doubleValue(properties[kCGImagePropertyDPIWidth])
            ?? doubleValue(properties[kCGImagePropertyDPIHeight])
        guard let raw, raw > 0 else { return nil }
        return raw
    }

    /// Uppercase extension from ImageIO (`PNG`, `JPEG`, `WEBP`); else the file’s own extension.
    private static func typeLabel(source: CGImageSource, url: URL) -> String {
        if let raw = CGImageSourceGetType(source) as String?,
           let ext = UTType(raw)?.preferredFilenameExtension,
           !ext.isEmpty {
            return ext.uppercased()
        }
        let ext = url.pathExtension
        return ext.isEmpty ? "" : ext.uppercased()
    }

    private static func intValue(_ raw: Any?) -> Int? {
        if let number = raw as? NSNumber { return number.intValue }
        if let value = raw as? Int { return value }
        return nil
    }

    private static func doubleValue(_ raw: Any?) -> Double? {
        if let number = raw as? NSNumber { return number.doubleValue }
        if let value = raw as? Double { return value }
        if let value = raw as? Int { return Double(value) }
        return nil
    }
}
