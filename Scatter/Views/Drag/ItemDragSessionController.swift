import SwiftUI

/// Chrome for an in-flight canvas item `NSDraggingSession`.
/// Kept off `AppStore` so Option / pointer updates do not invalidate every subscriber.
@MainActor
final class ItemDragSessionController: ObservableObject {
    @Published private(set) var draggingItemID: UUID?
    /// False while Option-copy is active so the source tile stays visible.
    @Published private(set) var hidesSource = false
    /// Mouse position relative to the tile origin at drag start (flipped view coords).
    private(set) var grabOffset: CGSize = .zero

    /// True while a canvas item drag session is live (sidebar drop overlay hit-tests only then).
    var isActive: Bool { draggingItemID != nil }

    func begin(itemID: UUID, hideSource: Bool, grabOffset: CGSize) {
        draggingItemID = itemID
        hidesSource = hideSource
        self.grabOffset = grabOffset
    }

    func setHidesSource(_ hide: Bool) {
        if hidesSource != hide {
            hidesSource = hide
        }
    }

    func end() {
        draggingItemID = nil
        hidesSource = false
        grabOffset = .zero
    }
}
