import Foundation

/// Favicon PNGs live beside `state.json` as `icons/<itemID>.png` — not inline in JSON.
enum ItemIconStore {
    private static var directory: URL {
        AppIdentity.applicationSupportDirectory
            .appendingPathComponent("icons", isDirectory: true)
    }

    private static func fileURL(for itemID: UUID) -> URL {
        directory.appendingPathComponent("\(itemID.uuidString)\(FileExtension.png.dotted)", isDirectory: false)
    }

    private static func ensureDirectory() {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    static func load(itemID: UUID) -> Data? {
        try? Data(contentsOf: fileURL(for: itemID))
    }

    @discardableResult
    static func save(itemID: UUID, pngData: Data) -> Bool {
        ensureDirectory()
        do {
            try pngData.write(to: fileURL(for: itemID), options: [.atomic])
            return true
        } catch {
            Feedback.report("favicon save failed (\(itemID.uuidString))", error: error)
            return false
        }
    }

    static func remove(itemIDs: Set<UUID>) {
        guard !itemIDs.isEmpty else { return }
        let fm = FileManager.default
        for id in itemIDs {
            try? fm.removeItem(at: fileURL(for: id))
        }
    }

    /// Delete `icons/<uuid>.png` files whose item id is not in `itemIDs` (true orphans after a clean load).
    /// Not called when bootstrap had a load problem — skipped-item sidecars must survive for bak restore.
    /// Never through a symlinked `icons/` — its target is not Scatter’s.
    static func pruneOrphans(keeping itemIDs: Set<UUID>) {
        let fm = FileManager.default
        guard (try? directory.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true,
              let files = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else { return }
        for url in files {
            guard url.hasPathExtension(.png) else { continue }
            let stem = url.deletingPathExtension().lastPathComponent
            guard let id = UUID(uuidString: stem), !itemIDs.contains(id) else { continue }
            try? fm.removeItem(at: url)
        }
    }
}
