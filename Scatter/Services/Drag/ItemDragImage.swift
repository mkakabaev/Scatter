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
        .environment(\.surface, Surface.root(canvasBackground))
        let renderer = ImageRenderer(content: view)
        renderer.scale = NSScreen.screens.map(\.backingScaleFactor).max() ?? 2
        guard let image = renderer.nsImage else { return nil }
        // Point size for `NSDraggingItem` — ImageRenderer can report pixel dimensions.
        image.size = NSSize(width: width, height: height)
        return image
    }

    /// Name-list drag preview at the live row size (full wrapped title).
    @MainActor
    static func nameListSnapshot(
        item: LauncherItem,
        labelSize: CGFloat,
        canvasBackground: HexColor,
        size: CGSize?
    ) -> NSImage? {
        let view = NameListRowView(
            item: item,
            labelSize: labelSize,
            isSelected: false,
            iconRefreshToken: 0,
            pasteSubtitle: CanvasItemToolTip.pasteSubtitle(for: item)
        )
        .frame(
            width: size.map { max($0.width, 1) },
            height: size.map { max($0.height, 1) },
            alignment: .leading
        )
        .environment(\.surface, Surface.root(canvasBackground))
        let renderer = ImageRenderer(content: view)
        renderer.scale = NSScreen.screens.map(\.backingScaleFactor).max() ?? 2
        guard let image = renderer.nsImage else { return nil }
        if let size {
            image.size = NSSize(width: max(size.width, 1), height: max(size.height, 1))
        }
        return image
    }
}
