import Foundation
import AppKit

extension AppStore {
    func requestSettings() {
        backgroundPicker = nil
        clearItemDragHover()
        clearSearch()
        clearCanvasSelection()
        settingsRequestID &+= 1
    }

    /// Open Background… for an already-resolved non-empty target set (no-op if empty).
    func openBackgroundPicker(for itemIDs: Set<UUID>) {
        backgroundPicker = BackgroundPickerSession(itemIDs: itemIDs)
    }

    /// Drop picker targets that left the open collection; dismiss when none remain.
    func pruneBackgroundPicker(toVisibleIDs ids: Set<UUID>) {
        guard let session = backgroundPicker else { return }
        backgroundPicker = BackgroundPickerSession(itemIDs: session.itemIDs.intersection(ids))
    }

    /// Space preview: keyDown shows non-key peek immediately; keyUp commits sticky or dismisses.
    /// Sticky panel + Space keyDown closes. Beep when the selection is not previewable.
    func handleSpacePreviewKeyDown() {
        if QuickLookPreview.shared.isSticky {
            QuickLookPreview.shared.close()
            return
        }
        if QuickLookPreview.shared.isAwaitingSpaceKeyUp {
            return
        }
        ensureCanvasSelectionFromPointer()
        guard let id = selectedItemID,
              let item = findItem(id),
              let target = quickLookTarget(for: item)
        else {
            Feedback.somethingWentWrong()
            return
        }
        presentQuickLook(target, spacePress: true)
    }

    /// Completes a press started by `handleSpacePreviewKeyDown` (must run even when QL stole key).
    func handleSpacePreviewKeyUp() {
        QuickLookPreview.shared.handleSpaceKeyUp()
    }

    /// Item context menu Quick Look — sticky immediately. Same resolve rules as Space (beep if not previewable).
    func showQuickLook(for item: LauncherItem) {
        guard let target = quickLookTarget(for: item) else {
            Feedback.somethingWentWrong()
            return
        }
        presentQuickLook(target, spacePress: false)
    }

    /// File/app/folder path on disk, or a temp `.webloc` for http(s) URL tiles (Finder-style page preview).
    private func quickLookTarget(for item: LauncherItem) -> (any QuickLookTarget)? {
        guard let resolved = ItemURLResolver.resolveDetailed(item) else { return nil }
        refreshStaleBookmarks(
            for: item.id,
            itemBookmark: resolved.refreshedBookmarkData,
            openWithBookmark: nil
        )
        if resolved.url.isFileURL {
            guard FileManager.default.fileExists(atPath: resolved.url.path) else { return nil }
            return FileQuickLookTarget(url: resolved.url)
        }
        guard resolved.url.isHTTP else { return nil }
        return ItemURLWebloc.make(
            itemID: item.id,
            pageURL: resolved.url,
            title: item.displayName,
            iconPNGData: nil
        )
    }

    private func presentQuickLook(_ target: any QuickLookTarget, spacePress: Bool) {
        let cleanup = { target.cleanup() }
        if spacePress {
            QuickLookPreview.shared.beginSpacePress(fileURL: target.previewFileURL, cleanup: cleanup)
        } else {
            QuickLookPreview.shared.showSticky(fileURL: target.previewFileURL, cleanup: cleanup)
        }
    }

    func updateSidebarRowFrame(_ id: UUID, screenRect: CGRect?) {
        if let screenRect {
            sidebarRowFramesGlobal[id] = screenRect
        } else {
            sidebarRowFramesGlobal.removeValue(forKey: id)
        }
    }

    /// Sidebar collection under `point` in AppKit screen coordinates, if any.
    /// Vertical gaps between rows are assigned to the nearer neighbor so drop-hover doesn’t flicker.
    /// Empty chrome above/below the list stays a miss.
    func collectionID(atScreenPoint point: CGPoint) -> UUID? {
        let frames: [(id: UUID, frame: CGRect)] = sortedCollections.compactMap { collection in
            guard let frame = sidebarRowFramesGlobal[collection.id] else { return nil }
            return (collection.id, frame)
        }
        guard !frames.isEmpty else { return nil }

        for entry in frames where entry.frame.contains(point) {
            return entry.id
        }

        guard let minX = frames.map(\.frame.minX).min(),
              let maxX = frames.map(\.frame.maxX).max(),
              point.x >= minX, point.x <= maxX
        else { return nil }

        // AppKit screen Y grows upward — “above” a row is larger Y.
        for index in frames.indices {
            let frame = frames[index].frame
            let top = index == 0
                ? frame.maxY
                : (frames[index - 1].frame.minY + frame.maxY) / 2
            let bottom = index == frames.count - 1
                ? frame.minY
                : (frame.minY + frames[index + 1].frame.maxY) / 2
            if point.y <= top, point.y >= bottom {
                return frames[index].id
            }
        }
        return nil
    }

