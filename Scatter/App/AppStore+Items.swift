import Foundation
import SwiftUI

extension AppStore {
    
    static let layoutAnimation: Animation = .spring(response: 0.32, dampingFraction: 0.86)
    
    /// Persist refreshed `.minimalBookmark` bytes after a stale resolve (item target and/or Open With).
    func refreshStaleBookmarks(for itemID: UUID, itemBookmark: Data?, openWithBookmark: Data?) {
        guard itemBookmark != nil || openWithBookmark != nil else { return }
        mutate {
            for ci in $0.collections.indices {
                guard let ii = $0.collections[ci].items.firstIndex(where: { $0.id == itemID }) else { continue }
                if let itemBookmark {
                    $0.collections[ci].items[ii].bookmarkData = itemBookmark
                    if let url = MinimalBookmark.resolve(itemBookmark)?.url {
                        $0.collections[ci].items[ii].urlString = url.absoluteString
                    }
                }
                if let openWithBookmark {
                    $0.collections[ci].items[ii].openWithBookmarkData = openWithBookmark
                }
                return
            }
        }
    }

    /// Point a trashed / missing tile at a user-chosen target (Locate…). Name, color, and placement stay.
    /// An existing managed paste is copied so two tiles never share one `pasted-images/` file.
    /// The library and `pasted-images/` directories themselves are refused.
    func relinkItem(_ itemID: UUID, to url: URL) {
        guard findItem(itemID) != nil else { return }
        guard !PastedImageStore.isUnsafeTileTarget(url) else {
            Feedback.somethingWentWrong()
            return
        }
        var target = url
        var copiedPaste: URL?
        if PastedImageStore.isManaged(url) {
            guard let copy = PastedImageStore.duplicateIfManaged(url) else { return }
            target = copy
            copiedPaste = copy
        }
        guard let bookmark = MinimalBookmark.data(for: target) else {
            if let copiedPaste { PastedImageStore.removeIfManaged(copiedPaste) }
            Feedback.somethingWentWrong()
            return
        }
        fileThumbnailEnricher.cancel(itemIDs: [itemID])
        ItemIconStore.remove(itemIDs: [itemID])
        mutate {
            for ci in $0.collections.indices {
                guard let ii = $0.collections[ci].items.firstIndex(where: { $0.id == itemID }) else { continue }
                $0.collections[ci].items[ii].bookmarkData = bookmark
                $0.collections[ci].items[ii].urlString = target.absoluteString
                $0.collections[ci].items[ii].iconPNGData = nil
                return
            }
        }
        IconProvider.invalidateTileImages()
        if let item = findItem(itemID) {
            enqueueFileThumbnailIfNeeded(item)
            enqueueWebLinkEnrichment(item)
        }
    }

    /// Clone for Option-drag copy — managed paste files and icon sidecars are duplicated here (commit time).
    /// Returns `nil` when the item owns a `pasted-images/` file and that file could not be copied
    /// (never share one managed path across two tiles — Remove/Trash would recycle both).
    private func makeItemClone(of original: LauncherItem) -> LauncherItem? {
        var clone = original
        clone.id = UUID()
        clone.lastOpenedAt = nil
        // Managed paste files are owned by one item — copy so Remove on either side stays independent.
        // Prefer a managed `urlString` when the bookmark followed the original into the Trash.
        if let sourceURL = managedPasteSource(of: original) {
            guard let copied = PastedImageStore.duplicateIfManaged(sourceURL) else {
                // `duplicateIfManaged` already beeps + logs.
                return nil
            }
            clone.bookmarkData = MinimalBookmark.data(for: copied)
            clone.urlString = copied.absoluteString
        }
        if let png = original.iconPNGData ?? ItemIconStore.load(itemID: original.id) {
            if ItemIconStore.save(itemID: clone.id, pngData: png) {
                clone.iconPNGData = png
            } else {
                clone.iconPNGData = nil
            }
        }
        return clone
    }

