import Foundation
import Observation
import AppKit
import SwiftUI

@MainActor
@Observable
final class AppStore {
    private(set) var state: AppState {
        didSet { stateRevision &+= 1 }
    }

    /// Bumped on every `state` write; keys caches derived from the library (`searchResults`).
    @ObservationIgnored private(set) var stateRevision = 0

    /// Active type-to-search overlay session (non-nil iff the overlay is open; query may be empty).
    /// `@Observable` class (not struct) so keystrokes and ↑/↓ highlights only invalidate `SearchOverlayView`.
    @MainActor
    @Observable
    final class SearchSession {
        var query: String = ""
        /// Highlight in the search overlay results list only — never drives canvas selection.
        var selectedItemID: UUID?

        struct CachedResults {
            var query: String
            var stateRevision: Int
            var hits: [SearchHit]
        }

        @ObservationIgnored var cachedResults: CachedResults?
    }

    var searchSession: SearchSession?
    
    /// Grid vs name-list projection of the open collection. Memory only; survives hide.
    var canvasViewMode: CanvasViewMode = .grid

    /// After a names-mode ingest command switches to grid, CanvasView runs this on appear.
    var pendingGridAction: PendingGridAction?

    /// Viewport of the name list in AppKit screen coordinates, for wheel routing.
    @ObservationIgnored var nameListScreenFrame: CGRect?

    /// Canvas selection for the open collection. Transient; not persisted.
    /// Cardinality drives UI: 0 none, 1 single (keyboard / open / drag), 2+ multi chrome.
    var selectedItemIDs: Set<UUID> = []

    /// Sole selected tile when `selectedItemIDs.count == 1` (Return / arrows / Space).
    var selectedItemID: UUID? { selectedItemIDs.count == 1 ? selectedItemIDs.first : nil }

    /// Two or more tiles selected (multi context menu; no open / arrows / Space).
    var isMultiSelecting: Bool { selectedItemIDs.count >= 2 }

    /// Tile currently shown in Quick Look. May differ from canvas selection after a context-menu preview.
    var quickLookPreviewItemID: UUID?
    
    var isMainWindowVisible: Bool = false
    /// Bumped on every hidden → visible show. A slow launch confirmed after a hide + re-show
    /// compares it so it never hides the window the user brought back. Observed: canvas tiles re-read
    /// `IconProvider` (cleared on show) to pick up trashed / missing / moved targets.
    var mainWindowShowCount = 0

    /// Every opened item, newest first. Rebuilt on launcher show and library load only (`AppStore+Recents`).
    var recentItemIDs: [UUID] = []

    /// Incremented each time the canvas should paste from the clipboard (⌘V).
    var pasteRequestID: Int = 0

    /// Non-empty set of item IDs the Background… palette is editing.
    struct BackgroundPickerSession: Equatable {
        let itemIDs: Set<UUID>

        init?(itemIDs: Set<UUID>) {
            guard !itemIDs.isEmpty else { return nil }
            self.itemIDs = itemIDs
        }
    }
    
    /// Open tile Background… palette. Owns the target ID set (snapshotted at open). Transient; not persisted.
    var backgroundPicker: BackgroundPickerSession?
    
    /// Transient error alert shown on the main window. Not persisted.
    enum MainWindowAlert: Equatable {
        case openFailure(itemName: String, message: String, recoveryCommand: String? = nil)
        /// Item's own target is trashed / missing — offers Show in Trash / Locate… / Remove.
        case unavailableItem(itemID: UUID, itemName: String, message: String, target: ItemOpener.UnavailableTarget)
        case saveFailure(message: String)
        case loadFailure(message: String)
        case ingestFailure(message: String)

        var title: String {
            switch self {
            case .openFailure(let itemName, _, _),
                 .unavailableItem(_, let itemName, _, _):
                "Couldn’t Open \(itemName)"
            case .saveFailure:
                "Couldn’t Save Layout"
            case .loadFailure:
                "Couldn’t Load Layout"
            case .ingestFailure:
                "Couldn’t Add Items"
            }
        }

        var message: String {
            switch self {
            case .openFailure(_, let message, _),
                 .unavailableItem(_, _, let message, _),
                 .saveFailure(let message),
                 .loadFailure(let message),
                 .ingestFailure(let message):
                message
            }
        }

        /// Terminal command the user can run to clear blocking xattrs. Not executed by this app.
        var recoveryCommand: String? {
            if case .openFailure(_, _, let command) = self { return command }
            return nil
        }
    }

    /// Active transient error alert shown on the main window. Not persisted.
    var mainWindowAlert: MainWindowAlert?

    /// View-owned modal sheets/alerts that block launcher keys, wheel, and canvas menus.
    enum BlockingModal: Hashable {
        case itemOpenChoice
        case itemRename
        case collectionAlert
        case snapshotRestore
    }

    /// Active view-owned blocking modals. Transient; not persisted.
    var activeBlockingModals: Set<BlockingModal> = []

    /// A confirmed `.scatterlib` restore is unpacking. Not view-owned, so hide does not clear it:
    /// edits made before the swap would be discarded by the reload.
    private(set) var isRestoringSnapshot = false

