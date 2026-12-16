import AppKit
import SwiftUI

/// Chrome for an in-flight canvas item `NSDraggingSession`.
/// Kept off `AppStore` so Option / pointer updates do not invalidate every subscriber.
@MainActor
final class ItemDragSessionController: ObservableObject {
    /// All tiles participating in the session (1 = single-item drag).
    @Published private(set) var draggingItemIDs: Set<UUID> = []
    /// Tile under the pointer at drag start (sidebar icon-center probe).
    @Published private(set) var primaryItemID: UUID?
    /// Single-item only: true for move (leave a dim ghost); false while Option-copy so the source stays full.
    /// Multi-item drags always keep sources visible (semitransparent) — this stays false.
    @Published private(set) var hidesSource = false
    /// Mouse position relative to the primary tile origin at drag start (flipped view coords).
    private(set) var grabOffset: CGSize = .zero
    /// Last cursor in canvas drop-view coords from `draggingSession:movedTo:` (sidebar drop must
    /// reuse this — `NSEvent.mouseLocation` at mouse-up can disagree with the highlight probe).
    private(set) var lastCursorInCanvasView: CGPoint?
    /// Escape (or other cancel) during the session — blocks `endedAt` hover commit.
    private(set) var wasCancelled = false
    /// Local Escape monitor for the in-flight session (`nonisolated(unsafe)` for `end` cleanup).
    nonisolated(unsafe) private var cancelMonitor: Any?

    /// Shared dim for drag sources left on the canvas (single-move ghost + multi).
    static let sourceGhostOpacity: Double = 0.4

    /// True while a canvas item drag session is live (sidebar drop overlay hit-tests only then).
    var isActive: Bool { !draggingItemIDs.isEmpty }

    var isMulti: Bool { draggingItemIDs.count >= 2 }

    func begin(itemIDs: Set<UUID>, primaryID: UUID, hideSource: Bool, grabOffset: CGSize) {
        removeCancelMonitor()
        draggingItemIDs = itemIDs
        primaryItemID = primaryID
        // Multi: never use the single-item ghost flag — originals stay put at reduced opacity.
        hidesSource = itemIDs.count >= 2 ? false : hideSource
        self.grabOffset = grabOffset
        lastCursorInCanvasView = nil
        wasCancelled = false
        cancelMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == UInt16(KeyCode.escape.rawValue) {
                self?.wasCancelled = true
            }
            return event
        }
    }

    func setHidesSource(_ hide: Bool) {
        guard !isMulti else { return }
        if hidesSource != hide {
            hidesSource = hide
        }
    }

    func noteCursorInCanvasView(_ cursor: CGPoint) {
        lastCursorInCanvasView = cursor
    }

    func end() {
        removeCancelMonitor()
        draggingItemIDs = []
        primaryItemID = nil
        hidesSource = false
        grabOffset = .zero
        lastCursorInCanvasView = nil
        wasCancelled = false
    }

    private func removeCancelMonitor() {
        if let cancelMonitor {
            NSEvent.removeMonitor(cancelMonitor)
            self.cancelMonitor = nil
        }
    }

    /// Opacity for a canvas tile while this session is active (`1` when not a drag source).
    func sourceOpacity(for itemID: UUID) -> Double {
        guard draggingItemIDs.contains(itemID) else { return 1 }
        if isMulti { return Self.sourceGhostOpacity }
        return hidesSource ? Self.sourceGhostOpacity : 1
    }

    /// Primary tile top-left in canvas drop-view coordinates (unclamped — may be negative over the sidebar).
    func tileOrigin(forCursorInCanvasView cursor: CGPoint) -> CGPoint {
        CGPoint(x: cursor.x - grabOffset.width, y: cursor.y - grabOffset.height)
    }

    /// Dragged item icon center in AppKit screen coordinates (same space as sidebar row frames).
    /// Uses the primary (grabbed) tile so multi-drags keep a stable sidebar probe.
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

    /// Icon center using the last drag-move cursor (same probe as sidebar highlight).
    /// Falls back to `cursorScreenPoint` / mouse only when no move has been recorded yet.
    func iconCenterScreenPoint(
        settings: AppState.Settings,
        cursorScreenPoint: CGPoint? = nil
    ) -> CGPoint? {
        if let lastCursorInCanvasView {
            return iconCenterScreenPoint(cursorInCanvasView: lastCursorInCanvasView, settings: settings)
        }
        guard let window = NSApp.windows.first(where: { $0 is LauncherWindow && $0.isVisible }),
              let canvas = WindowBackgroundDragNSView.canvasDropTarget(in: window.contentView)
        else { return nil }
        let screen = cursorScreenPoint ?? NSEvent.mouseLocation
        let windowPoint = window.convertPoint(fromScreen: screen)
        let cursorInView = canvas.convert(windowPoint, from: nil)
        return iconCenterScreenPoint(cursorInCanvasView: cursorInView, settings: settings)
    }
}
