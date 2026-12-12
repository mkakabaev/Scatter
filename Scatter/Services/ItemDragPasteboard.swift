import AppKit
import UniformTypeIdentifiers

/// Pasteboard payload for canvas launcher-item drags: private id for in-app move/copy,
/// plus kind-specific public types for outside Scatter (Finder / other apps / Trash).
enum ItemDragPasteboard {
    /// Single source string — see `AppIdentity.internalItemDragTypeIdentifier`.
    static let typeIdentifier = AppIdentity.internalItemDragTypeIdentifier

    static let pasteboardType = NSPasteboard.PasteboardType(typeIdentifier)

    /// UTI twin of `pasteboardType` for SwiftUI `.onDrop` / `UTType` APIs.
    static let utType = UTType(exportedAs: typeIdentifier)

    /// Result of building a drag writer: public payload gates outside-app `.copy`.
    struct DragWriter {
        var pasteboardWriter: any NSPasteboardWriting
        /// True when `fileURL`, URL types, or a webloc was attached (apps never set this).
        var allowsExternalCopy: Bool
        /// Temp files (webloc / pasted-image copy) cleaned up after the session ends.
        var cleanupAfterDrag: (() -> Void)? = nil
    }

    static func write(_ itemID: UUID, to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        pasteboard.setString(itemID.uuidString, forType: pasteboardType)
    }

    /// Private id only (no public types).
    private static func makePasteboardItem(itemID: UUID) -> NSPasteboardItem {
        let pbItem = NSPasteboardItem()
        pbItem.setString(itemID.uuidString, forType: pasteboardType)
        return pbItem
    }

    /// Always writes the private id. Apps and unresolved targets stay private-only.
    /// Files/folders get `fileURL` (managed pastes use a temp copy); URL items get a temp `.webloc`.
    static func makeDragWriter(itemID: UUID, item: LauncherItem?) -> DragWriter {
        guard let item else {
            return DragWriter(
                pasteboardWriter: makePasteboardItem(itemID: itemID),
                allowsExternalCopy: false
            )
        }

        switch item.kind {
        case .app:
            return DragWriter(
                pasteboardWriter: makePasteboardItem(itemID: itemID),
                allowsExternalCopy: false
            )

        case .file, .folder:
            let pbItem = makePasteboardItem(itemID: itemID)
            guard let url = ItemURLResolver.resolve(item),
                  url.isFileURL,
                  FileManager.default.fileExists(atPath: url.path) else {
                return DragWriter(pasteboardWriter: pbItem, allowsExternalCopy: false)
            }
            if PastedImageStore.isManaged(url),
               let temp = PastedImageStore.makeDragTempCopy(of: url) {
                pbItem.setString(temp.absoluteString, forType: .fileURL)
                return DragWriter(
                    pasteboardWriter: pbItem,
                    allowsExternalCopy: true,
                    cleanupAfterDrag: { PastedImageStore.cleanupDragTempCopy(temp) }
                )
            }
            pbItem.setString(url.absoluteString, forType: .fileURL)
            return DragWriter(pasteboardWriter: pbItem, allowsExternalCopy: true)

        case .url:
            guard let url = ItemURLResolver.resolve(item), url.isHTTP else {
                return DragWriter(
                    pasteboardWriter: makePasteboardItem(itemID: itemID),
                    allowsExternalCopy: false
                )
            }
            let iconData = item.iconPNGData ?? ItemIconStore.load(itemID: itemID)
            if let package = ItemURLWeblocPromise.make(
                itemID: itemID,
                pageURL: url,
                title: item.displayName,
                iconPNGData: iconData
            ) {
                return DragWriter(
                    pasteboardWriter: package.makePasteboardItem(),
                    allowsExternalCopy: true,
                    cleanupAfterDrag: { package.cleanup() }
                )
            }
            // Temp webloc failed — still offer the link without a Finder file.
            let pbItem = makePasteboardItem(itemID: itemID)
            let absolute = url.absoluteString
            pbItem.setString(absolute, forType: NSPasteboard.PasteboardType(UTType.url.identifier))
            pbItem.setString(absolute, forType: .string)
            let title = item.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !title.isEmpty {
                pbItem.setString(title, forType: NSPasteboard.PasteboardType("public.url-name"))
                pbItem.setPropertyList(
                    [[absolute], [title]],
                    forType: NSPasteboard.PasteboardType("WebURLsWithTitlesPboardType")
                )
            }
            return DragWriter(pasteboardWriter: pbItem, allowsExternalCopy: true)
        }
    }

    static func itemID(from pasteboard: NSPasteboard) -> UUID? {
        if let raw = pasteboard.string(forType: pasteboardType),
           let id = UUID(uuidString: raw) {
            return id
        }
        // Session pasteboards sometimes expose the type only on the item, not the board.
        for item in pasteboard.pasteboardItems ?? [] {
            if let raw = item.string(forType: pasteboardType),
               let id = UUID(uuidString: raw) {
                return id
            }
        }
        return nil
    }

    static func containsInternalItem(_ pasteboard: NSPasteboard) -> Bool {
        itemID(from: pasteboard) != nil
    }
}
