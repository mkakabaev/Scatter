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

    struct LoadProblem {
        /// `nil` when the whole file was unusable and the starter layout replaced it;
        /// otherwise how many items could not be decoded and were left out.
        var skippedItemCount: Int?
        /// Where the original file was kept. `nil` when the backup itself failed.
        var backupURL: URL?

        var message: String {
            let what: String
            if let skippedItemCount {
                what = skippedItemCount == 1
                    ? "1 item in the saved layout could not be read and was left out."
                    : "\(skippedItemCount) items in the saved layout could not be read and were left out."
            } else {
                what = "The saved layout could not be read, so \(AppIdentity.displayName) started with the starter layout."
            }
            guard let backupURL else {
                return "\(what) A backup of the previous file could not be made."
            }
            let path = (backupURL.path as NSString).abbreviatingWithTildeInPath
            return "\(what) The previous file was kept at \(path)."
        }
    }

    init() {
        let support = AppIdentity.applicationSupportDirectory
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        fileURL = support.appendingPathComponent("state.json")
    }

    /// Load, hydrate icons, seed if needed, fix selection, refresh grid positions.
    /// Persists when seed / position refresh require a write.
    func bootstrap() -> AppState {
        var (state, needsStarterSeed) = loadRaw()

        Self.hydrateIcons(&state)
        let clearedOpenWith = Self.clearAppOpenWithFields(&state)

        if needsStarterSeed || state.collections.isEmpty {
            state = Self.makeStarterState()
            _ = persistImmediately(state)
        }

        Self.normalizeSelectedCollectionID(&state)

        if let refreshed = Self.refreshedPositionsOnLaunch(state) {
            state = refreshed
            _ = persistImmediately(state)
        } else if clearedOpenWith {
            _ = persistImmediately(state)
        }

        // After a load problem, sidecars for skipped/replaced items must stay so bak restore
        // can still recover tiles. True orphans are pruned only on a clean load.
        if loadProblem == nil {
            Self.pruneOrphanSidecars(for: state)
        }
        return state
    }

    /// Drop icon PNGs and managed pastes that no longer belong to any item.
    private static func pruneOrphanSidecars(for state: AppState) {
        let liveIDs = Set(state.collections.flatMap { $0.items.map(\.id) })
        ItemIconStore.pruneOrphans(keeping: liveIDs)

        var keptPastePaths = Set<String>()
        for collection in state.collections {
            for item in collection.items {
                guard let url = ItemURLResolver.resolve(item), PastedImageStore.isManaged(url) else { continue }
                keptPastePaths.insert(url.resolvingSymlinksInPath().standardizedFileURL.path)
            }
        }
        PastedImageStore.pruneOrphans(keepingPaths: keptPastePaths)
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
    func flush(_ state: AppState) {
        saveTask?.cancel()
        saveTask = nil
        _ = persistImmediately(state, reportFailure: false)
    }

    /// Drop a pending debounced write without flushing memory (e.g. before snapshot restore).
    func cancelPendingSave() {
        saveTask?.cancel()
        saveTask = nil
    }

    /// Re-read Application Support after an on-disk library replace. Clears prior `loadProblem`.
    func reloadFromDisk() -> AppState {
        loadProblem = nil
        return bootstrap()
    }

    @discardableResult
    private func persistImmediately(_ state: AppState, reportFailure: Bool = true) -> Bool {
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

    // MARK: - Load

    private func loadRaw() -> (AppState, needsStarterSeed: Bool) {
        // Only a truly absent file is a first launch. Anything else is reported via `loadProblem`.
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return (.empty, true)
        }
        guard let data = try? Data(contentsOf: fileURL) else {
            // Present but unreadable (permissions, I/O): move it aside so the seed does not replace it.
            let backup = Self.rotateStateBackups(writing: nil, beside: fileURL)
            Feedback.report("could not read state.json; rotated state.json.bak*")
            loadProblem = LoadProblem(skippedItemCount: nil, backupURL: backup)
            return (.empty, true)
        }
        guard let decoded = try? JSONDecoder().decode(AppState.self, from: data) else {
            // Preserve unreadable bytes before seeding so a bad decode does not destroy the layout.
            let backup = Self.rotateStateBackups(writing: data, beside: fileURL)
            Feedback.report("could not decode state.json; rotated state.json.bak*")
            loadProblem = LoadProblem(skippedItemCount: nil, backupURL: backup)
            return (.empty, true)
        }
        let decodedCount = decoded.collections.reduce(0) { $0 + $1.items.count }
        if let rawCount = Self.rawItemCount(in: data), rawCount > decodedCount {
            // The next save drops what this build could not decode — keep the original bytes.
            let skipped = rawCount - decodedCount
            let backup = Self.rotateStateBackups(writing: data, beside: fileURL)
            Feedback.report("skipped \(skipped) undecodable item(s); rotated state.json.bak*")
            loadProblem = LoadProblem(skippedItemCount: skipped, backupURL: backup)
        }
        return (decoded, false)
    }

    /// Items present in the JSON, whether or not this build can decode them.
    static func rawItemCount(in data: Data) -> Int? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let collections = root["collections"] as? [[String: Any]] else { return nil }
        return collections.reduce(0) { $0 + (($1["items"] as? [Any])?.count ?? 0) }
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

    /// Apply compressed empty-row pitch from stored `gridRow`/`gridColumn`. Never re-infer
    /// grid from absolute Y on launch — compressed positions map to the wrong uniform row
    /// and would erase intentional empty-row gaps across restarts.
    /// - Returns: updated state when anything changed; `nil` if unchanged.
    private static func refreshedPositionsOnLaunch(_ state: AppState) -> AppState? {
        var copy = state
        var changed = false
        for ci in copy.collections.indices {
            var items = copy.collections[ci].items
            guard !items.isEmpty else { continue }

            let beforePositions = items.map(\.position)
            let beforeRows = items.map(\.gridRow)
            SnapToGrid.applyCompressedPositions(items: &items, settings: copy.settings)
            if items.map(\.position) != beforePositions || items.map(\.gridRow) != beforeRows {
                changed = true
            }
            copy.collections[ci].items = items
        }
        return changed ? copy : nil
    }

    /// Keep up to 3 backups of a file that could not be used as-is: `state.json.bak`, `.bak.1`,
    /// `.bak.2` (newest → oldest). `data == nil` means the bytes could not be read, so the file
    /// itself is moved into the newest slot.
    /// - Returns: the newest backup, or `nil` when it could not be written.
    static func rotateStateBackups(writing data: Data?, beside fileURL: URL) -> URL? {
        let dir = fileURL.deletingLastPathComponent()
        let bak = dir.appendingPathComponent("state.json.bak")
        let bak1 = dir.appendingPathComponent("state.json.bak.1")
        let bak2 = dir.appendingPathComponent("state.json.bak.2")
        let fm = FileManager.default
        try? fm.removeItem(at: bak2)
        if fm.fileExists(atPath: bak1.path) {
            try? fm.moveItem(at: bak1, to: bak2)
        }
        if fm.fileExists(atPath: bak.path) {
            try? fm.moveItem(at: bak, to: bak1)
        }
        do {
            if let data {
                try data.write(to: bak, options: [.atomic])
            } else {
                try fm.moveItem(at: fileURL, to: bak)
            }
            return bak
        } catch {
            Feedback.report("state.json backup failed", error: error)
            return nil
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
