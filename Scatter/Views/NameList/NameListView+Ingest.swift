import AppKit
import SwiftUI

extension NameListView {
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

    func dismissOpenChoiceSheetIfNeeded() {
        guard let window = LauncherWindow.shared,
              let sheet = window.attachedSheet else { return }
        window.endSheet(sheet, returnCode: .abort)
    }

    func commitPendingDrop(openWith: CodeWorkspaceAppLocator.App?) {
        guard let pending = pendingDrop else { return }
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
        addPreparedItems(
            pending.items,
            openWithWorkspaceApp: workspaceApp,
            openWithWorkspaceAppIDs: workspaceApp != nil ? pending.openChoiceIDs : []
        )
        pendingDrop = nil
        store.setCanvasViewMode(.grid)
    }

    @discardableResult
    func handleNameListDrop(_ contents: PasteboardContents, at location: CGPoint) -> Bool {
        _ = location
        if store.isPresentingBlockingUI {
            discardOwnedPastes(contents.materializedPastes)
            Feedback.somethingWentWrong()
            return false
        }
        if let snapshotURL = LibrarySnapshot.soleSnapshotURL(in: contents) {
            presentSnapshotRestore(from: snapshotURL)
            return true
        }
        guard let contents = owningManagedPastes(contents) else { return false }
        var items = preparedItems(from: contents)
        if let browser = BrowserLocator.nonDefaultFrontmostBrowser {
            let bundleID = Bundle(url: browser.url)?.bundleIdentifier
            let bookmark = MinimalBookmark.data(for: browser.url)
            for i in items.indices where items[i].kind == .url {
                items[i].openWithBundleIdentifier = bundleID
                items[i].openWithBookmarkData = bookmark
            }
        }
        let landed = commitIngest(items, ownedPastes: contents.materializedPastes)
        if landed, pendingDrop == nil {
            store.setCanvasViewMode(.grid)
        }
        return landed
    }

    func discardPendingDrop() {
        if let pending = pendingDrop {
            discardOwnedPastes(pending.ownedPastes)
        }
        pendingDrop = nil
    }

    private var openChoiceTitle: String {
        guard let pending = pendingDrop, let first = pending.openChoiceItems.first else {
            return "Open With"
        }
        if pending.openChoiceItems.count == 1 {
            if let url = ItemURLResolver.resolve(first) {
                return "Open “\(url.lastPathComponent)”"
            }
            return "Open “\(first.displayName)”"
        }
        return "Open \(pending.openChoiceItems.count) Items"
    }

    private func openChoiceItemIcon(for pending: CanvasPendingDrop) -> NSImage? {
        guard pending.openChoiceItems.count == 1,
              let url = ItemURLResolver.resolve(pending.openChoiceItems[0]) else {
            return nil
        }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icon.size = NSSize(width: 64, height: 64)
        return icon
    }

    private func openChoiceItemDefaultURL(for pending: CanvasPendingDrop) -> URL? {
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

    private func owningManagedPastes(_ contents: PasteboardContents) -> PasteboardContents? {
        if let owned = contents.owningManagedPastes() { return owned }
        discardOwnedPastes(contents.materializedPastes)
        return nil
    }

    private func preparedItems(from contents: PasteboardContents) -> [LauncherItem] {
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
        return prepared
    }

    private func addPreparedItems(
        _ items: [LauncherItem],
        openWithWorkspaceApp: CodeWorkspaceAppLocator.App? = nil,
        openWithWorkspaceAppIDs: Set<UUID> = []
    ) {
        for item in items {
            let landing = SnapToGrid.cell(of: item)
            if item.kind == .url {
                store.addWebLink(item, landing: landing)
            } else {
                let editor = openWithWorkspaceAppIDs.contains(item.id) ? openWithWorkspaceApp : nil
                store.addItemFromFinder(item, openWithWorkspaceApp: editor, landing: landing)
            }
        }
        store.selectIngestedItems(items.map(\.id))
    }

    @discardableResult
    private func commitIngest(
        _ items: [LauncherItem],
        ownedPastes: [URL] = []
    ) -> Bool {
        guard !items.isEmpty else {
            discardOwnedPastes(ownedPastes)
            return false
        }
        if pendingDrop != nil || store.selectedCollection == nil {
            discardOwnedPastes(ownedPastes)
            Feedback.somethingWentWrong()
            return false
        }
        let hasWorkspaceApp = !CodeWorkspaceAppLocator.installedApplications.isEmpty
        var openChoiceIDs: Set<UUID> = []
        for item in items where hasWorkspaceApp
            && item.kind.offersOpenWithOnDrop
            && !ItemURLResolver.isCodeWorkspace(item)
            && EditorOpenableDetector.shouldOfferWorkspaceOpenWith(for: item) {
            openChoiceIDs.insert(item.id)
        }
        if openChoiceIDs.isEmpty {
            addPreparedItems(items)
            return true
        }
        pendingDrop = CanvasPendingDrop(
            items: items,
            openChoiceIDs: openChoiceIDs,
            ownedPastes: ownedPastes,
            honorsPrecomputedCells: true
        )
        return true
    }

    private func discardOwnedPastes(_ urls: [URL]) {
        urls.forEach(PastedImageStore.removeIfManaged)
    }
}
