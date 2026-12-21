import Foundation

extension AppStore {

    /// Overlay session is open (query may be empty).
    var isSearching: Bool { searchSession != nil }

    /// Saved-items search across **all** collections (no Spotlight). Computed once per query / library change.
    var searchResults: [SearchHit] {
        guard let session = searchSession else { return [] }
        let query = session.query
        // Register the library dependency for observers even when the cached hits are served.
        _ = state
        if let cached = session.cachedResults, cached.query == query, cached.stateRevision == stateRevision {
            return cached.hits
        }
        let hits = computeSearchResults(query: query)
        session.cachedResults = .init(query: query, stateRevision: stateRevision, hits: hits)
        return hits
    }

    private func computeSearchResults(query: String) -> [SearchHit] {
        let q = query
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard !q.isEmpty else { return [] }
        let queries = SearchLayoutTranslit.matchQueries(for: q)
        var hits: [SearchHit] = []
        for collection in sortedCollections {
            for item in collection.items {
                let titleMatches = Self.matchRanges(of: queries, in: item.displayName)
                // Stored string only: no bookmark / disk resolution per keystroke.
                let url = item.kind == .url ? item.urlString : nil
                let urlMatches = url.map {
                    Self.matchRanges(of: queries, in: $0, from: Self.urlSearchStart(in: $0))
                } ?? []
                guard !titleMatches.isEmpty || !urlMatches.isEmpty else { continue }
                hits.append(SearchHit(
                    item: item,
                    collectionName: collection.name,
                    titleMatches: titleMatches,
                    url: url,
                    urlMatches: urlMatches
                ))
            }
        }
        return hits.sorted {
            $0.item.displayName.localizedCaseInsensitiveCompare($1.item.displayName) == .orderedAscending
        }
    }

    /// Skip `scheme://` and a leading `www.` so short queries like "ht" / "w" don't hit every URL.
    private static func urlSearchStart(in url: String) -> String.Index {
        var start = url.range(of: "://")?.upperBound ?? url.startIndex
        if url[start...].lowercased().hasPrefix("www.") {
            start = url.index(start, offsetBy: 4)
        }
        return start
    }

    /// Every case-insensitive occurrence of each query at or after `from`, as ranges in the original `text`.
    private static func matchRanges(
        of queries: [String],
        in text: String,
        from searchStart: String.Index? = nil
    ) -> [Range<String.Index>] {
        var ranges: [Range<String.Index>] = []
        for query in queries where !query.isEmpty {
            var start = searchStart ?? text.startIndex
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