    /// Option-drag copy onto the same collection: insert a clone and place it at `point`.
    /// - Returns: `false` when nothing was copied (missing item, or the managed-paste clone failed).
    @discardableResult
    func copyItem(_ itemID: UUID, toPoint point: CGPoint, canvasSize: CGSize) -> Bool {
        guard !isPresentingBlockingUI else { return false }
        guard let original = findItem(itemID) else { return false }
        guard let clone = makeItemClone(of: original) else { return false }
        withAnimation(Self.layoutAnimation) {
            mutate {
                for ci in $0.collections.indices {
                    guard $0.collections[ci].items.contains(where: { $0.id == itemID }) else { continue }
                    $0.collections[ci].items.append(clone)
                    $0.collections[ci].items = SnapToGrid.placeReplacing(
                        itemID: clone.id,
                        proposed: point,
                        items: $0.collections[ci].items,
                        settings: $0.settings,
                        canvasSize: canvasSize
                    )
                    return
                }
            }
        }
        return true
    }

    /// Option-drag copy of one or more tiles onto another collection. Atomic: if any managed-paste
    /// clone fails, discard partial sidecars/pastes and leave the store unchanged.
    /// - Returns: `false` when nothing was copied (empty set, missing collection, or clone failure).
    @discardableResult
    func copyItems(_ itemIDs: Set<UUID>, toCollection collectionID: UUID) -> Bool {
        guard !isPresentingBlockingUI else { return false }
        guard !itemIDs.isEmpty else { return false }
        guard state.collections.contains(where: { $0.id == collectionID }) else { return false }
        var originals: [LauncherItem] = []
        for id in itemIDs {
            if let item = findItem(id) { originals.append(item) }
        }
        guard !originals.isEmpty else { return false }
        originals.sort {
            if $0.gridRow != $1.gridRow { return $0.gridRow < $1.gridRow }
            return $0.gridColumn < $1.gridColumn
        }

        var clones: [LauncherItem] = []
        clones.reserveCapacity(originals.count)
        for original in originals {
            guard let clone = makeItemClone(of: original) else {
                discardAbortedClones(clones)
                return false
            }
            clones.append(clone)
        }

        withAnimation(Self.layoutAnimation) {
            mutate {
                guard let dest = $0.collections.firstIndex(where: { $0.id == collectionID }) else { return }
                let prefs = $0.settings
                var occupied = Set($0.collections[dest].items.map { SnapToGrid.cell(of: $0) })
                let canvas = canvasSizeFromWindowSettings()
                // Fully-visible columns only — do not pack into an overhang that would add a right chevron.
                let bounds = SnapToGrid.placementGridBounds(
                    canvasSize: canvas,
                    settings: prefs,
                    pitches: .make(items: $0.collections[dest].items, settings: prefs)
                )
                for var placed in clones {
                    let free = SnapToGrid.nearestFreeCell(
                        from: .init(column: 0, row: 0),
                        occupied: occupied,
                        bounds: bounds
                    )
                    placed.gridColumn = free.column
                    placed.gridRow = free.row
                    occupied.insert(free)
                    $0.collections[dest].items.append(placed)
                }
                SnapToGrid.applyCompressedPositions(
                    items: &$0.collections[dest].items,
                    settings: $0.settings
                )
            }
        }
        // Same cleanup as a sidebar click — clears canvas selection pointing at the source collection.
        selectCollection(collectionID)
        return true
    }

