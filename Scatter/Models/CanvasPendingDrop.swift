import Foundation

/// Held until Default / Open With {editor} / Cancel — whole batch is atomic.
struct CanvasPendingDrop: Identifiable {
    let id = UUID()
    /// The whole drop or paste, in pasteboard order; committed only if the dialog confirms.
    let items: [LauncherItem]
    /// Files/folders in `items` that need the Open With confirmation (not `*.code-workspace`).
    let openChoiceIDs: Set<UUID>
    /// Managed pastes written for this batch; recycled if it is discarded.
    var ownedPastes: [URL] = []
    /// Keyboard ⌘V next-free cells — honor them instead of re-probing the tile origin.
    var honorsPrecomputedCells = false

    var openChoiceItems: [LauncherItem] {
        items.filter { openChoiceIDs.contains($0.id) }
    }
}
