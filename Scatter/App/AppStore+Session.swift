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
    private func collectionID(atScreenPoint point: CGPoint) -> UUID? {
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
        guard itemDragHoverCollectionID != nil else { return }
        itemDragHoverCollectionID = nil
    }

    func requestPaste() {
        backgroundPicker = nil
        pasteRequestID &+= 1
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
        isPresentingSnapshotRestore = false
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
            || isPresentingSnapshotRestore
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
    private func dismissItemColorPanelAndPalette() -> Bool {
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
}
