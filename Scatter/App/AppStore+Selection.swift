import Foundation

extension AppStore {
    /// Empty-canvas context menu: clear canvas selection.
    func clearSelectionForEmptyContextMenu() {
        clearCanvasSelection()
    }

    /// Shift-click: toggle membership in `selectedItemIDs` (no open). UI follows cardinality.
    func toggleItemSelection(_ itemID: UUID) {
        guard visibleItems.contains(where: { $0.id == itemID }) else { return }
        backgroundPicker = nil
        clearItemDragHover()
        clearSearch()
        if selectedItemIDs.contains(itemID) {
            selectedItemIDs.remove(itemID)
        } else {
            selectedItemIDs.insert(itemID)
        }
    }

    /// Drop IDs that are no longer on the open collection canvas.
    func pruneItemSelection(toVisibleIDs ids: Set<UUID>) {
        selectedItemIDs = selectedItemIDs.intersection(ids)
    }

    /// Replace canvas selection with a single tile. Draws the accent frame.
    func setCanvasSelection(_ id: UUID) {
        selectedItemIDs = [id]
    }

    func clearCanvasSelection() {
        guard !selectedItemIDs.isEmpty else { return }
        selectedItemIDs = []
    }

    /// When keyboard focus is missing (or stale), adopt the tile under the pointer if any.
    /// No-op while multi-selecting (Return / Space are gated off separately).
    func ensureCanvasSelectionFromPointer() {
        guard !isMultiSelecting else { return }
        if let id = selectedItemID, findItem(id) != nil { return }
        selectedItemIDs = []
        guard let id = WindowBackgroundDragView.itemIDUnderMouse(),
              visibleItems.contains(where: { $0.id == id }) else { return }
        setCanvasSelection(id)
    }
}
