import Foundation

extension AppStore {

    /// Overlay session is open (query may be empty).
    var isSearching: Bool { searchSession != nil }

    /// Saved-items search across **all** collections (no Spotlight).
    var searchResults: [SearchHit] {
        let q = (searchSession?.query ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard !q.isEmpty else { return [] }
        let queries = SearchLayoutTranslit.matchQueries(for: q)
        var hits: [SearchHit] = []
        for collection in sortedCollections {
            for item in collection.items {
                let matches = Self.matchRanges(of: queries, in: item.displayName)
                guard !matches.isEmpty else { continue }
                hits.append(SearchHit(item: item, collectionName: collection.name, titleMatches: matches))
            }
        }
        return hits.sorted {
            $0.item.displayName.localizedCaseInsensitiveCompare($1.item.displayName) == .orderedAscending
        }
    }

    /// Every case-insensitive occurrence of each query, as ranges in the original `text`.
    private static func matchRanges(of queries: [String], in text: String) -> [Range<String.Index>] {
        var ranges: [Range<String.Index>] = []
        for query in queries where !query.isEmpty {
            var start = text.startIndex
            while start < text.endIndex,
                  let found = text.range(of: query, options: .caseInsensitive, range: start..<text.endIndex) {
                ranges.append(found)
                start = found.upperBound
            }
        }
        return ranges
    }

    func clearSearch() {
        guard searchSession != nil else { return }
        searchSession = nil
        // Dismissing the overlay tears down the search field editor; AppKit may then send
        // `cancelOperation` again. Without this, that second call would hide the window.
        suppressHideFromCancel = true
        DispatchQueue.main.async { [weak self] in
            self?.suppressHideFromCancel = false
        }
    }

    private func beginSearchSessionIfNeeded() -> SearchSession {
        if let existing = searchSession { return existing }
        SearchLayoutTranslit.invalidateInstallationCache()
        let session = SearchSession()
        searchSession = session
        return session
    }

    func appendTypedCharacter(_ character: Character) {
        guard !character.isNewline else { return }
        let session = beginSearchSessionIfNeeded()
        session.query.append(character)
        syncSearchSelection(in: session)
    }

    func setSearchQuery(_ query: String) {
        guard !query.isEmpty || searchSession != nil else { return }
        let session = beginSearchSessionIfNeeded()
        session.query = query
        syncSearchSelection(in: session)
    }

    private func syncSearchSelection(in session: SearchSession) {
        let hits = searchResults
        if let current = session.selectedItemID, hits.contains(where: { $0.item.id == current }) {
            return
        }
        session.selectedItemID = hits.first?.item.id
    }

    func selectAdjacentSearchResult(delta: Int) {
        guard let session = searchSession else { return }
        let hits = searchResults
        guard !hits.isEmpty else { return }
        guard let current = session.selectedItemID,
              let idx = hits.firstIndex(where: { $0.item.id == current }) else {
            session.selectedItemID = hits.first?.item.id
            return
        }
        let next = max(0, min(hits.count - 1, idx + delta))
        session.selectedItemID = hits[next].item.id
    }
}