    /// Cross-collection destination under the icon center, if any (never the open collection).
    func itemDragSidebarTarget(atScreenPoint point: CGPoint) -> UUID? {
        guard let id = collectionID(atScreenPoint: point),
              id != selectedCollection?.id
        else { return nil }
        return id
    }

    func setItemDragHoverCollection(_ id: UUID?) {
        if itemDragHoverCollectionID != id {
            itemDragHoverCollectionID = id
            // Crossing into another collection clears canvas selection (same as a collection switch).
            if id != nil {
                clearCanvasSelection()
            }
        }
    }

    /// Clears sidebar drop-hover for an in-progress canvas item drag.
    func clearItemDragHover() {
        itemDragHoverCollectionID = nil
    }

    /// Empty-canvas context menu: clear canvas selection.
    func clearSelectionForEmptyContextMenu() {
        clearCanvasSelection()
    }

    func requestPaste() {
        backgroundPicker = nil
        pasteRequestID &+= 1
    }

    /// Shift-click: toggle membership in `selectedItemIDs` (no open). UI follows cardinality.
    func toggleItemSelection(_ itemID: UUID) {
        guard visibleItems.contains(where: { $0.id == itemID }) else { return }
        backgroundPicker = nil
        clearItemDragHover()
        clearSearch()
        if selectedItemIDs.contains(itemID) {
            selectedItemIDs.remove(itemID)
        } else {
            selectedItemIDs.insert(itemID)
        }
    }

    /// Drop IDs that are no longer on the open collection canvas.
    func pruneItemSelection(toVisibleIDs ids: Set<UUID>) {
        selectedItemIDs = selectedItemIDs.intersection(ids)
    }
    
    /// Replace canvas selection with a single tile. Draws the accent frame.
    func setCanvasSelection(_ id: UUID) {
        selectedItemIDs = [id]
    }

    func clearCanvasSelection() {
        selectedItemIDs = []
    }

    /// When keyboard focus is missing (or stale), adopt the tile under the pointer if any.
    /// No-op while multi-selecting (Return / Space are gated off separately).
    func ensureCanvasSelectionFromPointer() {
        guard !isMultiSelecting else { return }
        if let id = selectedItemID, findItem(id) != nil { return }
        selectedItemIDs = []
        guard let id = WindowBackgroundDragNSView.itemIDUnderMouse(),
              visibleItems.contains(where: { $0.id == id }) else { return }
        setCanvasSelection(id)
    }


    func showMainWindow() {
        isMainWindowVisible = true
        clearSearch()
    }

    func hideMainWindow() {
        isMainWindowVisible = false
        QuickLookPreview.shared.close()
        clearSearch()
        webLinkEnricher.cancelAll()
        fileThumbnailEnricher.cancelAll()
        // Keep a singleton selection across hide/show; clear multi.
        clearItemDragHover()
        if isMultiSelecting {
            clearCanvasSelection()
        }
        backgroundPicker = nil
        ItemColorPanel.dismiss()
        openFailure = nil
        ingestFailureMessage = nil
        saveFailureMessage = nil
        loadFailureMessage = nil
        isPresentingItemOpenChoice = false
        isPresentingItemRename = false
        isPresentingCollectionAlert = false
    }

    /// An alert or dialog owns the main window. Launcher keys, the collection wheel, Escape-hide,
    /// and canvas item menus all stand down while this is true.
    var isPresentingBlockingUI: Bool {
        openFailure != nil
            || ingestFailureMessage != nil
            || saveFailureMessage != nil
            || loadFailureMessage != nil
            || isPresentingItemOpenChoice
            || isPresentingItemRename
            || isPresentingCollectionAlert
    }

    /// Single Escape / cancel hierarchy for KeyMonitor and `LauncherWindow`.
    /// Search session active → close overlay only (never hide the window).
    /// Colors first (it may stay key while the launcher still receives cancel via the well’s
    /// responder chain); then the background palette; never hide under a still-open Colors window.
    func handleMainWindowCancel() {
        if isPresentingBlockingUI { return }
        if dismissItemColorPanelAndPalette() { return }
        if isMultiSelecting {
            clearCanvasSelection()
            return
        }
        if isSearchSessionActive {
            clearSearch()
            return
        }
        if suppressHideFromCancel { return }
        hideMainWindow()
    }

