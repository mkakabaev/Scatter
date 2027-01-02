import Foundation
import AppKit

extension AppStore {
    func requestSettings() {
        backgroundPicker = nil
        clearSearch()
        clearCanvasSelection()
        onRequestSettings?()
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

    func requestPaste() {
        backgroundPicker = nil
        if canvasViewMode == .names {
            canvasViewMode = .grid
            pendingGridAction = .paste
        }
        pasteRequestID &+= 1
    }

    func setCanvasViewMode(_ mode: CanvasViewMode) {
        canvasViewMode = mode
        if mode == .grid {
            nameListScreenFrame = nil
        }
    }

    /// Names-mode Add… / Paste: show the grid, then let CanvasView finish the command.
    func requestGridAction(_ action: PendingGridAction) {
        backgroundPicker = nil
        canvasViewMode = .grid
        pendingGridAction = action
        if action == .paste {
            pasteRequestID &+= 1
        }
    }

    func consumePendingGridAction() -> PendingGridAction? {
        let action = pendingGridAction
        pendingGridAction = nil
        return action
    }

    /// Record the launcher’s live content size so ingest / auto-place match the window on screen.
    func noteLiveWindowContentSize(_ size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        liveWindowContentSize = size
    }

    func showMainWindow() {
        let wasVisible = isMainWindowVisible
        isMainWindowVisible = true
        if !wasVisible {
            clearSearch()
            mainWindowShowCount += 1
            IconProvider.invalidateTileImages()
            refreshRecentItemIDs()
            onMainWindowVisibilityChanged?(true)
            resumeInterruptedEnrichment()
        }
    }

    func hideMainWindow() {
        let wasVisible = isMainWindowVisible
        // Clear visibility before `QuickLookPreview.shared.close()` so `onSessionEnd` does not re-raise.
        isMainWindowVisible = false
        resetTransientSession(preserveCanvasSelection: true, preserveLibraryAlerts: true)
        if wasVisible {
            onMainWindowVisibilityChanged?(false)
        }
    }

    /// Tear down all transient UI chrome, alerts, previews, and in-flight enrichers.
    /// Shared by `hideMainWindow()` and `applyReloadedLibrary(_:)` so they cannot drift.
    func resetTransientSession(preserveCanvasSelection: Bool, preserveLibraryAlerts: Bool = false) {
        QuickLookPreview.shared.close()
        clearSearch()
        interruptedEnrichmentIDs.formUnion(webLinkEnricher.cancelAll())
        interruptedEnrichmentIDs.formUnion(fileThumbnailEnricher.cancelAll())
        if !preserveCanvasSelection {
            clearCanvasSelection()
        }
        backgroundPicker = nil
        ItemColorPanel.dismiss()
        if preserveLibraryAlerts {
            switch mainWindowAlert {
            case .loadFailure, .saveFailure:
                break
            default:
                mainWindowAlert = nil
            }
        } else {
            mainWindowAlert = nil
        }
        activeBlockingModals.removeAll()
        dismissViewModalsRequestID &+= 1
    }

    func setBlockingModal(_ modal: BlockingModal, active: Bool) {
        if active {
            activeBlockingModals.insert(modal)
        } else {
            activeBlockingModals.remove(modal)
        }
    }

    /// An alert or dialog owns the main window. Launcher keys, the collection wheel, Escape-hide,
    /// and canvas item menus all stand down while this is true.
    var isPresentingBlockingUI: Bool {
        mainWindowAlert != nil || !activeBlockingModals.isEmpty || isRestoringSnapshot
    }

    /// Single Escape / cancel hierarchy for KeyMonitor and `LauncherWindow`.
    /// Search session active → close overlay only (never hide the window); a multi-selection
    /// under it survives until the next Escape.
    /// Colors first (it may stay key while the launcher still receives cancel via the well’s
    /// responder chain); then the background palette; never hide under a still-open Colors window.
    func handleMainWindowCancel() {
        if isPresentingBlockingUI { return }
        if suppressHideFromCancel { return }
        if dismissItemColorPanelAndPalette() { return }
        if isSearching {
            clearSearch()
            return
        }
        if isMultiSelecting {
            clearCanvasSelection()
            return
        }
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
        mainWindowAlert = .openFailure(
            itemName: itemName,
            message: message,
            recoveryCommand: recoveryCommand
        )
        showMainWindow()
    }

    /// Same window behavior as `reportOpenFailure`, with trashed / missing recovery buttons.
    func reportUnavailableItem(
        itemID: UUID,
        itemName: String,
        message: String,
        target: ItemOpener.UnavailableTarget
    ) {
        mainWindowAlert = .unavailableItem(itemID: itemID, itemName: itemName, message: message, target: target)
        showMainWindow()
    }

    func reportSaveFailure(_ message: String) {
        mainWindowAlert = .saveFailure(message: message)
        showMainWindow()
    }

    /// Ingest aborted (e.g. Open With {App} chosen but the workspace handler is missing). Does not use open-failure copy.
    func reportIngestFailure(_ message: String) {
        mainWindowAlert = .ingestFailure(message: message)
    }

    func clearMainWindowAlert() {
        mainWindowAlert = nil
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
