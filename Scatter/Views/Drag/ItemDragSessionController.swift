import AppKit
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

    /// Tile top-left in canvas drop-view coordinates (unclamped — may be negative over the sidebar).
    func tileOrigin(forCursorInCanvasView cursor: CGPoint) -> CGPoint {
        CGPoint(x: cursor.x - grabOffset.width, y: cursor.y - grabOffset.height)
    }

    /// Dragged item icon center in AppKit screen coordinates (same space as sidebar row frames).
    func iconCenterScreenPoint(
        cursorInCanvasView: CGPoint,
        settings: AppState.Settings
    ) -> CGPoint? {
        guard isActive,
              let window = NSApp.windows.first(where: { $0 is LauncherWindow && $0.isVisible }),
              let canvas = WindowBackgroundDragNSView.canvasDropTarget(in: window.contentView)
        else { return nil }
        let origin = tileOrigin(forCursorInCanvasView: cursorInCanvasView)
        let iconLocal = SnapToGrid.iconCenter(forTileOrigin: origin, settings: settings)
        let inWindow = canvas.convert(iconLocal, to: nil)
        return window.convertPoint(toScreen: inWindow)
    }

    /// Icon center from the current mouse location (sidebar drop path).
    func iconCenterScreenPoint(settings: AppState.Settings) -> CGPoint? {
        guard let window = NSApp.windows.first(where: { $0 is LauncherWindow && $0.isVisible }),
              let canvas = WindowBackgroundDragNSView.canvasDropTarget(in: window.contentView)
        else { return nil }
        let windowPoint = window.convertPoint(fromScreen: NSEvent.mouseLocation)
        let cursorInView = canvas.convert(windowPoint, from: nil)
        return iconCenterScreenPoint(cursorInCanvasView: cursorInView, settings: settings)
    }
}
