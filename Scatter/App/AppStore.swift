import Foundation
import Combine
import AppKit
import SwiftUI

@MainActor
final class AppStore: ObservableObject {
    @Published private(set) var state: AppState
    @Published var searchQuery: String = ""
    /// True while the type-to-search overlay session is open (may have an empty query).
    /// Set via AppStore session APIs (extensions live in sibling files).
    @Published var isSearchSessionActive = false
    /// Highlight in the search overlay results list only — never drives canvas selection.
    @Published var searchSelectedItemID: UUID?
    /// Canvas selection for the open collection. Transient; not persisted.
    /// Cardinality drives UI: 0 none, 1 single (keyboard / open / drag), 2+ multi chrome.
    @Published var selectedItemIDs: Set<UUID> = []

    /// Sole selected tile when `selectedItemIDs.count == 1` (Return / arrows / Space).
    var selectedItemID: UUID? { selectedItemIDs.count == 1 ? selectedItemIDs.first : nil }

    /// Two or more tiles selected (multi context menu; no open / arrows / Space).
    var isMultiSelecting: Bool { selectedItemIDs.count >= 2 }
    @Published var isMainWindowVisible: Bool = false
    /// Incremented each time Settings should be shown (edge-trigger-safe reopen).
    @Published var settingsRequestID: Int = 0
    /// Incremented each time the canvas should paste from the clipboard (⌘V).
    @Published var pasteRequestID: Int = 0
    /// Open tile Background… palette. Owns the target ID set (snapshotted at open). Transient; not persisted.
    @Published var backgroundPicker: BackgroundPickerSession?

    /// Non-empty set of item IDs the Background… palette is editing.
    struct BackgroundPickerSession: Equatable {
        let itemIDs: Set<UUID>

        init?(itemIDs: Set<UUID>) {
            guard !itemIDs.isEmpty else { return nil }
            self.itemIDs = itemIDs
        }
    }
    
    struct OpenFailure: Equatable {
        var itemName: String
        var message: String
        /// Terminal command the user can run to clear blocking xattrs. Not executed by this app.
        var recoveryCommand: String? = nil
    }
    
    /// Transient launch failure shown as an alert on the main window. Not persisted.
    @Published var openFailure: OpenFailure?
    
    /// Transient ingest failure (e.g. workspace-handler app missing on drop). Not persisted.
    @Published var ingestFailureMessage: String?
    /// True while an external app launch is in flight. Suppresses main-panel raise on `applicationDidBecomeActive`.
    @Published var isLaunchingExternalApp = false
    /// Nested launch depth behind `isLaunchingExternalApp` (overlapping opens must not clear the guard early).
    var externalLaunchDepth = 0
    /// After ending search, field-editor teardown can re-enter `cancelOperation` in the same turn — ignore hide.
    var suppressHideFromCancel = false
    /// Finder-drop “Default / Open With {App}” dialog is up. Suppresses launcher key handling.
    @Published var isPresentingItemOpenChoice = false
    /// Item Rename… alert is up. Suppresses launcher key handling (same as collection rename).
    @Published var isPresentingItemRename = false
    /// New Collection / Rename Collection / Delete Collection alert is up. Suppresses Escape-hide via `handleMainWindowCancel`.
    @Published var isPresentingCollectionAlert = false
    /// Transient save failure shown as an alert on the main window. Not persisted.
    @Published var saveFailureMessage: String?
    /// Launch found `state.json` unusable or partly undecodable. Shown once as an alert; not persisted.
    @Published var loadFailureMessage: String?
    /// Snapshot restore confirm sheet is up. Suppresses launcher key handling.
    @Published var isPresentingSnapshotRestore = false
    /// Bumped after a successful drop-restore so `AppDelegate` can reapply window content size.
    @Published private(set) var libraryRestoreID: Int = 0
    /// AppKit screen frames for sidebar collection rows (item-drag icon-center hit-testing). Not published.
    var sidebarRowFramesGlobal: [UUID: CGRect] = [:]
    /// Collection under an in-progress normal-mode item drag (sidebar drop hover). Transient; not persisted.
    @Published var itemDragHoverCollectionID: UUID?

