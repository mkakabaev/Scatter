import AppKit
import UniformTypeIdentifiers

/// Private pasteboard payload for in-app launcher-item drags (v1).
/// v2 can add public `fileURL` / `public.url` writers beside this type without changing destinations.
enum ItemDragPasteboard {
    /// Single source string — see `AppIdentity.internalItemDragTypeIdentifier`.
    static let typeIdentifier = AppIdentity.internalItemDragTypeIdentifier

    static let pasteboardType = NSPasteboard.PasteboardType(typeIdentifier)

    /// UTI twin of `pasteboardType` for SwiftUI `.onDrop` / `UTType` APIs.
    static let utType = UTType(exportedAs: typeIdentifier)

    static func write(_ itemID: UUID, to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        pasteboard.setString(itemID.uuidString, forType: pasteboardType)
    }

    static func makePasteboardItem(itemID: UUID) -> NSPasteboardItem {
        let item = NSPasteboardItem()
        item.setString(itemID.uuidString, forType: pasteboardType)
        return item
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
