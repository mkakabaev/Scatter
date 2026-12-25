import AppKit
import SwiftUI

extension CanvasView {
    /// Confirm + apply a dropped `.scatterlib` without restarting.
    private func presentSnapshotRestore(from snapshotURL: URL) {
        store.showMainWindow()
        store.setBlockingModal(.snapshotRestore, active: true)
        let window = LauncherWindow.visible
        Task { @MainActor in
            let confirmed = await SnapshotRestoreAlert.confirm(sheetOn: window)
            store.setBlockingModal(.snapshotRestore, active: false)
            guard confirmed else { return }
            store.restoreSnapshot(from: snapshotURL)
        }
    }

    /// Dialog title — prefer on-disk last path component so file extensions stay visible.
    private var openChoiceTitle: String {
        guard let pending = pendingDrop, let first = pending.openChoiceItems.first else {
            return "Open With"
        }
        if pending.openChoiceItems.count == 1 {
            let name = openChoiceItemLabel(for: first)
            return "Open “\(name)”"
        }
        return "Open \(pending.openChoiceItems.count) Items"
    }

    /// Finder-style name with extension for files; folder/app display name otherwise.
    private func openChoiceItemLabel(for item: LauncherItem) -> String {
        if let url = ItemURLResolver.resolve(item) {
            return url.lastPathComponent
        }
        return item.displayName
    }

    /// System icon for a single open-choice item (nil for multi / unresolved).
    private func openChoiceItemIcon(for pending: PendingDrop) -> NSImage? {
        guard pending.openChoiceItems.count == 1,
              let url = ItemURLResolver.resolve(pending.openChoiceItems[0]) else {
            return nil
        }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icon.size = NSSize(width: 64, height: 64)
        return icon
    }

    /// LS/Finder handler for the open-choice item(s). Shared URL only when every item agrees
    /// (so multi-drops with mixed defaults do not mislabel `(default)`).
    private func openChoiceItemDefaultURL(for pending: PendingDrop) -> URL? {
        let defaults = pending.openChoiceItems.compactMap { item -> URL? in
            guard let target = ItemURLResolver.resolve(item) else { return nil }
            return NSWorkspace.shared.urlForApplication(toOpen: target)?.standardizedFileURL
        }
        guard let first = defaults.first, defaults.count == pending.openChoiceItems.count,
              defaults.allSatisfy({ $0 == first }) else {
            return nil
        }
        return first
    }

    /// Sheet on the launcher window for `pendingDrop` (SwiftUI `.alert` truncates long button lists).
    func presentOpenChoiceAlertIfNeeded() {
        guard let pending = pendingDrop else { return }
        let expectedID = pending.id
        let apps = CodeWorkspaceAppLocator.installedApplications
        let title = openChoiceTitle
        let icon = openChoiceItemIcon(for: pending)
        let itemDefaultURL = openChoiceItemDefaultURL(for: pending)
        let window = LauncherWindow.visible
        Task { @MainActor in
            let choice = await OpenChoiceAlert.run(
                title: title,
                apps: apps,
                itemDefaultURL: itemDefaultURL,
                icon: icon,
                sheetOn: window
            )
            // Drop may have been cleared (hide window) while the sheet was up.
            guard pendingDrop?.id == expectedID else { return }
            switch choice {
            case .systemDefault:
                commitPendingDrop(openWith: nil)
            case .app(let app):
                commitPendingDrop(openWith: app)
            case .cancel:
                discardPendingDrop()
            }
        }
    }

    /// Ends a still-attached Open With sheet when the launcher hides mid-choice.
    func dismissOpenChoiceSheetIfNeeded() {
        guard let window = LauncherWindow.shared,
              let sheet = window.attachedSheet else { return }
        window.endSheet(sheet, returnCode: .abort)
    }

    /// Confirm drop: `nil` = Default (Open With unset, follows live LS/Finder default);
    /// non-`nil` = assign that editor (including the current type default as a snapshot).
    func commitPendingDrop(openWith: CodeWorkspaceAppLocator.App?) {
        guard let pending = pendingDrop else { return }
        // Resolve once before any insert — SPEC: missing handler mid-confirm → alert, no items added.
        let workspaceApp: CodeWorkspaceAppLocator.App?
        if let chosen = openWith {
            guard let app = CodeWorkspaceAppLocator.installedApplications.first(where: {
                $0.url == chosen.url.standardizedFileURL
                    || ($0.bundleIdentifier != nil && $0.bundleIdentifier == chosen.bundleIdentifier)
            }) else {
                discardPendingDrop()
                store.reportIngestFailure(
                    "That application could not be found. Install it or choose Default."
                )
                return
            }
            workspaceApp = app
        } else {
            workspaceApp = nil
        }
        addInPasteboardOrder(
            pending.items,
            openWithWorkspaceApp: workspaceApp,
            openWithWorkspaceAppIDs: workspaceApp != nil ? pending.openChoiceIDs : [],
            honorsPrecomputedCells: pending.honorsPrecomputedCells
        )
        pendingDrop = nil
    }