    /// Incremented when hide / library reload tears down the session. Views that own a
    /// `BlockingModal` must clear their alert state on change, or it reappears unblocked on the next show.
    var dismissViewModalsRequestID: Int = 0

    /// True while an external app launch is in flight. Suppresses main-panel raise on `applicationDidBecomeActive`.
    @ObservationIgnored var isLaunchingExternalApp = false
    /// Nested launch depth behind `isLaunchingExternalApp` (overlapping opens must not clear the guard early).
    @ObservationIgnored var externalLaunchDepth = 0
    /// Swallows a duplicate AppKit `cancelOperation` in the same run-loop turn after closing search or Colors/palette.
    @ObservationIgnored var suppressHideFromCancel = false
    /// Items whose favicon / title / poster work hide cancelled; resumed on the next show.
    @ObservationIgnored var interruptedEnrichmentIDs: Set<UUID> = []
    /// Live launcher content size. Memory only: a show may cap the window without saving that size.
    @ObservationIgnored var liveWindowContentSize: CGSize?

    // AppKit window lifecycle hooks wired by `AppDelegate`.
    @ObservationIgnored var onMainWindowVisibilityChanged: ((Bool) -> Void)?
    @ObservationIgnored var onRequestSettings: (() -> Void)?
    @ObservationIgnored var onLibraryRestored: (() -> Void)?

    private let persister: StatePersister

    let webLinkEnricher = WebLinkEnricher()
    
    let fileThumbnailEnricher = FileThumbnailEnricher()

    /// Items on the active collection canvas (never filtered by search — search uses overlay).
    var visibleItems: [LauncherItem] {
        selectedCollection?.items ?? []
    }

    /// Occupied items in reading order (`gridRow`, then `gridColumn`).
    var visibleItemsInReadingOrder: [LauncherItem] {
        CanvasArrowNavigation.readingOrderItems(visibleItems)
    }

    init(persister: StatePersister? = nil) {
        let persister = persister ?? StatePersister()
        self.persister = persister
        state = persister.bootstrap()
        refreshRecentItemIDs()
        if let problem = persister.loadProblem {
            // The layout on screen is not the one that was saved — say so instead of starting hidden.
            mainWindowAlert = .loadFailure(message: problem.message)
            isMainWindowVisible = true
        } else if persister.bootstrapSaveFailed {
            mainWindowAlert = .saveFailure(message: Self.saveFailureMessage)
            isMainWindowVisible = true
        }
        persister.onSaveFailure = { [weak self] _ in
            self?.reportSaveFailure(Self.saveFailureMessage)
        }
    }

    static let saveFailureMessage =
        "Couldn’t save your layout. Check disk space and permissions for Application Support."

    func findItem(_ id: UUID) -> LauncherItem? {
        for collection in state.collections {
            if let item = collection.items.first(where: { $0.id == id }) {
                return item
            }
        }
        return nil
    }

    /// Cancel any pending debounce and write `state.json` now (e.g. on quit).
    /// - Returns: `false` when the write failed.
    @discardableResult
    func flushPendingSave() -> Bool {
        persister.flush(state)
    }

    /// Replace the on-disk library from a `.scatterlib` and reload into memory (no process restart).
    /// Unzip + validation run off the main thread; the live library is only touched by the swap,
    /// which runs on the main actor right after cancelling any pending save so stale memory cannot
    /// overwrite the restore. Launcher keys stand down meanwhile (`isRestoringSnapshot`).
    /// On a failed swap memory is still the live library: write it back (the cancelled save, or a
    /// `state.json` a failed rollback left missing) and keep the session so the alert shows.
    func restoreSnapshot(from snapshotURL: URL) {
        guard !isRestoringSnapshot else {
            Feedback.somethingWentWrong()
            return
        }
        isRestoringSnapshot = true
        Task { @MainActor in
            defer { isRestoringSnapshot = false }
            let prepared = await Task.detached(priority: .userInitiated) {
                Result { try LibrarySnapshot.prepareRestore(from: snapshotURL) }
            }.value
            switch prepared {
            case .failure(let error):
                reportSnapshotRestoreFailure(error)
            case .success(let prepared):
                defer { prepared.discard() }
                persister.cancelPendingSave()
                do {
                    try LibrarySnapshot.install(prepared, into: AppIdentity.applicationSupportDirectory)
                } catch {
                    persister.flush(state)
                    reportSnapshotRestoreFailure(error)
                    return
                }
                applyReloadedLibrary(persister.reloadFromDisk())
            }
        }
    }

    private func reportSnapshotRestoreFailure(_ error: Error) {
        Feedback.report("snapshot restore failed", error: error)
        reportIngestFailure(
            error.localizedDescription.isEmpty
                ? "Couldn’t restore that snapshot."
                : error.localizedDescription
        )
    }

    /// After disk replace: adopt new state, clear session chrome, notify window size restore.
    private func applyReloadedLibrary(_ newState: AppState) {
        resetTransientSession(preserveCanvasSelection: false)
        interruptedEnrichmentIDs = []
        state = newState
        refreshRecentItemIDs()
        if let problem = persister.loadProblem {
            mainWindowAlert = .loadFailure(message: problem.message)
        } else if persister.bootstrapSaveFailed {
            mainWindowAlert = .saveFailure(message: Self.saveFailureMessage)
        }
        onLibraryRestored?()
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
