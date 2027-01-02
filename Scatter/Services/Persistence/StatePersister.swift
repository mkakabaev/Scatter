import Foundation
import AppKit

/// JSON load / debounced save / starter seed / launch grid refresh for `AppState`.
@MainActor
final class StatePersister {
    private let fileURL: URL
    private var saveTask: Task<Void, Never>?
    /// Invoked on the main actor when an atomic `state.json` write fails.
    var onSaveFailure: ((Error) -> Void)?
    /// Set by `bootstrap` when `state.json` was present but could not be used as-is.
    private(set) var loadProblem: LoadProblem?
    /// A `bootstrap` write (seed / refresh) failed. Not routed through `onSaveFailure` — at launch it
    /// is not wired yet, and after a restore the session reset would clear the alert; callers surface it.
    private(set) var bootstrapSaveFailed = false
    /// Original `state.json` bytes still on disk because backup failed. Writes must not replace them.
    private var unpreservedOriginal: UnpreservedOriginal?

    private enum UnpreservedOriginal {
        /// Bytes could not be read; backup must move the file aside.
        case unreadable
        /// Decode / lossy load already read these bytes; backup must copy them.
        case bytes(Data)
    }

    #if DEBUG
    /// Forces backup rotation to fail so tests can cover a backup that cannot be made.
    var failBackupsForTesting = false
    #endif

    struct LoadProblem {
        /// `nil` when the whole file was unusable and the session started from the starter layout;
        /// otherwise how many items could not be decoded and were left out.
        var skippedItemCount: Int?
        /// Collection shells that could not be decoded (their items count in `skippedItemCount`).
        var skippedCollectionCount = 0
        /// Where the original file was kept. `nil` when the backup itself failed.
        var backupURL: URL?

        var message: String {
            let what: String
            if let skippedItemCount {
                var parts: [String] = []
                if skippedItemCount > 0 {
                    parts.append(skippedItemCount == 1 ? "1 item" : "\(skippedItemCount) items")
                }
                if skippedCollectionCount > 0 {
                    parts.append(skippedCollectionCount == 1 ? "1 collection" : "\(skippedCollectionCount) collections")
                }
                let verb = skippedItemCount + skippedCollectionCount == 1 ? "was" : "were"
                what = "\(parts.joined(separator: " and ")) in the saved layout could not be read and \(verb) left out."
            } else {
                what = "The saved layout could not be read, so \(AppIdentity.displayName) started with the starter layout."
            }
            guard let backupURL else {
                return "\(what) A backup of the previous file could not be made. The previous file was left in place."
            }
            let path = (backupURL.path as NSString).abbreviatingWithTildeInPath
            return "\(what) The previous file was kept at \(path)."
        }
    }

    /// `fileURL` defaults to `state.json` in Application Support. Icon and paste sidecars always live
    /// in Application Support (`ItemIconStore`, `PastedImageStore`), wherever `state.json` is.
    init(fileURL: URL? = nil) {
        let fileURL = fileURL ?? AppIdentity.applicationSupportDirectory.appendingPathComponent("state.json")
        try? FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        self.fileURL = fileURL
    }

    /// Load, hydrate icons, seed if needed, fix selection, refresh grid positions.
    /// Persists when seed / position refresh require a write.
    /// `adoptingRestoredPastes`: after a snapshot restore, repoint file items at this library’s
    /// `pasted-images/` copies (`adoptRestoredPastes`). Never on a normal launch.
    func bootstrap(adoptingRestoredPastes: Bool = false) -> AppState {
        bootstrapSaveFailed = false
        unpreservedOriginal = nil
        var (state, needsStarterSeed) = loadRaw()

        Self.hydrateIcons(&state)
        let clearedOpenWith = Self.clearAppOpenWithFields(&state)
        let adoptedPastes = adoptingRestoredPastes && Self.adoptRestoredPastes(&state)

        if needsStarterSeed || state.collections.isEmpty {
            state = Self.makeStarterState()
            // Starter stays in memory so the session can run; disk keeps the unreadable original
            // until a backup succeeds.
            if unpreservedOriginal == nil {
                persistDuringBootstrap(state)
            }
        }

        Self.normalizeSelectedCollectionID(&state)

        let movedCells = Self.refreshPositionsOnLaunch(&state)
        // A lossy load already backed up the original bytes; rewrite so the next launch loads clean.
        // If that backup failed, leave the original file in place.
        if unpreservedOriginal == nil, movedCells || clearedOpenWith || adoptedPastes || loadProblem != nil {
            persistDuringBootstrap(state)
        }

        // After a load problem, sidecars for skipped/replaced items must stay so bak restore
        // can still recover tiles. True orphans are pruned only on a clean load.
        if loadProblem == nil {
            Self.pruneOrphanSidecars(for: state, beside: fileURL)
        }
        return state
    }

