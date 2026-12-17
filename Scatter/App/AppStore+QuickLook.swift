import Foundation
import AppKit

extension AppStore {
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