    /// Option-drag copy of a multi-selection onto its own canvas: clones land where the group was
    /// dropped (`SnapToGrid.groupLanding`); originals stay. Atomic like `copyItems(_:toCollection:)`.
    /// - Returns: `false` when nothing was copied (no-op landing, or a managed-paste clone failed).
    @discardableResult
    func copyItems(_ itemIDs: Set<UUID>, primaryID: UUID, toPoint point: CGPoint, canvasSize: CGSize) -> Bool {
        guard !isPresentingBlockingUI else { return false }
        guard let ci = state.collections.firstIndex(where: { $0.items.contains { $0.id == primaryID } }) else {
            return false
        }
        let items = state.collections[ci].items
        guard let landing = SnapToGrid.groupLanding(
            primaryID: primaryID,
            itemIDs: itemIDs,
            proposed: point,
            items: items,
            settings: state.settings,
            canvasSize: canvasSize
        ) else { return false }

        var clones: [LauncherItem] = []
        var cloneLanding: [UUID: SnapToGrid.Cell] = [:]
        for original in items {
            guard let cell = landing[original.id] else { continue }
            guard let clone = makeItemClone(of: original) else {
                discardAbortedClones(clones)
                return false
            }
            clones.append(clone)
            cloneLanding[clone.id] = cell
        }

        let collectionID = state.collections[ci].id
        withAnimation(Self.layoutAnimation) {
            mutate {
                guard let ci = $0.collections.firstIndex(where: { $0.id == collectionID }) else { return }
                $0.collections[ci].items = SnapToGrid.placeGroup(
                    cloneLanding,
                    items: $0.collections[ci].items + clones,
                    settings: $0.settings,
                    canvasSize: canvasSize
                )
            }
        }
        return true
    }

    /// Roll back icon / managed-paste sidecars from clones that never entered the store.
    private func discardAbortedClones(_ clones: [LauncherItem]) {
        ItemIconStore.remove(itemIDs: Set(clones.map(\.id)))
        for clone in clones {
            for url in managedPasteURLs(of: clone) {
                PastedImageStore.removeIfManaged(url)
            }
        }
    }

    /// End of a move drag: take the drop cell; displace others only as needed (gap-preserving row shift).
    func finalizeItemPlacement(_ itemID: UUID, at point: CGPoint, canvasSize: CGSize) {
        guard !isPresentingBlockingUI else { return }
        withAnimation(Self.layoutAnimation) {
            mutate {
                for ci in $0.collections.indices {
                    guard $0.collections[ci].items.contains(where: { $0.id == itemID }) else { continue }
                    $0.collections[ci].items = SnapToGrid.placeReplacing(
                        itemID: itemID,
                        proposed: point,
                        items: $0.collections[ci].items,
                        settings: $0.settings,
                        canvasSize: canvasSize
                    )
                    return
                }
            }
        }
    }

    /// End of a multi-item move drag on the canvas: each tile keeps its offset from the grabbed
    /// tile; others in the way flow right within their row (`SnapToGrid.placeGroup`).
    /// - Returns: `false` when the landing is a no-op (every tile on its own cell).
    @discardableResult
    func finalizeItemsPlacement(
        _ itemIDs: Set<UUID>,
        primaryID: UUID,
        at point: CGPoint,
        canvasSize: CGSize
    ) -> Bool {
        guard let ci = state.collections.firstIndex(where: { $0.items.contains { $0.id == primaryID } }),
              let landing = SnapToGrid.groupLanding(
                  primaryID: primaryID,
                  itemIDs: itemIDs,
                  proposed: point,
                  items: state.collections[ci].items,
                  settings: state.settings,
                  canvasSize: canvasSize
              )
        else { return false }
        guard !isPresentingBlockingUI else { return false }
        withAnimation(Self.layoutAnimation) {
            mutate {
                $0.collections[ci].items = SnapToGrid.placeGroup(
                    landing,
                    items: $0.collections[ci].items,
                    settings: $0.settings,
                    canvasSize: canvasSize
                )
            }
        }
        return true
    }

    /// Add a web link, then fill favicon / page title once the HTML fetch completes.
    func addWebLink(_ item: LauncherItem, landing: SnapToGrid.Cell? = nil) {
        addItemFromFinder(item, landing: landing)
        enqueueWebLinkEnrichment(item)
    }

    /// Restart favicon / title / poster work that hide cancelled, for items that still exist.
    func resumeInterruptedEnrichment() {
        let ids = interruptedEnrichmentIDs
        interruptedEnrichmentIDs = []
        for id in ids {
            guard let item = findItem(id) else { continue }
            enqueueWebLinkEnrichment(item)
            enqueueFileThumbnailIfNeeded(item)
        }
    }