    private func persistDuringBootstrap(_ state: AppState) {
        if !persistImmediately(state, reportFailure: false) {
            bootstrapSaveFailed = true
        }
    }

    /// Drop icon PNGs and managed pastes that no longer belong to any item — live or in a
    /// `state.json.bak*`. The launch after a load problem looks clean (the first one rewrote
    /// `state.json`), so backups are what keep skipped items’ sidecars restorable.
    private static func pruneOrphanSidecars(for state: AppState, beside fileURL: URL) {
        guard let backups = backupReferences(beside: fileURL) else {
            Feedback.report("unparseable state.json.bak*; skipping sidecar prune")
            return
        }
        let liveIDs = Set(state.collections.flatMap { $0.items.map(\.id) })
        ItemIconStore.pruneOrphans(keeping: liveIDs.union(backups.itemIDs))

        var keptPastePaths = backups.filePaths
        for collection in state.collections {
            for item in collection.items {
                // The stored path counts even when the bookmark resolves elsewhere (e.g. it followed
                // a removed original into the Trash while a restore brought the paste back).
                let candidates = [ItemURLResolver.resolve(item), item.urlString.flatMap(fileURL(fromStored:))]
                for url in candidates.compactMap({ $0 }) where PastedImageStore.isManaged(url) {
                    keptPastePaths.insert(url.resolvingSymlinksInPath().standardizedFileURL.path)
                }
            }
        }
        PastedImageStore.pruneOrphans(keepingPaths: keptPastePaths)
    }

    struct BackupReferences: Equatable {
        var itemIDs: Set<UUID> = []
        /// Symlink-resolved, standardized paths of file items’ `urlString`.
        var filePaths: Set<String> = []
    }

    /// Item ids and file paths in every `state.json.bak*` beside `fileURL`, read as raw JSON so
    /// items this build cannot decode still count. Nil when any backup cannot be read or parsed
    /// (its references are unknown, so nothing may be pruned).
    static func backupReferences(beside fileURL: URL) -> BackupReferences? {
        let dir = fileURL.deletingLastPathComponent()
        let prefix = fileURL.lastPathComponent + ".bak"
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else {
            return nil
        }
        var refs = BackupReferences()
        for name in names where name.hasPrefix(prefix) {
            guard let data = try? Data(contentsOf: dir.appendingPathComponent(name)),
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { return nil }
            let collections = root["collections"] as? [[String: Any]] ?? []
            for item in collections.flatMap({ $0["items"] as? [[String: Any]] ?? [] }) {
                if let id = (item["id"] as? String).flatMap(UUID.init(uuidString:)) {
                    refs.itemIDs.insert(id)
                }
                if let url = (item["urlString"] as? String).flatMap(fileURL(fromStored:)) {
                    refs.filePaths.insert(url.resolvingSymlinksInPath().standardizedFileURL.path)
                }
            }
        }
        return refs
    }

    /// `urlString` of a file item: `file://` URL or a legacy absolute path.
    private static func fileURL(fromStored urlString: String) -> URL? {
        if urlString.hasPrefix("/") {
            return URL(fileURLWithPath: urlString)
        }
        guard let url = URL(string: urlString), url.isFileURL else { return nil }
        return url
    }