    /// Add a batch so it reads on the grid in the order it was dropped or pasted.
    /// Items that share one drop point each take that cell and push the previous arrival right,
    /// so they go in last-to-first. Items with their own precomputed points (keyboard ⌘V) go
    /// first-to-last: each point assumes the earlier items already fill their rows, and the drop
    /// snap measures row pitch against the collection as it is when the item arrives.
    /// `openWithWorkspaceApp` is the handler resolved for the whole batch (nil = unset).
    private func addInPasteboardOrder(
        _ items: [LauncherItem],
        openWithWorkspaceApp: CodeWorkspaceAppLocator.App? = nil,
        openWithWorkspaceAppIDs: Set<UUID> = [],
        honorsPrecomputedCells: Bool = false
    ) {
        let sharesDropPoint = items.allSatisfy { $0.position == items.first?.position }
        for item in sharesDropPoint ? Array(items.reversed()) : items {
            let landing = honorsPrecomputedCells ? SnapToGrid.cell(of: item) : nil
            if item.kind == .url {
                store.addWebLink(item, landing: landing)
            } else {
                let editor = openWithWorkspaceAppIDs.contains(item.id) ? openWithWorkspaceApp : nil
                store.addItemFromFinder(item, openWithWorkspaceApp: editor, landing: landing)
            }
        }
    }

    /// `canvasPoint` is the right-click location in the empty-canvas view (tile centers on it, same as drop).
    func pickAndAdd(at canvasPoint: CGPoint) {
        let dropPoint = CGPoint(
            x: max(0, canvasPoint.x - tileWidth / 2),
            y: max(0, canvasPoint.y - tileHeight / 2)
        )
        guard let urls = AddItemsPanel.run(),
              let contents = owningManagedPastes(PasteboardContents(items: urls.map { .init(url: $0, title: nil) }))
        else { return }
        let items = contents.items.compactMap { LauncherItemFactory.makeItem(from: $0.url, at: dropPoint) }
        commitIngest(items, ownedPastes: contents.materializedPastes)
    }

    /// `PasteboardContents.owningManagedPastes`, or nil after recycling the batch’s own pastes
    /// (the failed copy already beeped).
    private func owningManagedPastes(_ contents: PasteboardContents) -> PasteboardContents? {
        if let owned = contents.owningManagedPastes() { return owned }
        discardOwnedPastes(contents.materializedPastes)
        return nil
    }

    /// AppKit canvas drop: `location` is in the empty-canvas view (flipped).
    /// URL drops from a non-default browser pre-set Always Open in that browser (frontmost heuristic).
    /// A sole `.scatterlib` file restores the library (confirm first) instead of ingesting a tile.
    func handleCanvasDrop(_ contents: PasteboardContents, at location: CGPoint) {
        // A restore in flight would discard the tiles; a second `.scatterlib` would race it.
        if store.isPresentingBlockingUI {
            discardOwnedPastes(contents.materializedPastes)
            Feedback.somethingWentWrong()
            return
        }
        if let snapshotURL = LibrarySnapshot.soleSnapshotURL(in: contents) {
            presentSnapshotRestore(from: snapshotURL)
            return
        }
        guard let contents = owningManagedPastes(contents) else { return }
        let dropPoint = CGPoint(
            x: max(0, location.x - tileWidth / 2),
            y: max(0, location.y - tileHeight / 2)
        )
        var items = contents.items.compactMap {
            LauncherItemFactory.makeItem(from: $0.url, at: dropPoint, title: $0.title)
        }
        if let browser = BrowserLocator.nonDefaultFrontmostBrowser {
            let bundleID = Bundle(url: browser.url)?.bundleIdentifier
            let bookmark = MinimalBookmark.data(for: browser.url)
            for i in items.indices where items[i].kind == .url {
                items[i].openWithBundleIdentifier = bundleID
                items[i].openWithBookmarkData = bookmark
            }
        }
        commitIngest(items, ownedPastes: contents.materializedPastes)
    }

