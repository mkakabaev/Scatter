import AppKit
import SwiftUI

extension CanvasView {
    var openChoiceTitle: String {
        guard let pending = pendingDrop, let first = pending.openChoiceItems.first else {
            return "Open With"
        }
        if pending.openChoiceItems.count == 1 {
            return "Open “\(first.displayName)”"
        }
        return "Open \(pending.openChoiceItems.count) Items"
    }

    var openWithWorkspaceAppButtonTitle: String {
        let name = CodeWorkspaceAppLocator.application?.displayName ?? "App"
        return "Open With \(name)"
    }

    func commitPendingDrop(openWithWorkspaceApp: Bool) {
        guard let pending = pendingDrop else { return }
        // Resolve once before any insert — SPEC: missing handler mid-confirm → alert, no items added.
        let workspaceApp: CodeWorkspaceAppLocator.App?
        if openWithWorkspaceApp {
            guard let app = CodeWorkspaceAppLocator.application else {
                pendingDrop = nil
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
            openWithWorkspaceAppIDs: openWithWorkspaceApp ? pending.openChoiceIDs : []
        )
        pendingDrop = nil
    }

    /// Add a batch so it reads on the grid in the order it was dropped or pasted.
    /// Items that share one drop point each take that cell and push the previous arrival right,
    /// so they go in last-to-first. Items that already have their own free cell are unaffected.
    /// `openWithWorkspaceApp` is the handler resolved for the whole batch (nil = Default / unset).
    private func addInPasteboardOrder(
        _ items: [LauncherItem],
        openWithWorkspaceApp: CodeWorkspaceAppLocator.App? = nil,
        openWithWorkspaceAppIDs: Set<UUID> = []
    ) {
        for item in items.reversed() {
            if item.kind == .url {
                store.addWebLink(item)
            } else {
                let editor = openWithWorkspaceAppIDs.contains(item.id) ? openWithWorkspaceApp : nil
                store.addItemFromFinder(item, openWithWorkspaceApp: editor)
            }
        }
    }

    /// `canvasPoint` is the right-click location in the empty-canvas view (tile centers on it, same as drop).
    func pickAndAdd(at canvasPoint: CGPoint) {
        let dropPoint = CGPoint(
            x: max(0, canvasPoint.x - tileWidth / 2),
            y: max(0, canvasPoint.y - tileHeight / 2)
        )
        guard let urls = AddItemsPanel.run() else { return }
        let items = urls.compactMap { LauncherItemFactory.makeItem(from: $0, at: dropPoint) }
        commitIngest(items)
    }

    /// AppKit canvas drop: `location` is in the empty-canvas view (flipped).
    /// URL drops from a non-default browser pre-set Always Open in that browser (frontmost heuristic).
    func handleCanvasDrop(_ contents: PasteboardContents, at location: CGPoint) {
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
        commitIngest(items)
    }

    /// ⌘V: same ingest as drop. Prefer the cell under the pointer when it is over the canvas;
    /// otherwise the next free grid cell(s).
    /// URL + `com.apple.linkpresentation.metadata` → Always Open in Safari when Safari isn’t default.
    /// When the pasteboard has no file/URL payload, a raw bitmap is saved under `pasted-images/` and
    /// ingested as a normal image file. Bitmap runs only after `PasteboardIngest.read` is empty —
    /// never instead of a file/URL payload (including all-missing paths).
    func pasteFromClipboard() {
        let pasteboard = NSPasteboard.general
        var contents = PasteboardIngest.read(from: pasteboard)
        if contents.isEmpty {
            guard let png = PasteboardIngest.imagePNGData(from: pasteboard),
                  let fileURL = PastedImageStore.savePNG(png) else {
                Feedback.somethingWentWrong()
                return
            }
            contents = PasteboardContents(items: [.init(url: fileURL, title: nil)])
        }
        let bindSafari = PasteboardIngest.containsLinkPresentationMetadata(on: pasteboard)

        if let location = canvasPointUnderMouse() {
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
        commitIngest(prepared)
    }

    /// Pointer location in the canvas drop view when it sits over that view; else nil (sidebar / outside).
    /// Uses only a visible `LauncherWindow` — never `keyWindow`, which may be Settings.
    private func canvasPointUnderMouse() -> CGPoint? {
        guard let window = NSApp.windows.first(where: { $0 is LauncherWindow && $0.isVisible }),
              let canvas = WindowBackgroundDragNSView.canvasDropTarget(in: window.contentView) else {
            return nil
        }
        let windowPoint = window.convertPoint(fromScreen: NSEvent.mouseLocation)
        let local = canvas.convert(windowPoint, from: nil)
        guard canvas.bounds.contains(local) else { return nil }
        return local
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
        commitIngest(items)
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
    private func commitIngest(_ items: [LauncherItem]) {
        guard !items.isEmpty else { return }
        // Do not replace a batch waiting on Default / Open With {App} / Cancel.
        if pendingDrop != nil {
            Feedback.somethingWentWrong()
            return
        }
        let hasWorkspaceApp = CodeWorkspaceAppLocator.application != nil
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
            addInPasteboardOrder(items)
            return
        }
        pendingDrop = PendingDrop(items: items, openChoiceIDs: openChoiceIDs)
    }
}
