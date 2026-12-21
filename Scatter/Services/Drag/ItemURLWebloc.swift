import AppKit

/// Temp `.webloc` files for URL tiles (external drag + Quick Look page preview).
/// Eager on-disk write — not `NSFilePromiseProvider` (Swift/AppKit promise + mixed pasteboard was unreliable).
final class ItemURLWebloc: NSObject {
    let itemID: UUID
    let pageURL: URL
    let title: String
    /// The `.webloc` file inside a unique temp folder (folder deleted on `cleanup()`).
    let weblocFileURL: URL
    private let tempDirectoryURL: URL

    /// Write temp webloc + optional favicon (drag package or Quick Look). Nil if the write fails.
    /// Caller retains until done (Finder drag delay / QL session end), then `cleanup()`.
    static func make(
        itemID: UUID,
        pageURL: URL,
        title: String,
        iconPNGData: Data?
    ) -> ItemURLWebloc? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let written = writeTemp(pageURL: pageURL, title: trimmed, iconPNGData: iconPNGData) else {
            return nil
        }
        return ItemURLWebloc(
            itemID: itemID,
            pageURL: pageURL,
            title: trimmed,
            weblocFileURL: written.weblocFileURL,
            tempDirectoryURL: written.directoryURL
        )
    }

    /// Writes a temp `.webloc` under `temporaryDirectory` / `scatter-webloc-<uuid>/`.
    private static func writeTemp(
        pageURL: URL,
        title: String,
        iconPNGData: Data? = nil
    ) -> (weblocFileURL: URL, directoryURL: URL)? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let fileName = sanitizedFileName(title: trimmed, fallbackHost: pageURL.host)
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("scatter-webloc-\(UUID().uuidString)", isDirectory: true)
        let fileURL = dir.appendingPathComponent(fileName, isDirectory: false)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let plist: [String: Any] = ["URL": pageURL.absoluteString]
            let data = try PropertyListSerialization.data(
                fromPropertyList: plist,
                format: .binary,
                options: 0
            )
            try data.write(to: fileURL, options: .atomic)
            var weblocURL = fileURL
            if let iconPNGData, let image = NSImage(data: iconPNGData) {
                // Favicons are often non-standard sizes (e.g. 152×152 apple-touch). IconServices may
                // log "Invalid image size X: … Y: …" while still applying the icon — harmless.
                NSWorkspace.shared.setIcon(image, forFile: weblocURL.path, options: [])
            }
            // After icon — Finder “Hide extension” (must keep `.webloc` on disk).
            var hideExt = URLResourceValues()
            hideExt.hasHiddenExtension = true
            try weblocURL.setResourceValues(hideExt)
            return (weblocURL, dir)
        } catch {
            Feedback.report("webloc temp write failed", error: error)
            try? FileManager.default.removeItem(at: dir)
            return nil
        }
    }

    private init(
        itemID: UUID,
        pageURL: URL,
        title: String,
        weblocFileURL: URL,
        tempDirectoryURL: URL
    ) {
        self.itemID = itemID
        self.pageURL = pageURL
        self.title = title
        self.weblocFileURL = weblocFileURL
        self.tempDirectoryURL = tempDirectoryURL
        super.init()
    }

    /// Private id + temp `fileURL` + public URL/title types for the drag item.
    func makePasteboardItem() -> NSPasteboardItem {
        let pbItem = NSPasteboardItem()
        pbItem.setString(itemID.uuidString, forType: .internalItem)
        pbItem.setString(weblocFileURL.absoluteString, forType: .fileURL)
        let absolute = pageURL.absoluteString
        pbItem.setString(absolute, forType: .publicURL)
        pbItem.setString(absolute, forType: .string)
        if !title.isEmpty {
            pbItem.setString(title, forType: .urlName)
            pbItem.setPropertyList([[absolute], [title]], forType: .webURLsWithTitles)
        }
        return pbItem
    }

    func cleanup() {
        try? FileManager.default.removeItem(at: tempDirectoryURL)
    }

    /// Finder-safe base name + `.webloc`.
    static func sanitizedFileName(title: String, fallbackHost: String?) -> String {
        var base = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if base.isEmpty {
            base = fallbackHost ?? "Link"
        }
        let invalid = CharacterSet(charactersIn: "/:\\?%*|\"<>")
            .union(.newlines)
            .union(.controlCharacters)
        base = base.components(separatedBy: invalid).joined(separator: "-")
        let suffix = FileExtension.webloc.dotted
        if base.lowercased().hasSuffix(suffix) {
            base = String(base.dropLast(suffix.count))
        }
        base = base.trimmingCharacters(in: CharacterSet(charactersIn: " .-"))
        if base.isEmpty { base = "Link" }
        return truncated(base, toUTF8Bytes: maxFileNameBytes - suffix.utf8.count) + suffix
    }

    /// File names are capped at 255 bytes (not characters — Cyrillic / CJK titles hit it early).
    private static let maxFileNameBytes = 240

    /// Longest prefix of whole characters that fits in `limit` UTF-8 bytes.
    static func truncated(_ text: String, toUTF8Bytes limit: Int) -> String {
        guard text.utf8.count > limit else { return text }
        var result = ""
        var bytes = 0
        for character in text {
            let size = character.utf8.count
            guard bytes + size <= limit else { break }
            result.append(character)
            bytes += size
        }
        return result
    }
}
