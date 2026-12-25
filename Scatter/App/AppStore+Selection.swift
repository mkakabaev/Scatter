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

    /// Selection box on empty canvas: the set becomes exactly the tiles it touches (live while dragging).
    func replaceCanvasSelection(_ ids: Set<UUID>) {
        guard selectedItemIDs != ids else { return }
        selectedItemIDs = ids
    }

    func clearCanvasSelection() {
        guard !selectedItemIDs.isEmpty else { return }
        selectedItemIDs = []
    }

    /// Arrow keys on the canvas. Multi collapses to the top-left selected tile (no neighbor jump).
    /// Unset / stale sole selection seeds top-left. Otherwise moves with `CanvasArrowNavigation`.
    /// Returns `false` when the selection cannot change (empty canvas, or no neighbor in that direction).
    @discardableResult
    func moveCanvasSelection(_ direction: CanvasArrowNavigation.Direction) -> Bool {
        if isMultiSelecting {
            let selected = visibleItems.filter { selectedItemIDs.contains($0.id) }
            guard let seed = CanvasArrowNavigation.topLeftItem(in: selected) else { return false }
            setCanvasSelection(seed.id)
            return true
        }
        let items = visibleItems
        guard !items.isEmpty else { return false }
        guard let current = items.first(where: { $0.id == selectedItemID }) else {
            guard let seed = CanvasArrowNavigation.topLeftItem(in: items) else { return false }
            setCanvasSelection(seed.id)
            return true
        }
        guard let target = CanvasArrowNavigation.neighbor(from: current, in: items, direction: direction) else {
            return false
        }
        setCanvasSelection(target.id)
        return true
    }

    /// Returns the sole selected item in the open collection; when missing or stale, adopts
    /// `fallbackItemID` if it belongs to the open collection. Returns `nil` while multi-selecting.
    func ensureCanvasSelection(fallbackItemID: () -> UUID?) -> LauncherItem? {
        guard !isMultiSelecting else { return nil }
        if let id = selectedItemID,
           let item = visibleItems.first(where: { $0.id == id }) {
            return item
        }
        selectedItemIDs = []
        guard let id = fallbackItemID(),
              let item = visibleItems.first(where: { $0.id == id }) else {
            return nil
        }
        setCanvasSelection(id)
        return item
    }
}