    /// ⌘V: same ingest as drop. Prefer the cell under the pointer when it is over the canvas;
    /// otherwise the next free grid cell(s).
    /// Empty-canvas Paste passes the click point so the tile lands there even if the pointer
    /// has moved onto the menu.
    /// URL + `com.apple.linkpresentation.metadata` → Always Open in Safari when Safari isn’t default.
    /// When the pasteboard has no file/URL payload, a raw bitmap is saved under `pasted-images/` and
    /// ingested as a normal image file. Bitmap runs only after `PasteboardIngest.read` is empty —
    /// never instead of a file/URL payload (including all-missing paths).
    func pasteFromPasteboard(at canvasPoint: CGPoint? = nil) {
        let pasteboard = NSPasteboard.general
        var contents = PasteboardIngest.read(from: pasteboard)
        if contents.isEmpty {
            guard !contents.offeredFilePaths,
                  let png = PasteboardIngest.imagePNGData(from: pasteboard),
                  let fileURL = PastedImageStore.savePNG(png) else {
                Feedback.somethingWentWrong()
                return
            }
            contents = .materializedPaste(fileURL)
        }
        guard let owned = owningManagedPastes(contents) else { return }
        contents = owned
        let bindSafari = PasteboardIngest.containsLinkPresentationMetadata(on: pasteboard)

        let location = canvasPoint ?? canvasPointUnderMouse()
        if let location {
            let dropPoint = CGPoint(
                x: max(0, location.x - tileWidth / 2),
                y: max(0, location.y - tileHeight / 2)
            )
            ingestPasteboard(contents, proposing: dropPoint, bindSafariIfURL: bindSafari)
            return
        }

        var proposing = SnapToGrid.nextFreePlacement(
            items: store.visibleItems,
            settings: store.state.settings,
            canvasSize: canvasSize
        )
        var occupied = store.visibleItems
        var prepared: [LauncherItem] = []
        for entry in contents.items {
            guard var item = LauncherItemFactory.makeItem(
                from: entry.url,
                at: proposing.point,
                title: entry.title
            ) else { continue }
            item.gridColumn = proposing.cell.column
            item.gridRow = proposing.cell.row
            prepared.append(item)
            occupied.append(item)
            proposing = SnapToGrid.nextFreePlacement(
                items: occupied,
                settings: store.state.settings,
                canvasSize: canvasSize
            )
        }
        if bindSafari {
            applySafariOpenWithIfNeeded(&prepared)
        }
        commitIngest(prepared, ownedPastes: contents.materializedPastes, honorsPrecomputedCells: true)
    }

    /// Pointer location in the canvas drop view when it sits over that view; else nil (sidebar / outside).
    private func canvasPointUnderMouse() -> CGPoint? {
        WindowBackgroundDragView.canvasPointUnderMouse()
    }

    private func ingestPasteboard(
        _ contents: PasteboardContents,
        proposing dropPoint: CGPoint,
        bindSafariIfURL: Bool = false
    ) {
        var items = contents.items.compactMap {
            LauncherItemFactory.makeItem(from: $0.url, at: dropPoint, title: $0.title)
        }
        if bindSafariIfURL {
            applySafariOpenWithIfNeeded(&items)
        }
        commitIngest(items, ownedPastes: contents.materializedPastes)
    }

    /// ⌘V Safari heuristic: Link Presentation metadata implies Safari as source.
    /// Same rule as URL drag — only bind when Safari is not the system https default.
    private func applySafariOpenWithIfNeeded(_ items: inout [LauncherItem]) {
        guard items.contains(where: { $0.kind == .url }),
              let safari = BrowserLocator.nonDefaultSafari else { return }
        let bundleID = Bundle(url: safari.url)?.bundleIdentifier
        let bookmark = MinimalBookmark.data(for: safari.url)
        for i in items.indices where items[i].kind == .url {
            items[i].openWithBundleIdentifier = bundleID
            items[i].openWithBookmarkData = bookmark
        }
    }

    /// Shared kind branch for drop / paste / Add…. Call sites only choose positions.
    /// When a `.code-workspace` handler exists and any folder or editor-openable file
    /// (non-workspace) needs the dialog, the whole batch waits for confirm/cancel.
    /// `ownedPastes` are recycled whenever the batch does not land.
    private func commitIngest(
        _ items: [LauncherItem],
        ownedPastes: [URL] = [],
        honorsPrecomputedCells: Bool = false
    ) {
        guard !items.isEmpty else {
            discardOwnedPastes(ownedPastes)
            return
        }
        // Do not replace a batch waiting on Open With {App} / Cancel.
        if pendingDrop != nil || store.selectedCollection == nil {
            discardOwnedPastes(ownedPastes)
            Feedback.somethingWentWrong()
            return
        }
        let hasWorkspaceApp = !CodeWorkspaceAppLocator.installedApplications.isEmpty
        var openChoiceIDs: Set<UUID> = []
        // `*.code-workspace` skips the prompt: the system default already is the workspace handler.
        // Non-editor files (images, PDFs, archives, …) skip too — Default ingest, no dialog.
        for item in items where hasWorkspaceApp
            && item.kind.offersOpenWithOnDrop
            && !ItemURLResolver.isCodeWorkspace(item)
            && EditorOpenableDetector.shouldOfferWorkspaceOpenWith(for: item) {
            openChoiceIDs.insert(item.id)
        }
        if openChoiceIDs.isEmpty {
            addInPasteboardOrder(items, honorsPrecomputedCells: honorsPrecomputedCells)
            return
        }
        pendingDrop = PendingDrop(
            items: items,
            openChoiceIDs: openChoiceIDs,
            ownedPastes: ownedPastes,
            honorsPrecomputedCells: honorsPrecomputedCells
        )
    }

    /// Drops the batch waiting on the Open With sheet (Cancel, failed confirm, hide / reload).
    func discardPendingDrop() {
        if let pending = pendingDrop {
            discardOwnedPastes(pending.ownedPastes)
        }
        pendingDrop = nil
    }

    private func discardOwnedPastes(_ urls: [URL]) {
        urls.forEach(PastedImageStore.removeIfManaged)
    }
}
