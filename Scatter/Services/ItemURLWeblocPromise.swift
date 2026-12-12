import AppKit
import UniformTypeIdentifiers

/// Eager temp `.webloc` for URL tile drags (favicon icon when available).
/// Prefer this over `NSFilePromiseProvider` — Swift/AppKit promise + mixed pasteboard types
/// was unreliable. Caller retains until Finder is done (next drag / safety delay), then `cleanup()`.
final class ItemURLWeblocPromise: NSObject {
    let itemID: UUID
    let pageURL: URL
    let title: String
    /// The `.webloc` file inside a unique temp folder (folder deleted on `cleanup()`).
    let weblocFileURL: URL
    private let tempDirectoryURL: URL

    private static let publicURLType = NSPasteboard.PasteboardType(UTType.url.identifier)
    private static let urlNameType = NSPasteboard.PasteboardType("public.url-name")
    private static let webURLsWithTitlesType = NSPasteboard.PasteboardType("WebURLsWithTitlesPboardType")

    /// Writes a temp webloc + optional icon. Nil if the write fails.
    static func make(
        itemID: UUID,
        pageURL: URL,
        title: String,
        iconPNGData: Data?
    ) -> ItemURLWeblocPromise? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let fileName = sanitizedWeblocFileName(title: trimmed, fallbackHost: pageURL.host)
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
            return ItemURLWeblocPromise(
                itemID: itemID,
                pageURL: pageURL,
                title: trimmed,
                weblocFileURL: weblocURL,
                tempDirectoryURL: dir
            )
        } catch {
            NSLog("\(AppIdentity.displayName) webloc temp write failed: \(error)")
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
        pbItem.setString(itemID.uuidString, forType: ItemDragPasteboard.pasteboardType)
        pbItem.setString(weblocFileURL.absoluteString, forType: .fileURL)
        let absolute = pageURL.absoluteString
        pbItem.setString(absolute, forType: Self.publicURLType)
        pbItem.setString(absolute, forType: .string)
        if !title.isEmpty {
            pbItem.setString(title, forType: Self.urlNameType)
            pbItem.setPropertyList([[absolute], [title]], forType: Self.webURLsWithTitlesType)
        }
        return pbItem
    }

    func cleanup() {
        try? FileManager.default.removeItem(at: tempDirectoryURL)
    }

    /// Finder-safe base name + `.webloc`.
    static func sanitizedWeblocFileName(title: String, fallbackHost: String?) -> String {
        var base = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if base.isEmpty {
            base = fallbackHost ?? "Link"
        }
        let invalid = CharacterSet(charactersIn: "/:\\?%*|\"<>")
            .union(.newlines)
            .union(.controlCharacters)
        base = base.components(separatedBy: invalid).joined(separator: "-")
        base = base.trimmingCharacters(in: CharacterSet(charactersIn: " .-"))
        if base.isEmpty { base = "Link" }
        if base.count > 200 {
            base = String(base.prefix(200))
        }
        if base.lowercased().hasSuffix(".webloc") {
            return base
        }
        return base + ".webloc"
    }
}