    /// A restored snapshot’s pastes still point at the library that exported it (other identity
    /// or Mac). Repoint each such file item at the same-named copy the restore put in this
    /// library’s `pasted-images/` — otherwise the copies look orphaned and get recycled.
    /// - Returns: `true` when any item changed.
    static func adoptRestoredPastes(_ state: inout AppState) -> Bool {
        var changed = false
        for ci in state.collections.indices {
            for ii in state.collections[ci].items.indices {
                let item = state.collections[ci].items[ii]
                guard item.kind == .file else { continue }
                if let current = ItemURLResolver.resolve(item), PastedImageStore.isManaged(current) {
                    continue
                }
                let stored = item.urlString.flatMap(fileURL(fromStored:))
                // Restored copy already at the stored path, but the bookmark followed the removed
                // original (into the Trash) and wins resolution — point it back at the copy.
                if let stored, PastedImageStore.isManaged(stored),
                   FileManager.default.fileExists(atPath: stored.path) {
                    state.collections[ci].items[ii].bookmarkData = MinimalBookmark.data(for: stored)
                    changed = true
                    continue
                }
                let candidates = [
                    stored,
                    item.bookmarkData.flatMap { MinimalBookmark.resolve($0)?.url },
                ]
                guard let local = candidates.lazy.compactMap({ $0 })
                    .compactMap(PastedImageStore.localCopy(ofForeignPaste:)).first
                else { continue }
                state.collections[ci].items[ii].bookmarkData = MinimalBookmark.data(for: local)
                state.collections[ci].items[ii].urlString = local.absoluteString
                changed = true
            }
        }
        return changed
    }

    /// Debounce ~200ms. `stateProvider` is read at fire time so the write matches current memory
    /// (cancelled debounce must not write). Returning `nil` skips the write (e.g. store torn down).
    func scheduleSave(stateProvider: @escaping () -> AppState?) {
        saveTask?.cancel()
        saveTask = Task {
            do {
                try await Task.sleep(nanoseconds: 200_000_000)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            guard let state = stateProvider() else { return }
            _ = persistImmediately(state)
        }
    }

    /// Cancel any pending debounce and write `state.json` now (e.g. on quit).
    /// Failures are logged only — during terminate an alert cannot be acted on.
    /// - Returns: `false` when the write failed (callers that can still alert, e.g. Save Snapshot).
    @discardableResult
    func flush(_ state: AppState) -> Bool {
        saveTask?.cancel()
        saveTask = nil
        return persistImmediately(state, reportFailure: false)
    }

    /// Drop a pending debounced write without flushing memory (e.g. before snapshot restore).
    func cancelPendingSave() {
        saveTask?.cancel()
        saveTask = nil
    }

    /// Re-read Application Support after a snapshot restore. Clears prior `loadProblem`.
    func reloadFromDisk() -> AppState {
        loadProblem = nil
        return bootstrap(adoptingRestoredPastes: true)
    }

    @discardableResult
    private func persistImmediately(_ state: AppState, reportFailure: Bool = true) -> Bool {
        if unpreservedOriginal != nil, !preserveUnreadableOriginal() {
            let error = NSError(
                domain: "StatePersister",
                code: 1,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "Refusing to overwrite state.json because the previous file could not be backed up."
                ]
            )
            Feedback.report("refusing to overwrite unpreserved state.json", error: error)
            if reportFailure {
                onSaveFailure?(error)
            }
            return false
        }
        do {
            let data = try JSONEncoder().encode(state)
            try data.write(to: fileURL, options: [.atomic])
            return true
        } catch {
            // Alert via `onSaveFailure` when `reportFailure`; quit flush is log-only.
            Feedback.report("save failed", error: error)
            if reportFailure {
                onSaveFailure?(error)
            }
            return false
        }
    }

    /// Retry backing up an original that could not be preserved at load. True when a write may proceed.
    private func preserveUnreadableOriginal() -> Bool {
        guard let pending = unpreservedOriginal else { return true }
        let data: Data?
        switch pending {
        case .unreadable: data = nil
        case .bytes(let bytes): data = bytes
        }
        guard rotateBackups(writing: data) != nil else { return false }
        unpreservedOriginal = nil
        return true
    }

    private func rotateBackups(writing data: Data?) -> URL? {
        #if DEBUG
        if failBackupsForTesting {
            Feedback.report("state.json backup failed")
            return nil
        }
        #endif
        return Self.rotateStateBackups(writing: data, beside: fileURL)
    }

    // MARK: - Load

