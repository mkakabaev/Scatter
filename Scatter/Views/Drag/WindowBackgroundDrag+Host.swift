import AppKit

extension WindowBackgroundDragView {
    /// AppKit backing view for `WindowBackgroundDragView` (events, drag session, hit-testing).
    final class Host: NSView, NSDraggingSource {
        /// Stable lookup for ⌘V placement — avoids ambiguous walks when multiple drag views exist.
        private static let canvasDropIdentifier = NSUserInterfaceItemIdentifier("scatter.canvasDrop")

        var onClick: (() -> Void)?
        var onDoubleClick: (() -> Void)?
        var contextMenuItems: [WindowBackgroundDragView.MenuItem] = []
        var onContextMenuOpen: (() -> Void)?
        var onURLsDropped: ((PasteboardContents, CGPoint) -> Bool)?
        var onExternalDragChanged: ((Bool) -> Void)?
        var passesMouseEventsThrough = false
        /// True when this view is the canvas drop surface (set from `onURLsDropped != nil`).
        var isCanvasDropTarget = false {
            didSet {
                identifier = isCanvasDropTarget ? Self.canvasDropIdentifier : nil
            }
        }
        var itemFrames: [WindowBackgroundDragView.ItemFrame] = [] {
            didSet {
                if itemFrames != oldValue { updateItemToolTips() }
            }
        }
        /// Display-time tooltip text. Registration still uses `ItemFrame.toolTip`.
        var itemToolTip: ((UUID) -> String)?
        var itemContextMenuItems: ((UUID) -> [WindowBackgroundDragView.MenuItem])?
        var itemContextMenuBlockedRects: [CGRect] = []
        var itemDragHandling: WindowBackgroundDragView.ItemDragHandling?
        var marqueeHandling: WindowBackgroundDragView.MarqueeHandling?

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
        /// Cache internal drag item IDs across `draggingUpdated` (avoids repeated pasteboard XPC).
        var internalItemIDsCacheChangeCount: Int?
        var internalItemIDsCacheResult: Set<UUID> = []
        /// Cache sole-`.scatterlib` detection with the same pasteboard generation.
        var snapshotDragCacheChangeCount: Int?
        var snapshotDragCacheResult = false
        /// Last value sent to `onExternalDragChanged`, so `draggingUpdated` does not republish.
        var externalDragActive = false
        /// True while an accepted internal item drag is over this canvas (snap UI).
        var internalDragActive = false
        /// Active canvas item drag ids (for outside mask + Trash). Cleared in `draggingSession:endedAt:`.
        var activeItemDragIDs: Set<UUID> = []
        /// Whether the active item drag published `fileURL` / `public.url` (apps: false).
        var activeItemDragAllowsExternalCopy = false
        /// Temp webloc / pasted-image link for the in-flight session.
        var activeDragEndCleanup: (() -> Void)?
        /// Favicon stamps for URL weblocs in the in-flight session. Cleared in `endedAt`.
        var activeWeblocIconStamps: [() -> Void] = []
        /// Starts icns prep for those weblocs after `beginDraggingSession`.
        var activeWeblocIconPreparations: [() -> Void] = []
        /// True after the first leave-app stamp for this session.
        var didStampWeblocIconsForSession = false
        /// Temps from finished sessions — kept until the next drag (or safety delay) so Finder
        /// “Keep Both” / slow copies still find the source (`-43` if we delete too soon).
        var pendingDragTempCleanups: [() -> Void] = []
        var pendingDragTempSafetyWorkItem: DispatchWorkItem?
        /// Last-resort orphan cleanup if the user never starts another drag.
        static let dragTempSafetyCleanupDelay: TimeInterval = 5 * 60

        /// `nonisolated`: with many dragging items AppKit converts their frames on a concurrent queue
        /// (`beginDraggingSession` → `convertRect:toView:`), and a main-actor getter traps there.
        nonisolated override var isFlipped: Bool { true }

        override func hitTest(_ point: NSPoint) -> NSView? {
            if passesMouseEventsThrough { return nil }
            return super.hitTest(point)
        }

        /// Prefer the tagged canvas drop view over a generic `onURLsDropped` walk.
        static func canvasDropTarget(in root: NSView?) -> Host? {
            guard let root else { return nil }
            if let drag = root as? Host, drag.isCanvasDropTarget {
                return drag
            }
            for child in root.subviews {
                if let found = canvasDropTarget(in: child) { return found }
            }
            return nil
        }

        /// Canvas surface that owns tile frames (not the pass-through drop overlay).
        static func canvasItemHitTarget(in root: NSView?) -> Host? {
            guard let root else { return nil }
            if let drag = root as? Host,
               drag.isCanvasDropTarget,
               drag.itemContextMenuItems != nil {
                return drag
            }
            for child in root.subviews {
                if let found = canvasItemHitTarget(in: child) { return found }
            }
            return nil
        }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        /// Window moves are owned by `LauncherWindow.trackUserMove`, never AppKit background drag.
        override var mouseDownCanMoveWindow: Bool { false }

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
                .publicURL,
                .publicFileURL,
            ]
            // Only the canvas surface that owns `itemDragHandling` accepts internal item drags.
            // The pass-through Finder overlay must NOT register this type — it sits above the
            // canvas and would swallow the session with a permanent reject (no snap UI / no drop).
            if itemDragHandling != nil {
                types.append(.internalItem)
            }
            if registeredDraggedTypes != types {
                registerForDraggedTypes(types)
            }
        }

        deinit {
            if let rightMouseMonitor {
                NSEvent.removeMonitor(rightMouseMonitor)
            }
        }

        // MARK: - Pointer: item drag session, selection box, or window drag

        override func mouseDown(with event: NSEvent) {
            guard event.type == .leftMouseDown, window != nil else { return }
            let local = convert(event.locationInWindow, from: nil)

            if let handling = itemDragHandling,
               let itemID = itemID(at: local) {
                guard handling.allowsItemPointer() else { return }
                trackItemPointer(event: event, itemID: itemID, handling: handling)
                return
            }

            if let marqueeHandling {
                trackMarquee(event: event, handling: marqueeHandling)
                return
            }

            trackWindowDrag(event: event)
        }

        // MARK: - Tooltips

        private func updateItemToolTips() {
            removeAllToolTips()
            for item in itemFrames where !item.toolTip.isEmpty {
                addToolTip(item.frame, owner: self, userData: nil)
            }
        }
    }
}

extension WindowBackgroundDragView.Host: NSViewToolTipOwner {
    func view(
        _ view: NSView,
        stringForToolTip tag: NSView.ToolTipTag,
        point: NSPoint,
        userData data: UnsafeMutableRawPointer?
    ) -> String {
        guard let id = itemID(at: point) else { return "" }
        if let itemToolTip {
            return itemToolTip(id)
        }
        return itemFrames.last(where: { $0.id == id })?.toolTip ?? ""
    }
}
