import Foundation
import AppKit

extension AppStore {
    /// Space preview: keyDown shows non-key peek immediately; keyUp commits sticky or dismisses.
    /// Sticky panel + Space keyDown closes. Beep when the selection is not previewable.
    func handleSpacePreviewKeyDown(fallbackItemID: () -> UUID? = { nil }) {
        if QuickLookPreview.shared.isSticky {
            QuickLookPreview.shared.close()
            return
        }
        if QuickLookPreview.shared.isAwaitingSpaceKeyUp {
            return
        }
        guard let item = ensureCanvasSelection(fallbackItemID: fallbackItemID),
              let target = quickLookTarget(for: item)
        else {
            Feedback.somethingWentWrong()
            return
        }
        presentQuickLook(target, itemID: item.id, spacePress: true)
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
        presentQuickLook(target, itemID: item.id, spacePress: false)
    }

    /// Arrow keys while Quick Look is up: same grid or names neighbor rules, then reload the preview.
    /// Navigates from the previewed tile (context Quick Look may not match canvas selection).
    /// Unpreviewable tiles (missing / unresolved) are skipped in that direction.
    /// No remaining previewable neighbor → `false`; selection and preview stay.
    @discardableResult
    func moveQuickLookSelection(_ direction: CanvasArrowNavigation.Direction) -> Bool {
        guard QuickLookPreview.shared.isSessionActive else {
            return moveCanvasSelection(direction)
        }
        if isMultiSelecting {
            guard moveCanvasSelection(direction) else { return false }
            return reloadQuickLookForSelection()
        }
        let items = visibleItems
        let currentID = quickLookPreviewItemID ?? selectedItemID
        guard let current = items.first(where: { $0.id == currentID }) else {
            return false
        }
        var cursor = current
        var visited: Set<UUID> = [current.id]
        while true {
            let neighbor = canvasViewMode == .names
                ? NameListNavigation.neighbor(from: cursor, in: items, direction: direction)
                : CanvasArrowNavigation.neighbor(from: cursor, in: items, direction: direction)
            guard let neighbor, visited.insert(neighbor.id).inserted else {
                return false
            }
            guard let target = quickLookTarget(for: neighbor) else {
                cursor = neighbor
                continue
            }
            setCanvasSelection(neighbor.id)
            quickLookPreviewItemID = neighbor.id
            QuickLookPreview.shared.reloadVisiblePreview(
                fileURL: target.previewFileURL,
                cleanup: { target.cleanup() }
            )
            return true
        }
    }

    func clearQuickLookPreviewItem() {
        quickLookPreviewItemID = nil
    }

    /// After a multi-select collapse, point Quick Look at the sole selected tile.
    private func reloadQuickLookForSelection() -> Bool {
        guard let id = selectedItemID,
              let item = visibleItems.first(where: { $0.id == id }),
              let target = quickLookTarget(for: item)
        else {
            QuickLookPreview.shared.close()
            return false
        }
        quickLookPreviewItemID = item.id
        QuickLookPreview.shared.reloadVisiblePreview(
            fileURL: target.previewFileURL,
            cleanup: { target.cleanup() }
        )
        return true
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

    private func presentQuickLook(_ target: any QuickLookTarget, itemID: UUID, spacePress: Bool) {
        quickLookPreviewItemID = itemID
        let cleanup = { target.cleanup() }
        if spacePress {
            QuickLookPreview.shared.beginSpacePress(fileURL: target.previewFileURL, cleanup: cleanup)
        } else {
            QuickLookPreview.shared.showSticky(fileURL: target.previewFileURL, cleanup: cleanup)
        }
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
    fileprivate var previewFileURL: URL { weblocFileURL }
}
