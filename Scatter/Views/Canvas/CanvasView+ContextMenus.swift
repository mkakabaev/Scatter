import SwiftUI

extension CanvasView {
    var emptyCanvasContextMenuItems: [WindowBackgroundDragView.MenuItem] {
        LauncherItemMenus.emptyCanvas(
            onAdd: { point in pickAndAdd(at: point) },
            onPaste: { point in pasteFromPasteboard(at: point) }
        )
    }

    func itemContextMenuItems(_ item: LauncherItem) -> [WindowBackgroundDragView.MenuItem] {
        LauncherItemMenus.itemMenu(for: item, store: store) {
            renameText = item.displayName
            renameFieldID = UUID()
            renameItemID = item.id
        }
    }
}
