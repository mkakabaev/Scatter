import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Canvas hover text. Managed-paste stats are read here so `itemFrames` stays cheap.
enum CanvasItemToolTip {
    /// `displayName`, plus pixel size, image type, and byte size for a managed paste that still
    /// reads as an image. Call only when the tooltip is about to show — this may open the paste file.
    static func string(for item: LauncherItem) -> String {
        let name = item.displayName
        guard let details = pasteSubtitle(for: item) else { return name }
        return name.isEmpty ? details : "\(name)\n\(details)"
    }

    /// Pixel size, image type, and byte size for a managed paste. Nil when the item is not a
    /// readable managed paste. May open the paste file — not for `itemFrames` mapping.
    static func pasteSubtitle(for item: LauncherItem) -> String? {
        guard item.kind == .file,
              let url = ItemURLResolver.resolve(item),
              FileManager.default.fileExists(atPath: url.path),
              PastedImageStore.isManaged(url)
        else { return nil }
        return pasteDetails(at: url)
    }

    /// Header pixel size and type (no decode) and file bytes. Nil when the file is not a readable image.
    private static func pasteDetails(at url: URL) -> String? {
        guard let header = imageHeader(at: url),
              let byteCount = fileByteCount(at: url)
        else { return nil }
        let bytes = ByteCountFormatter.string(fromByteCount: byteCount, countStyle: .file)
        if header.typeLabel.isEmpty {
            return "\(header.width) × \(header.height) · \(bytes)"
        }
        return "\(header.width) × \(header.height) · \(header.typeLabel) · \(bytes)"
    }

    private static func imageHeader(at url: URL) -> (width: Int, height: Int, typeLabel: String)? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              width >= 1, height >= 1
        else { return nil }
        return (width, height, imageTypeLabel(source: source, url: url))
    }

    /// Uppercase extension from ImageIO (`PNG`, `JPEG`, `WEBP`); else the file’s own extension.
    private static func imageTypeLabel(source: CGImageSource, url: URL) -> String {
        if let raw = CGImageSourceGetType(source) as String?,
           let ext = UTType(raw)?.preferredFilenameExtension,
           !ext.isEmpty {
            return ext.uppercased()
        }
        let ext = url.pathExtension
        return ext.isEmpty ? "" : ext.uppercased()
    }

    private static func fileByteCount(at url: URL) -> Int64? {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true,
              let size = values.fileSize
        else { return nil }
        return Int64(size)
    }
}
