import Foundation

/// One row of the sidebar Recent list.
struct RecentItem: Identifiable, Equatable {
    let item: LauncherItem
    let collectionName: String

    var id: UUID { item.id }
}

extension AppStore {
    /// Most recently opened first, across all collections. Order comes from `recentItemIDs` (frozen
    /// while the launcher is up); names, icons, and removals are live.
    func recentItems(limit: Int) -> [RecentItem] {
        var recents: [RecentItem] = []
        for id in recentItemIDs {
            guard recents.count < limit else { break }
            for collection in state.collections {
                guard let item = collection.items.first(where: { $0.id == id }) else { continue }
                recents.append(RecentItem(item: item, collectionName: collection.name))
                break
            }
        }
        return recents
    }

    /// Stamp a confirmed open. The Recent list picks it up on the next show, so rows never move
    /// under the pointer.
    func recordOpen(_ itemID: UUID, at date: Date = Date()) {
        setLastOpenedAt(date, for: itemID)
    }

    /// Forget that the item was opened. It stays in its collection and returns on the next open.
    func removeFromRecents(_ itemID: UUID) {
        setLastOpenedAt(nil, for: itemID)
        recentItemIDs.removeAll { $0 == itemID }
    }

    /// Open the item's own collection and make it the sole selection.
    func showInCollection(_ itemID: UUID) {
        guard let collection = state.collections.first(where: { $0.items.contains { $0.id == itemID } }) else {
            return
        }
        selectCollection(collection.id)
        setCanvasSelection(itemID)
    }

    private func setLastOpenedAt(_ date: Date?, for itemID: UUID) {
        guard findItem(itemID) != nil else { return }
        mutate {
            for ci in $0.collections.indices {
                guard let ii = $0.collections[ci].items.firstIndex(where: { $0.id == itemID }) else { continue }
                $0.collections[ci].items[ii].lastOpenedAt = date
                return
            }
        }
    }

    func refreshRecentItemIDs() {
        recentItemIDs = Self.recentItemIDs(in: state)
    }

    static func recentItemIDs(in state: AppState) -> [UUID] {
        state.collections
            .flatMap(\.items)
            .compactMap { item in item.lastOpenedAt.map { (id: item.id, date: $0) } }
            .sorted { $0.date > $1.date }
            .map(\.id)
    }
}
