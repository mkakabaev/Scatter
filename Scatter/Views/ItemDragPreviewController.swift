import SwiftUI

/// Window-level canvas-item drag preview. Kept off `AppStore` so pointer moves
/// do not invalidate every `EnvironmentObject` subscriber.
@MainActor
final class ItemDragPreviewController: ObservableObject {
    struct Preview: Equatable {
        var itemID: UUID
        var globalOrigin: CGPoint
    }

    @Published private(set) var preview: Preview?

    func set(itemID: UUID, globalOrigin: CGPoint) {
        let next = Preview(itemID: itemID, globalOrigin: globalOrigin)
        if preview != next {
            preview = next
        }
    }

    func clear() {
        preview = nil
    }
}

private struct ItemDragPreviewControllerKey: EnvironmentKey {
    static let defaultValue: ItemDragPreviewController? = nil
}

extension EnvironmentValues {
    /// Write-only access for `CanvasView` — reading this key does not subscribe to preview churn.
    var itemDragPreviewController: ItemDragPreviewController? {
        get { self[ItemDragPreviewControllerKey.self] }
        set { self[ItemDragPreviewControllerKey.self] = newValue }
    }
}

/// Floating copy of the dragged canvas tile; only this view observes preview pointer churn.
struct ItemDragPreviewOverlay: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject var controller: ItemDragPreviewController

    var body: some View {
        if let preview = controller.preview,
           let item = store.findItem(preview.itemID) {
            let settings = store.state.settings
            let iconSize = settings.iconSize
            let labelSize = settings.labelSize
            let titleLineLimit = settings.titleLineLimit
            let tileWidth = TileMetrics.tileWidth(iconSize: iconSize)
            let tileHeight = TileMetrics.tileHeight(
                iconSize: iconSize,
                labelSize: labelSize,
                titleLineLimit: titleLineLimit
            )
            GeometryReader { geo in
                let root = geo.frame(in: .global)
                let local = CGPoint(
                    x: preview.globalOrigin.x - root.minX,
                    y: preview.globalOrigin.y - root.minY
                )
                LauncherItemView(
                    item: item,
                    iconSize: iconSize,
                    labelSize: labelSize,
                    titleLineLimit: titleLineLimit,
                    isSelected: false
                )
                .frame(width: tileWidth, height: tileHeight, alignment: .top)
                .offset(x: local.x, y: local.y)
            }
            .allowsHitTesting(false)
        }
    }
}