    private func enqueueWebLinkEnrichment(_ item: LauncherItem) {
        guard item.kind == .url, let pageURL = ItemURLResolver.resolve(item) else { return }
        webLinkEnricher.enrich(
            item: item,
            pageURL: pageURL,
            itemExists: { [weak self] id in self?.findItem(id) != nil },
            setIcon: { [weak self] id, png in self?.setItemIcon(id, pngData: png) },
            setDisplayName: { [weak self] id, name, expected in
                self?.setItemDisplayName(id, to: name, onlyIfCurrentEquals: expected)
            }
        )
    }

    private func setItemIcon(_ itemID: UUID, pngData: Data) {
        // Memory icon must match the sidecar — skip session update when disk write fails.
        guard ItemIconStore.save(itemID: itemID, pngData: pngData) else { return }
        mutate {
            for ci in $0.collections.indices {
                guard let ii = $0.collections[ci].items.firstIndex(where: { $0.id == itemID }) else { continue }
                $0.collections[ci].items[ii].iconPNGData = pngData
                return
            }
        }
    }

    /// Async favicon/title path: only rename if the user has not already changed the label.
    private func setItemDisplayName(_ itemID: UUID, to name: String, onlyIfCurrentEquals expected: String) {
        withAnimation(Self.layoutAnimation) {
            mutate {
                for ci in $0.collections.indices {
                    guard let ii = $0.collections[ci].items.firstIndex(where: { $0.id == itemID }) else { continue }
                    guard $0.collections[ci].items[ii].displayName == expected else { return }
                    $0.collections[ci].items[ii].displayName = name
                    // Title line count can change occupied row pitch.
                    SnapToGrid.applyCompressedPositions(
                        items: &$0.collections[ci].items,
                        settings: $0.settings
                    )
                    return
                }
            }
        }
    }

    /// Adds a Finder-origin item. Pass `openWithWorkspaceApp` when Open With was chosen for this
    /// tile — resolve the handler once for the whole batch (see `CanvasView.commitPendingDrop`).
    func addItemFromFinder(
        _ item: LauncherItem,
        openWithWorkspaceApp: CodeWorkspaceAppLocator.App? = nil,
        landing: SnapToGrid.Cell? = nil
    ) {
        var prepared = item
        if let editor = openWithWorkspaceApp {
            prepared.openWithBundleIdentifier = editor.bundleIdentifier
            prepared.openWithBookmarkData = MinimalBookmark.data(for: editor.url)
        }
        // Place with collision-aware insert into current collection.
        let canvas = canvasSizeFromWindowSettings()
        guard let collection = selectedCollection else { return }
        let proposed = prepared.position
        var items = collection.items
        if let landing {
            // Keyboard ⌘V already chose the free cell. Do not re-probe the tile origin —
            // at empty-row factor ≤ 0.3 the icon-center offset falls into a later row.
            prepared.gridColumn = landing.column
            prepared.gridRow = landing.row
            items.append(prepared)
            items = SnapToGrid.placeReplacing(
                itemID: prepared.id,
                at: landing,
                items: items,
                settings: state.settings,
                canvasSize: canvas
            )
        } else {
            // Provisional grid from the drop point so empty-row geometry matches the visual target
            // before `placeReplacing` commits (defaults of 0,0 skew half-height strips). Same probe as
            // the commit — icon center in the drag grid without the new tile — so the strip it fills
            // grows downward around the icon instead of pulling the landing a row up.
            let provisional = SnapToGrid.cell(
                for: proposed,
                items: collection.items,
                settings: state.settings,
                bounds: SnapToGrid.gridBounds(
                    canvasSize: canvas,
                    settings: state.settings,
                    pitches: .make(items: collection.items, settings: state.settings)
                )
            )
            prepared.gridColumn = provisional.column
            prepared.gridRow = provisional.row
            items.append(prepared)
            items = SnapToGrid.placeReplacing(
                itemID: prepared.id,
                proposed: proposed,
                items: items,
                settings: state.settings,
                canvasSize: canvas
            )
        }
        withAnimation(Self.layoutAnimation) {
            mutate {
                guard let ci = $0.collections.firstIndex(where: { $0.id == collection.id }) else { return }
                $0.collections[ci].items = items
            }
        }
        enqueueFileThumbnailIfNeeded(prepared)
    }

