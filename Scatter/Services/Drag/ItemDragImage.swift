import AppKit
import SwiftUI

/// Bitmap drag preview for `NSDraggingItem` (system session owns compositing / opacity).
enum ItemDragImage {
    @MainActor
    static func snapshot(
        item: LauncherItem,
        iconSize: CGFloat,
        labelSize: CGFloat,
        titleLineLimit: Int,
        canvasBackground: HexColor
    ) -> NSImage? {
        let width = TileMetrics.tileWidth(iconSize: iconSize)
        let height = TileMetrics.paintedTileHeight(
            displayName: item.displayName,
            iconSize: iconSize,
            labelSize: labelSize,
            titleLineLimit: titleLineLimit
        )
        let view = LauncherItemView(
            item: item,
            iconSize: iconSize,
            labelSize: labelSize,
            titleLineLimit: titleLineLimit,
            isSelected: false
        )
        .frame(width: width, height: height, alignment: .top)
        // Offscreen render: no window environment, so seed the canvas surface explicitly.
        .environment(\.surface, Surface(canvasBackground))
        let renderer = ImageRenderer(content: view)
        renderer.scale = NSScreen.screens.map(\.backingScaleFactor).max() ?? 2
        return renderer.nsImage
    }
}
