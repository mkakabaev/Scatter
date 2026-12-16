import Foundation

extension AppStore {
    /// Saved-items search across **all** collections (no Spotlight).
    var searchResults: [SearchHit] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return [] }
        let queries = SearchLayoutTranslit.matchQueries(for: q)
        var hits: [SearchHit] = []
        for collection in sortedCollections {
            for item in collection.items {
                let name = item.displayName.lowercased()
                guard queries.contains(where: { name.contains($0) }) else { continue }
                hits.append(SearchHit(item: item, collectionName: collection.name))
            }
        }
        return hits.sorted {
            $0.item.displayName.localizedCaseInsensitiveCompare($1.item.displayName) == .orderedAscending
        }
    }

    func clearSearch() {
        let endingSession = isSearchSessionActive
        searchQuery = ""
        searchSelectedItemID = nil
        isSearchSessionActive = false
        // Dismissing the overlay tears down the search field editor; AppKit may then send
        // `cancelOperation` again. Without this, that second call would hide the window.
        if endingSession {
            suppressHideFromCancel = true
            DispatchQueue.main.async { [weak self] in
                self?.suppressHideFromCancel = false
            }
        }
    }

    private func beginSearchSessionIfNeeded() {
        guard !isSearchSessionActive else { return }
        SearchLayoutTranslit.invalidateInstallationCache()
        isSearchSessionActive = true
        if isMultiSelecting {
            clearCanvasSelection()
        }
    }

    func appendTypedCharacter(_ character: Character) {
        guard !character.isNewline else { return }
        beginSearchSessionIfNeeded()
        searchQuery.append(character)
        syncSearchSelection()
    }

    func setSearchQuery(_ query: String) {
        if !query.isEmpty || isSearchSessionActive {
            beginSearchSessionIfNeeded()
        }
        searchQuery = query
        syncSearchSelection()
    }

    private func syncSearchSelection() {
        let hits = searchResults
        if let current = searchSelectedItemID, hits.contains(where: { $0.item.id == current }) {
            return
        }
        searchSelectedItemID = hits.first?.item.id
    }

    func selectAdjacentSearchResult(delta: Int) {
        let hits = searchResults
        guard !hits.isEmpty else { return }
        guard let current = searchSelectedItemID,
              let idx = hits.firstIndex(where: { $0.item.id == current }) else {
            searchSelectedItemID = hits.first?.item.id
            return
        }
        let next = max(0, min(hits.count - 1, idx + delta))
        searchSelectedItemID = hits[next].item.id
    }
}
