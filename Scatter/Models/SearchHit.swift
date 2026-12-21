import Foundation

struct SearchHit: Identifiable, Equatable {
    var id: UUID { item.id }
    var item: LauncherItem
    var collectionName: String
    /// Matched spans in `item.displayName` (direct and layout-translit queries; may overlap).
    var titleMatches: [Range<String.Index>] = []
    /// Searched URL text (URL items only); `urlMatches` index into it.
    var url: String? = nil
    var urlMatches: [Range<String.Index>] = []
}