    /// Image / video files: async Quick Look poster into `iconPNGData` (+ sidecar for launch hydrate).
    private func enqueueFileThumbnailIfNeeded(_ item: LauncherItem) {
        guard item.kind == .file,
              let url = ItemURLResolver.resolve(item),
              FileThumbnailGenerator.isSupported(at: url) else { return }
        fileThumbnailEnricher.enrich(
            itemID: item.id,
            fileURL: url,
            itemExists: { [weak self] id in self?.findItem(id) != nil },
            setIcon: { [weak self] id, png in self?.setItemIcon(id, pngData: png) }
        )
    }

    func renameItem(_ itemID: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        withAnimation(Self.layoutAnimation) {
            mutate {
                for ci in $0.collections.indices {
                    if let ii = $0.collections[ci].items.firstIndex(where: { $0.id == itemID }) {
                        $0.collections[ci].items[ii].displayName = trimmed
                        // Title line count can change occupied row pitch.
                        SnapToGrid.applyCompressedPositions(
                            items: &$0.collections[ci].items,
                            settings: $0.settings
                        )
                        return
                    }
                }
            }
        }
    }

    func removeItem(_ itemID: UUID) {
        removeItems([itemID])
    }

    func removeItems(_ itemIDs: Set<UUID>) {
        guard !itemIDs.isEmpty else { return }
        let managedPasteURLs = itemIDs.flatMap { id -> [URL] in
            guard let item = findItem(id) else { return [] }
            return managedPasteURLs(of: item)
        }
        webLinkEnricher.cancel(itemIDs: itemIDs)
        fileThumbnailEnricher.cancel(itemIDs: itemIDs)
        withAnimation(Self.layoutAnimation) {
            mutate {
                for ci in $0.collections.indices {
                    let before = $0.collections[ci].items.count
                    $0.collections[ci].items.removeAll { itemIDs.contains($0.id) }
                    guard $0.collections[ci].items.count != before else { continue }
                    SnapToGrid.applyCompressedPositions(
                        items: &$0.collections[ci].items,
                        settings: $0.settings
                    )
                }
            }
        }
        selectedItemIDs.subtract(itemIDs)
        // Sidecars after a successful write: a failed save relaunches the tiles, which still need PNGs.
        guard flushPendingSave() else { return }
        ItemIconStore.remove(itemIDs: itemIDs)
        for url in managedPasteURLs {
            PastedImageStore.removeIfManaged(url)
        }
    }

    func moveItem(_ itemID: UUID, toCollection collectionID: UUID) {
        moveItems([itemID], toCollection: collectionID)
    }

    func moveItems(_ itemIDs: Set<UUID>, toCollection collectionID: UUID) {
        guard !isPresentingBlockingUI else { return }
        guard !itemIDs.isEmpty else { return }
        guard state.collections.contains(where: { $0.id == collectionID }) else { return }
        var moving: [LauncherItem] = []
        for id in itemIDs {
            if let item = findItem(id) { moving.append(item) }
        }
        guard !moving.isEmpty else { return }
        moving.sort {
            if $0.gridRow != $1.gridRow { return $0.gridRow < $1.gridRow }
            return $0.gridColumn < $1.gridColumn
        }
        withAnimation(Self.layoutAnimation) {
            mutate {
                guard let dest = $0.collections.firstIndex(where: { $0.id == collectionID }) else { return }
                for ci in $0.collections.indices {
                    let before = $0.collections[ci].items.count
                    $0.collections[ci].items.removeAll { itemIDs.contains($0.id) }
                    guard $0.collections[ci].items.count != before else { continue }
                    SnapToGrid.applyCompressedPositions(
                        items: &$0.collections[ci].items,
                        settings: $0.settings
                    )
                }
                let prefs = $0.settings
                var occupied = Set($0.collections[dest].items.map { SnapToGrid.cell(of: $0) })
                let canvas = canvasSizeFromWindowSettings()
                // Fully-visible columns only — do not pack into an overhang that would add a right chevron.
                let bounds = SnapToGrid.placementGridBounds(
                    canvasSize: canvas,
                    settings: prefs,
                    pitches: .make(items: $0.collections[dest].items, settings: prefs)
                )
                for var item in moving {
                    let free = SnapToGrid.nearestFreeCell(
                        from: .init(column: 0, row: 0),
                        occupied: occupied,
                        bounds: bounds
                    )
                    item.gridColumn = free.column
                    item.gridRow = free.row
                    occupied.insert(free)
                    $0.collections[dest].items.append(item)
                }
                SnapToGrid.applyCompressedPositions(
                    items: &$0.collections[dest].items,
                    settings: $0.settings
                )
            }
        }
        // Destination switch clears canvas selection / multi-select (same as a sidebar click).
        selectCollection(collectionID)
    }


