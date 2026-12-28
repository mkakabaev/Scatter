import Foundation

/// Canvas hover text. Managed-paste stats are read here so `itemFrames` stays cheap.
enum CanvasItemToolTip {
    /// `displayName`, plus pixel size, image type, DPI when present, and byte size for a managed
    /// paste that still reads as an image. Call only when the tooltip is about to show — this may
    /// open the paste file.
    static func string(for item: LauncherItem) -> String {
        let name = item.displayName
        guard let details = pasteSubtitle(for: item) else { return name }
        return name.isEmpty ? details : "\(name)\n\(details)"
    }

    /// Pixel size, image type, DPI when present, and byte size for a managed paste. Nil when the
    /// item is not a readable managed paste. May open the paste file — not for `itemFrames` mapping.
    static func pasteSubtitle(for item: LauncherItem) -> String? {
        guard item.kind == .file,
              let url = ItemURLResolver.resolve(item),
              FileManager.default.fileExists(atPath: url.path),
              PastedImageStore.isManaged(url)
        else { return nil }
        return pasteDetails(at: url)
    }

    /// Header pixel size, type, optional DPI (no decode) and file bytes. Nil when the file is not a
    /// readable image.
    private static func pasteDetails(at url: URL) -> String? {
        guard let header = ImageHeaderReader.read(at: url),
              let byteCount = fileByteCount(at: url)
        else { return nil }
        var parts = ["\(header.pixelWidth) × \(header.pixelHeight)"]
        if !header.typeLabel.isEmpty {
            parts.append(header.typeLabel)
        }
        if let dpi = header.dpi {
            parts.append("\(Int(dpi.rounded())) DPI")
        }
        parts.append(ByteCountFormatter.string(fromByteCount: byteCount, countStyle: .file))
        return parts.joined(separator: " · ")
    }

    private static func fileByteCount(at url: URL) -> Int64? {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true,
              let size = values.fileSize
        else { return nil }
        return Int64(size)
    }
}
