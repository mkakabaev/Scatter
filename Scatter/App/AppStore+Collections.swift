import Foundation

extension AppStore {
    var sortedCollections: [AppState.Collection] {
        state.collections.sorted { $0.sortIndex < $1.sortIndex }
    }

    var selectedCollection: AppState.Collection? {
        guard let id = state.settings.selectedCollectionID else {
            return sortedCollections.first
        }
        return state.collections.first { $0.id == id } ?? sortedCollections.first
    }

    func selectCollection(_ id: UUID) {
        // Re-selecting the open collection is not a switch: keep the canvas selection, no save.
        guard id != selectedCollection?.id else {
            clearSearch()
            backgroundPicker = nil
            return
        }
        mutate { $0.settings.selectedCollectionID = id }
        clearCollectionSwitchTransients()
    }

    /// Canvas selection, search, background picker — cleared on
    /// collection switch and when deleting the open collection (same as a switch).
    private func clearCollectionSwitchTransients() {
        clearCanvasSelection()
        clearSearch()
        backgroundPicker = nil
    }

    func selectCollection(index: Int) {
        let cols = sortedCollections
        guard cols.indices.contains(index) else { return }
        selectCollection(cols[index].id)
    }

    func selectAdjacentCollection(delta: Int) {
        let cols = sortedCollections
        guard !cols.isEmpty,
              let current = selectedCollection,
              let idx = cols.firstIndex(where: { $0.id == current.id }) else { return }
        let count = cols.count
        let next = ((idx + delta) % count + count) % count
        selectCollection(cols[next].id)
    }

    func addCollection(named name: String) {
        let nextIndex = (state.collections.map(\.sortIndex).max() ?? -1) + 1
        let collection = AppState.Collection(name: name, sortIndex: nextIndex)
        mutate { $0.collections.append(collection) }
        // Same transient cleanup as any other switch, so Return cannot open an item
        // still selected in the collection that just left the screen.
        selectCollection(collection.id)
    }

    func renameCollection(_ id: UUID, to name: String) {
        mutate {
            guard let i = $0.collections.firstIndex(where: { $0.id == id }) else { return }
            $0.collections[i].name = name
        }
    }

    /// Removes the collection, then rewrites remaining `sortIndex` values from sorted order
    /// (same as `moveCollection`) — never leave raw array gaps.
    func deleteCollection(_ id: UUID) {
        // Keep at least one collection so Finder drop / paste / Add… always have a target.
        guard state.collections.count > 1 else { return }
        let deletingSelected = state.settings.selectedCollectionID == id
        let removedItems = state.collections.first(where: { $0.id == id })?.items ?? []
        let removedIDs = Set(removedItems.map(\.id))
        let managedPasteURLs = removedItems.compactMap { item -> URL? in
            guard let url = ItemURLResolver.resolve(item) else { return nil }
            return PastedImageStore.isManaged(url) ? url : nil
        }
        webLinkEnricher.cancel(itemIDs: removedIDs)
        fileThumbnailEnricher.cancel(itemIDs: removedIDs)
        ItemIconStore.remove(itemIDs: removedIDs)
        mutate {
            $0.collections.removeAll { $0.id == id }
            var cols = $0.collections.sorted { $0.sortIndex < $1.sortIndex }
            if $0.settings.selectedCollectionID == id {
                $0.settings.selectedCollectionID = cols.first?.id
            }
            for i in cols.indices {
                cols[i].sortIndex = i
            }
            $0.collections = cols
        }
        for url in managedPasteURLs {
            PastedImageStore.removeIfManaged(url)
        }
        if deletingSelected {
            clearCollectionSwitchTransients()
        }
    }

    /// `index` is the slot among the other collections (`0` is the top). `sortIndex` is rewritten to match.
    func moveCollection(_ id: UUID, toInsertionIndex index: Int) {
        var cols = sortedCollections
        guard let from = cols.firstIndex(where: { $0.id == id }) else { return }
        let item = cols.remove(at: from)
        let destination = min(max(0, index), cols.count)
        guard destination != from else { return }
        cols.insert(item, at: destination)
        mutate {
            for i in cols.indices {
                cols[i].sortIndex = i
            }
            $0.collections = cols
        }
    }
}