    /// Canvas size for placement without a live GeometryReader.
    /// Prefer the live window (a show may cap it without saving); fall back to persisted size.
    private func canvasSizeFromWindowSettings() -> CGSize {
        let windowWidth = liveWindowContentSize.map { Double($0.width) } ?? state.settings.windowWidth
        let windowHeight = liveWindowContentSize.map { Double($0.height) } ?? state.settings.windowHeight
        let sidebar = WindowMetrics.clampedSidebarWidth(
            state.settings.sidebarWidth,
            containerWidth: windowWidth
        )
        return CGSize(
            width: max(
                WindowMetrics.minCanvasWidth,
                windowWidth - sidebar - WindowMetrics.splitterThickness
            ),
            height: windowHeight - WindowMetrics.canvasTopInset
        )
    }

    /// Apply the same tile background to every id (mass edit from multi-select Background…).
    func setItemsBackground(_ itemIDs: Set<UUID>, color: HexColor?) {
        guard !itemIDs.isEmpty else { return }
        mutate {
            for ci in $0.collections.indices {
                for ii in $0.collections[ci].items.indices where itemIDs.contains($0.collections[ci].items[ii].id) {
                    $0.collections[ci].items[ii].backgroundColor = color
                }
            }
        }
    }

    /// Managed paste files this tile owns: live resolve and stored `urlString` (bookmark may have
    /// followed the file into the Trash while the owned copy is still in `pasted-images/`).
    func managedPasteURLs(of item: LauncherItem) -> [URL] {
        var seen: Set<String> = []
        var urls: [URL] = []
        let candidates = [
            ItemURLResolver.resolve(item),
            ItemURLResolver.storedFileURL(from: item.urlString),
        ]
        for url in candidates.compactMap({ $0 }) where PastedImageStore.isManaged(url) {
            let path = url.resolvingSymlinksInPath().standardizedFileURL.path
            guard seen.insert(path).inserted else { continue }
            urls.append(url)
        }
        return urls
    }

    /// File to duplicate for Option-clone: managed resolve, else managed `urlString`.
    private func managedPasteSource(of item: LauncherItem) -> URL? {
        managedPasteURLs(of: item).first
    }

    func setApplyTimeZone(for itemID: UUID, enabled: Bool) {
        mutate {
            for ci in $0.collections.indices {
                if let ii = $0.collections[ci].items.firstIndex(where: { $0.id == itemID }) {
                    $0.collections[ci].items[ii].applyTimeZone = enabled
                    return
                }
            }
        }
    }

    func setOpenWith(for itemID: UUID, bundleID: String?, bookmark: Data?) {
        mutate {
            for ci in $0.collections.indices {
                if let ii = $0.collections[ci].items.firstIndex(where: { $0.id == itemID }) {
                    // App items never store Open With (launch always opens the app itself).
                    if !$0.collections[ci].items[ii].supportsOpenWith,
                       bundleID != nil || bookmark != nil {
                        return
                    }
                    $0.collections[ci].items[ii].openWithBundleIdentifier = bundleID
                    $0.collections[ci].items[ii].openWithBookmarkData = bookmark
                    return
                }
            }
        }
    }
}
