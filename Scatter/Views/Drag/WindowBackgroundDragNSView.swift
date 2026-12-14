import AppKit
import UniformTypeIdentifiers

final class WindowBackgroundDragNSView: NSView, NSDraggingSource {
    /// Stable lookup for ⌘V placement — avoids ambiguous walks when multiple drag views exist.
    static let canvasDropIdentifier = NSUserInterfaceItemIdentifier("scatter.canvasDrop")

    var onClick: (() -> Void)?
    var contextMenuItems: [WindowBackgroundDragView.MenuItem] = []
    var onContextMenuOpen: (() -> Void)?
    var onURLsDropped: ((PasteboardContents, CGPoint) -> Void)?
    var onExternalDragChanged: ((Bool) -> Void)?
    var passesMouseEventsThrough = false
    /// True when this view is the canvas drop surface (set from `onURLsDropped != nil`).
    var isCanvasDropTarget = false {
        didSet {
            identifier = isCanvasDropTarget ? Self.canvasDropIdentifier : nil
        }
    }
    var itemFrames: [WindowBackgroundDragView.ItemFrame] = []
    var itemContextMenuItems: ((UUID) -> [WindowBackgroundDragView.MenuItem])?
    var itemContextMenuBlockedRects: [CGRect] = []
    var itemDragHandling: WindowBackgroundDragView.ItemDragHandling?

    var lastMenuPoint: CGPoint = .zero
    /// Retains leaf-item targets for the open context menu.
    var menuHandlers: [ContextMenuHandler] = []

    /// Event monitor token — `nonisolated(unsafe)` so `deinit` can remove it off the main actor.
    nonisolated(unsafe) var rightMouseMonitor: Any?

    /// Match historical item-drag threshold in `CanvasView`.
    let dragThreshold: CGFloat = 4
    /// Cache `PasteboardIngest.read` across `draggingUpdated` for the same pasteboard generation.
    var acceptCacheChangeCount: Int?
    var acceptCacheResult = false
    /// Last value sent to `onExternalDragChanged`, so `draggingUpdated` does not republish.
    var externalDragActive = false
    /// True while an accepted internal item drag is over this canvas (snap UI).
    var internalDragActive = false
    /// Active canvas item drag (for outside mask + Trash). Cleared in `draggingSession:endedAt:`.
    var activeItemDragID: UUID?
    /// Whether the active item drag published `fileURL` / `public.url` (apps: false).
    var activeItemDragAllowsExternalCopy = false
    /// Temp webloc / pasted-image link for the in-flight session.
    var activeDragEndCleanup: (() -> Void)?
    /// Temps from finished sessions — kept until the next drag (or safety delay) so Finder
    /// “Keep Both” / slow copies still find the source (`-43` if we delete too soon).
    var pendingDragTempCleanups: [() -> Void] = []
    var pendingDragTempSafetyWorkItem: DispatchWorkItem?
    /// Last-resort orphan cleanup if the user never starts another drag.
    static let dragTempSafetyCleanupDelay: TimeInterval = 5 * 60
    /// Non-standard key so Finder does not replace the tile snapshot with a file glyph.
    static let itemDragImageComponentKey = NSDraggingItem.ImageComponentKey("scatter.itemDragPreview")

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        if passesMouseEventsThrough { return nil }
        return super.hitTest(point)
    }

    /// Prefer the tagged canvas drop view over a generic `onURLsDropped` walk.
    static func canvasDropTarget(in root: NSView?) -> WindowBackgroundDragNSView? {
        guard let root else { return nil }
        if let drag = root as? WindowBackgroundDragNSView, drag.isCanvasDropTarget {
            return drag
        }
        for child in root.subviews {
            if let found = canvasDropTarget(in: child) { return found }
        }
        return nil
    }

    /// Canvas surface that owns tile frames (not the pass-through drop overlay).
    static func canvasItemHitTarget(in root: NSView?) -> WindowBackgroundDragNSView? {
        guard let root else { return nil }
        if let drag = root as? WindowBackgroundDragNSView,
           drag.isCanvasDropTarget,
           drag.itemContextMenuItems != nil {
            return drag
        }
        for child in root.subviews {
            if let found = canvasItemHitTarget(in: child) { return found }
        }
        return nil
    }

    /// Tile under the mouse in the visible launcher window, if any (same hit rules as item context menus).
    static func itemIDUnderMouse() -> UUID? {
        guard let window = NSApp.windows.first(where: { $0 is LauncherWindow && $0.isVisible }),
              let canvas = canvasItemHitTarget(in: window.contentView) else {
            return nil
        }
        let windowPoint = window.convertPoint(fromScreen: NSEvent.mouseLocation)
        let local = canvas.convert(windowPoint, from: nil)
        return canvas.itemID(at: local)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerDraggedTypes()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func registerDraggedTypes() {
        var types: [NSPasteboard.PasteboardType] = [
            .fileURL,
            .URL,
            NSPasteboard.PasteboardType(UTType.url.identifier),
            NSPasteboard.PasteboardType(UTType.fileURL.identifier),
        ]
        // Only the canvas surface that owns `itemDragHandling` accepts internal item drags.
        // The pass-through Finder overlay must NOT register this type — it sits above the
        // canvas and would swallow the session with a permanent reject (no snap UI / no drop).
        if itemDragHandling != nil {
            types.append(ItemDragPasteboard.pasteboardType)
        }
        registerForDraggedTypes(types)
    }

    deinit {
        if let rightMouseMonitor {
            NSEvent.removeMonitor(rightMouseMonitor)
        }
    }

    // MARK: - Pointer: item drag session or window drag

    override func mouseDown(with event: NSEvent) {
        guard event.type == .leftMouseDown, window != nil else { return }
        let local = convert(event.locationInWindow, from: nil)

        if let handling = itemDragHandling,
           let itemID = itemID(at: local) {
            trackItemPointer(event: event, itemID: itemID, handling: handling)
            return
        }

        trackWindowDrag(event: event)
    }
}