    private let persister: StatePersister

    let webLinkEnricher = WebLinkEnricher()
    
    let fileThumbnailEnricher = FileThumbnailEnricher()

    static let layoutAnimation: Animation = .spring(response: 0.32, dampingFraction: 0.86)

    var sortedCollections: [AppState.Collection] {
        state.collections.sorted { $0.sortIndex < $1.sortIndex }
    }

    var selectedCollection: AppState.Collection? {
        guard let id = state.settings.selectedCollectionID else {
            return sortedCollections.first
        }
        return state.collections.first { $0.id == id } ?? sortedCollections.first
    }

    /// Items on the active collection canvas (never filtered by search — search uses overlay).
    var visibleItems: [LauncherItem] {
        selectedCollection?.items ?? []
    }

    /// Overlay session is open (query may be empty).
    var isSearching: Bool { isSearchSessionActive }

    init() {
        let persister = StatePersister()
        self.persister = persister
        state = persister.bootstrap()
        if let problem = persister.loadProblem {
            // The layout on screen is not the one that was saved — say so instead of starting hidden.
            loadFailureMessage = problem.message
            isMainWindowVisible = true
        }
        persister.onSaveFailure = { [weak self] _ in
            self?.reportSaveFailure(
                "Couldn’t save your layout. Check disk space and permissions for Application Support."
            )
        }
    }

    /// Canvas size implied by persisted window + sidebar (for placement without a live GeometryReader).
    func canvasSizeFromWindowSettings() -> CGSize {
        let sidebar = WindowMetrics.clampedSidebarWidth(
            state.settings.sidebarWidth,
            containerWidth: state.settings.windowWidth
        )
        return CGSize(
            width: max(
                WindowMetrics.minCanvasWidth,
                state.settings.windowWidth - sidebar - WindowMetrics.splitterThickness
            ),
            height: state.settings.windowHeight
        )
    }

    func findItem(_ id: UUID) -> LauncherItem? {
        for collection in state.collections {
            if let item = collection.items.first(where: { $0.id == id }) {
                return item
            }
        }
        return nil
    }

    /// Cancel any pending debounce and write `state.json` now (e.g. on quit).
    func flushPendingSave() {
        persister.flush(state)
    }

    /// Replace the on-disk library from a `.scatterlib` and reload into memory (no process restart).
    /// Cancels any pending save first so stale memory cannot overwrite the restore.
    @discardableResult
    func restoreSnapshot(from snapshotURL: URL) -> Bool {
        persister.cancelPendingSave()
        do {
            try LibrarySnapshot.restore(
                from: snapshotURL,
                into: AppIdentity.applicationSupportDirectory
            )
        } catch {
            Feedback.report("snapshot restore failed", error: error)
            reportIngestFailure(
                error.localizedDescription.isEmpty
                    ? "Couldn’t restore that snapshot."
                    : error.localizedDescription
            )
            return false
        }
        applyReloadedLibrary(persister.reloadFromDisk())
        return true
    }

    /// After disk replace: adopt new state, clear session chrome, bump `libraryRestoreID`.
    private func applyReloadedLibrary(_ newState: AppState) {
        QuickLookPreview.shared.close()
        clearSearch()
        clearCanvasSelection()
        clearItemDragHover()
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
        webLinkEnricher.cancelAll()
        fileThumbnailEnricher.cancelAll()
        state = newState
        if let problem = persister.loadProblem {
            loadFailureMessage = problem.message
        }
        libraryRestoreID &+= 1
        showMainWindow()
    }

    func mutate(_ body: (inout AppState) -> Void) {
        var copy = state
        body(&copy)
        state = copy
        // Skip write if `self` is gone — never fall back to this mutate’s snapshot (stale vs later mutates).
        persister.scheduleSave { [weak self] in
            self?.state
        }
    }
}