    private func loadRaw() -> (AppState, needsStarterSeed: Bool) {
        // Only a truly absent file is a first launch. Anything else is reported via `loadProblem`.
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            // A missing file after a bak was written is not a first launch — the unreadable
            // original was moved aside and the seed write may have failed.
            if let backup = Self.newestBackup(beside: fileURL) {
                loadProblem = LoadProblem(skippedItemCount: nil, backupURL: backup)
                Feedback.report("state.json missing beside state.json.bak*; treating as a load problem")
                return (.empty, true)
            }
            return (.empty, true)
        }
        guard let data = try? Data(contentsOf: fileURL) else {
            // Present but unreadable (permissions, I/O): move it aside so the seed does not replace it.
            let backup = rotateBackups(writing: nil)
            Feedback.report("could not read state.json; rotated state.json.bak*")
            if backup == nil {
                unpreservedOriginal = .unreadable
            }
            loadProblem = LoadProblem(skippedItemCount: nil, backupURL: backup)
            return (.empty, true)
        }
        guard let decoded = try? JSONDecoder().decode(AppState.self, from: data) else {
            // Preserve unreadable bytes before seeding so a bad decode does not destroy the layout.
            let backup = rotateBackups(writing: data)
            Feedback.report("could not decode state.json; rotated state.json.bak*")
            if backup == nil {
                unpreservedOriginal = .bytes(data)
            }
            loadProblem = LoadProblem(skippedItemCount: nil, backupURL: backup)
            return (.empty, true)
        }
        let decodedItems = decoded.collections.reduce(0) { $0 + $1.items.count }
        if let raw = Self.rawCounts(in: data),
           raw.items > decodedItems || raw.collections > decoded.collections.count {
            // The next save drops what this build could not decode — keep the original bytes.
            let skippedItems = max(0, raw.items - decodedItems)
            let skippedCollections = max(0, raw.collections - decoded.collections.count)
            let backup = rotateBackups(writing: data)
            Feedback.report(
                "skipped \(skippedItems) item(s), \(skippedCollections) collection(s); rotated state.json.bak*"
            )
            if backup == nil {
                unpreservedOriginal = .bytes(data)
            }
            loadProblem = LoadProblem(
                skippedItemCount: skippedItems,
                skippedCollectionCount: skippedCollections,
                backupURL: backup
            )
        }
        return (decoded, false)
    }

    /// Collections and items present in the JSON, whether or not this build can decode them.
    static func rawCounts(in data: Data) -> (collections: Int, items: Int)? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let collections = root["collections"] as? [Any] else { return nil }
        let items = collections.reduce(0) { total, collection in
            total + (((collection as? [String: Any])?["items"] as? [Any])?.count ?? 0)
        }
        return (collections.count, items)
    }

    /// Load custom tile PNGs (URL favicons + image/video posters) from sidecars into session memory.
    private static func hydrateIcons(_ state: inout AppState) {
        for ci in state.collections.indices {
            for ii in state.collections[ci].items.indices {
                let item = state.collections[ci].items[ii]
                guard let png = ItemIconStore.load(itemID: item.id) else { continue }
                state.collections[ci].items[ii].iconPNGData = png
            }
        }
    }

    private static func normalizeSelectedCollectionID(_ state: inout AppState) {
        let sorted = state.collections.sorted { $0.sortIndex < $1.sortIndex }
        if let id = state.settings.selectedCollectionID,
           !state.collections.contains(where: { $0.id == id }) {
            state.settings.selectedCollectionID = sorted.first?.id
        } else if state.settings.selectedCollectionID == nil {
            state.settings.selectedCollectionID = sorted.first?.id
        }
    }

    /// Strip Open With fields from app items (legacy JSON / bad edits). Apps never use Open With.
    /// - Returns: `true` when any field was cleared.
    private static func clearAppOpenWithFields(_ state: inout AppState) -> Bool {
        var changed = false
        for ci in state.collections.indices {
            for ii in state.collections[ci].items.indices {
                guard state.collections[ci].items[ii].kind == .app else { continue }
                let item = state.collections[ci].items[ii]
                guard item.openWithBundleIdentifier != nil || item.openWithBookmarkData != nil else { continue }
                state.collections[ci].items[ii].openWithBundleIdentifier = nil
                state.collections[ci].items[ii].openWithBookmarkData = nil
                changed = true
            }
        }
        return changed
    }

    /// Move negative / shared grid cells to free ones, then apply compressed empty-row pitch from
    /// stored `gridRow`/`gridColumn`. Never re-infer grid from absolute Y on launch — compressed
    /// positions map to the wrong uniform row and would erase intentional empty-row gaps across restarts.
    /// - Returns: `true` when a stored grid cell changed (positions are memory-only, never a reason to write).
    static func refreshPositionsOnLaunch(_ state: inout AppState) -> Bool {
        var cellsChanged = false
        for ci in state.collections.indices {
            guard !state.collections[ci].items.isEmpty else { continue }
            if SnapToGrid.resolveInvalidCells(&state.collections[ci].items) {
                cellsChanged = true
            }
            SnapToGrid.applyCompressedPositions(items: &state.collections[ci].items, settings: state.settings)
        }
        return cellsChanged
    }

    /// Newest `state.json.bak*` beside `fileURL`, if any. Used when `state.json` is missing so a
    /// failed seed after move-aside is not treated as a first launch.
    static func newestBackup(beside fileURL: URL) -> URL? {
        let dir = fileURL.deletingLastPathComponent()
        let prefix = fileURL.lastPathComponent + ".bak"
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return nil }
        let backups = names.filter { $0.hasPrefix(prefix) }.sorted()
        // `state.json.bak` sorts before `state.json.bak.1`; prefer the unnumbered newest slot.
        if backups.contains("state.json.bak") {
            return dir.appendingPathComponent("state.json.bak")
        }
        guard let name = backups.first else { return nil }
        return dir.appendingPathComponent(name)
    }

    /// Keep up to 3 backups of a file that could not be used as-is: `state.json.bak`, `.bak.1`,
    /// `.bak.2` (newest → oldest). `data == nil` means the bytes could not be read, so the file
    /// itself is moved into the newest slot.
    /// When the older slots cannot shift, the backup goes to a uniquely named `state.json.bak.<uuid>`
    /// instead of overwriting the newest one (prune still reads it as a `state.json.bak*`).
    /// - Returns: the newest backup, or `nil` when it could not be written.
    static func rotateStateBackups(writing data: Data?, beside fileURL: URL) -> URL? {
        let dir = fileURL.deletingLastPathComponent()
        let bak = dir.appendingPathComponent("state.json.bak")
        let bak1 = dir.appendingPathComponent("state.json.bak.1")
        let bak2 = dir.appendingPathComponent("state.json.bak.2")
        let fm = FileManager.default
        let rotated = shiftBackup(bak1, to: bak2) && shiftBackup(bak, to: bak1)
        let target = rotated ? bak : dir.appendingPathComponent("state.json.bak.\(UUID().uuidString)")
        do {
            if let data {
                try data.write(to: target, options: [.atomic])
            } else {
                try fm.moveItem(at: fileURL, to: target)
            }
            return target
        } catch {
            Feedback.report("state.json backup failed", error: error)
            return nil
        }
    }

    /// Move `source` into `destination`, dropping what was there. True when `source` is gone.
    private static func shiftBackup(_ source: URL, to destination: URL) -> Bool {
        let fm = FileManager.default
        guard fm.fileExists(atPath: source.path) else { return true }
        do {
            if fm.fileExists(atPath: destination.path) {
                try fm.removeItem(at: destination)
            }
            try fm.moveItem(at: source, to: destination)
            return true
        } catch {
            Feedback.report("state.json backup rotation failed", error: error)
            return false
        }
    }

    static func makeStarterState() -> AppState {
        var prefs = AppState.Settings.default
        var items: [LauncherItem] = []
        // `isDirectory: true` so symlink/alias apps (Safari → cryptex) keep a directory URL.
        let starterURLs = [
            URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app", isDirectory: true),
            URL(fileURLWithPath: "/Applications/Safari.app", isDirectory: true),
        ]
        for (column, url) in starterURLs.enumerated() {
            guard var item = LauncherItemFactory.makeItem(from: url, at: .zero) else { continue }
            item.gridColumn = column
            item.gridRow = 0
            items.append(item)
        }
        SnapToGrid.applyCompressedPositions(items: &items, settings: prefs)
        let apps = AppState.Collection(name: "Apps", sortIndex: 0, items: items)
        prefs.selectedCollectionID = apps.id
        return AppState(collections: [apps], settings: prefs)
    }
}
