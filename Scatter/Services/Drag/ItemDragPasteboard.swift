import AppKit

/// Pasteboard payload for canvas launcher-item drags: private id for in-app move/copy,
/// plus kind-specific public types for outside Scatter (Finder / other apps / Trash).
enum ItemDragPasteboard {
    /// Result of building a drag writer: public payload gates outside-app `.copy`.
    struct DragWriter {
        var pasteboardWriter: any NSPasteboardWriting
        /// True when `fileURL`, URL types, or a webloc was attached (apps never set this).
        var allowsExternalCopy: Bool
        /// Temp files (webloc / pasted-image copy) cleaned up after the session ends.
        var cleanupAfterDrag: (() -> Void)? = nil
        /// URL webloc favicon stamp. Run once when the drag first leaves Scatter.
        var stampWeblocIcon: (() -> Void)? = nil
        /// Starts grid-look icns prep after the drag session is up. Assign still waits for leave.
        var beginWeblocIconPreparation: (() -> Void)? = nil
    }

    /// Private id only (no public types).
    private static func makePasteboardItem(itemID: UUID) -> NSPasteboardItem {
        let pbItem = NSPasteboardItem()
        pbItem.setString(itemID.uuidString, forType: .internalItem)
        return pbItem
    }

    /// Always writes the private id. Apps and trashed / missing targets stay private-only.
    /// Files/folders get `fileURL` (managed pastes use a temp copy); URL items get a temp `.webloc`
    /// (favicon stamped later, when the session leaves Scatter).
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
                  ItemURLResolver.status(of: item, resolved: url) == .available else {
                return DragWriter(pasteboardWriter: pbItem, allowsExternalCopy: false)
            }
            if PastedImageStore.isManaged(url) {
                guard let temp = PastedImageStore.makeDragTempCopy(of: url) else {
                    return DragWriter(pasteboardWriter: pbItem, allowsExternalCopy: false)
                }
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
            if let package = ItemURLWebloc.make(
                itemID: itemID,
                pageURL: url,
                title: item.displayName,
                iconPNGData: iconData
            ) {
                return DragWriter(
                    pasteboardWriter: package.makePasteboardItem(),
                    allowsExternalCopy: true,
                    cleanupAfterDrag: { package.cleanup() },
                    stampWeblocIcon: iconData == nil ? nil : { package.stampIcon() },
                    beginWeblocIconPreparation: iconData == nil ? nil : { package.beginIconPreparation() }
                )
            }
            // Temp webloc failed — still offer the link without a Finder file.
            let pbItem = makePasteboardItem(itemID: itemID)
            let absolute = url.absoluteString
            pbItem.setString(absolute, forType: .publicURL)
            pbItem.setString(absolute, forType: .string)
            let title = item.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !title.isEmpty {
                pbItem.setString(title, forType: .urlName)
                pbItem.setPropertyList([[absolute], [title]], forType: .webURLsWithTitles)
            }
            return DragWriter(pasteboardWriter: pbItem, allowsExternalCopy: true)
        }
    }

    /// All private canvas item ids on the drag (multi = one pasteboard item per tile).
    static func itemIDs(from pasteboard: NSPasteboard) -> [UUID] {
        var ids: [UUID] = []
        var seen = Set<UUID>()
        for item in pasteboard.pasteboardItems ?? [] {
            guard let raw = item.string(forType: .internalItem),
                  let id = UUID(uuidString: raw),
                  seen.insert(id).inserted else { continue }
            ids.append(id)
        }
        if ids.isEmpty,
           let raw = pasteboard.string(forType: .internalItem),
           let id = UUID(uuidString: raw) {
            ids.append(id)
        }
        return ids
    }

    static func containsInternalItem(_ pasteboard: NSPasteboard) -> Bool {
        !itemIDs(from: pasteboard).isEmpty
    }
}