    /// Closes the shared Colors window and the tile palette. Returns true if either was up.
    /// Suppresses a follow-up `cancelOperation` on the same Escape so the launcher stays visible.
    @discardableResult
    func dismissItemColorPanelAndPalette() -> Bool {
        let panelUp = NSColorPanel.shared.isVisible
        let paletteUp = backgroundPicker != nil
        guard panelUp || paletteUp else { return false }
        ItemColorPanel.dismiss()
        backgroundPicker = nil
        suppressHideFromCancel = true
        DispatchQueue.main.async { [weak self] in
            self?.suppressHideFromCancel = false
        }
        return true
    }

    /// Keep / bring up the main window and show a launch-error alert.
    /// Callers that began an external launch must `endExternalLaunch` themselves (this does not nest-clear).
    func reportOpenFailure(itemName: String, message: String, recoveryCommand: String? = nil) {
        openFailure = .init(itemName: itemName, message: message, recoveryCommand: recoveryCommand)
        showMainWindow()
    }

    func clearOpenFailure() {
        openFailure = nil
    }

    func reportSaveFailure(_ message: String) {
        saveFailureMessage = message
        showMainWindow()
    }

    func clearSaveFailure() {
        saveFailureMessage = nil
    }

    func clearLoadFailure() {
        loadFailureMessage = nil
    }

    /// Ingest aborted (e.g. Open With {App} chosen but the workspace handler is missing). Does not use open-failure copy.
    func reportIngestFailure(_ message: String) {
        ingestFailureMessage = message
    }

    func clearIngestFailure() {
        ingestFailureMessage = nil
    }

    func beginExternalLaunch() {
        externalLaunchDepth += 1
        isLaunchingExternalApp = true
    }

    func endExternalLaunch() {
        externalLaunchDepth = max(0, externalLaunchDepth - 1)
        isLaunchingExternalApp = externalLaunchDepth > 0
    }

    // MARK: - Search

    /// Saved-items search across **all** collections (no Spotlight).
    var searchResults: [SearchHit] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return [] }
        let queries = SearchLayoutTranslit.matchQueries(for: q)
        var hits: [SearchHit] = []
        for collection in sortedCollections {
            for item in collection.items {
                let name = item.displayName.lowercased()
                guard queries.contains(where: { name.contains($0) }) else { continue }
                hits.append(SearchHit(item: item, collectionName: collection.name))
            }
        }
        return hits.sorted {
            $0.item.displayName.localizedCaseInsensitiveCompare($1.item.displayName) == .orderedAscending
        }
    }

    func clearSearch() {
        let endingSession = isSearchSessionActive
        searchQuery = ""
        searchSelectedItemID = nil
        isSearchSessionActive = false
        // Dismissing the overlay tears down the search field editor; AppKit may then send
        // `cancelOperation` again. Without this, that second call would hide the window.
        if endingSession {
            suppressHideFromCancel = true
            DispatchQueue.main.async { [weak self] in
                self?.suppressHideFromCancel = false
            }
        }
    }

    private func beginSearchSessionIfNeeded() {
        guard !isSearchSessionActive else { return }
        SearchLayoutTranslit.invalidateInstallationCache()
        isSearchSessionActive = true
        if isMultiSelecting {
            clearCanvasSelection()
        }
    }

    func appendTypedCharacter(_ character: Character) {
        guard !character.isNewline else { return }
        beginSearchSessionIfNeeded()
        searchQuery.append(character)
        syncSearchSelection()
    }

    func setSearchQuery(_ query: String) {
        if !query.isEmpty || isSearchSessionActive {
            beginSearchSessionIfNeeded()
        }
        searchQuery = query
        syncSearchSelection()
    }

    private func syncSearchSelection() {
        let hits = searchResults
        if let current = searchSelectedItemID, hits.contains(where: { $0.item.id == current }) {
            return
        }
        searchSelectedItemID = hits.first?.item.id
    }

    func selectAdjacentSearchResult(delta: Int) {
        let hits = searchResults
        guard !hits.isEmpty else { return }
        guard let current = searchSelectedItemID,
              let idx = hits.firstIndex(where: { $0.item.id == current }) else {
            searchSelectedItemID = hits.first?.item.id
            return
        }
        let next = max(0, min(hits.count - 1, idx + delta))
        searchSelectedItemID = hits[next].item.id
    }
}

/// Preview file for Space / context Quick Look. `cleanup` runs when the panel session ends.
private protocol QuickLookTarget {
    var previewFileURL: URL { get }
    func cleanup()
}

private struct FileQuickLookTarget: QuickLookTarget {
    let previewFileURL: URL

    init(url: URL) {
        previewFileURL = url
    }

    func cleanup() {}
}

extension ItemURLWebloc: QuickLookTarget {
    var previewFileURL: URL { weblocFileURL }
}
