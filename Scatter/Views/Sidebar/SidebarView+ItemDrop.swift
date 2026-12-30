import AppKit
import SwiftUI

/// Registers one collection row’s view for icon-center hit-testing. The session reads the row’s
/// screen frame live (`screenFrame`) — a cached rect goes stale when the window moves or the list scrolls.
/// Does not participate in drops (`hitTest` always nil) — the list-wide surface owns that.
struct SidebarRowFrameReporter: NSViewRepresentable {
    var collectionID: UUID
    var session: ItemDragSessionController

    func makeNSView(context: Context) -> SidebarRowFrameNSView {
        let view = SidebarRowFrameNSView()
        apply(to: view)
        return view
    }

    func updateNSView(_ nsView: SidebarRowFrameNSView, context: Context) {
        apply(to: nsView)
    }

    static func dismantleNSView(_ nsView: SidebarRowFrameNSView, coordinator: ()) {
        nsView.session?.unregisterSidebarRow(nsView, for: nsView.collectionID)
    }

    private func apply(to view: SidebarRowFrameNSView) {
        if view.collectionID != collectionID {
            view.session?.unregisterSidebarRow(view, for: view.collectionID)
        }
        view.collectionID = collectionID
        view.session = session
        view.registerIfInWindow()
    }
}

final class SidebarRowFrameNSView: NSView {
    var collectionID: UUID = UUID()
    weak var session: ItemDragSessionController?

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Current AppKit screen frame of the part not clipped by the scroll viewport; nil when not in
    /// a window or scrolled fully out of view (a hidden row must not take icon-center drops).
    var screenFrame: CGRect? {
        guard let window else { return nil }
        // `visibleRect` is not limited to `bounds` when this view and its host do not clip
        // (`clipsToBounds` is false by default) — it would report the whole scroll viewport.
        let visible = visibleRect.intersection(bounds)
        guard !visible.isEmpty else { return nil }
        return window.convertToScreen(convert(visible, to: nil))
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            session?.unregisterSidebarRow(self, for: collectionID)
        } else {
            registerIfInWindow()
        }
    }

    fileprivate func registerIfInWindow() {
        guard window != nil else { return }
        session?.registerSidebarRow(self, for: collectionID)
    }
}

/// Full sidebar drop surface for in-app item drags. Covers list gaps / filler / chrome so a
/// release still commits when the **icon center** highlight is set but the cursor is not
/// over a row (common when grabbing a tile by its bottom edge).
struct SidebarItemDropSurface: NSViewRepresentable {
    var session: ItemDragSessionController
    /// True when the highlighted / icon-center destination can accept (drives the drag cursor).
    var hasValidDestination: () -> Bool
    var onDrop: (_ itemIDs: Set<UUID>, _ isCopy: Bool, _ cursorScreen: CGPoint) -> Bool

    func makeNSView(context: Context) -> SidebarItemDropNSView {
        let view = SidebarItemDropNSView()
        apply(to: view)
        return view
    }

    func updateNSView(_ nsView: SidebarItemDropNSView, context: Context) {
        apply(to: nsView)
    }

    private func apply(to view: SidebarItemDropNSView) {
        view.session = session
        view.hasValidDestination = hasValidDestination
        view.onDrop = onDrop
        let types: [NSPasteboard.PasteboardType] = [.internalItem]
        if view.registeredDraggedTypes != types {
            view.registerForDraggedTypes(types)
        }
    }
}

final class SidebarItemDropNSView: NSView {
    weak var session: ItemDragSessionController?
    var hasValidDestination: (() -> Bool)?
    var onDrop: ((Set<UUID>, Bool, CGPoint) -> Bool)?
    private var internalDragCacheChangeCount: Int?
    private var internalDragCacheResult = false

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        // Only intercept while an item drag is live so taps / reorder reach SwiftUI.
        guard session?.isActive == true else { return nil }
        return super.hitTest(point)
    }

    private func cursorScreenPoint(from sender: NSDraggingInfo) -> CGPoint {
        guard let window else { return NSEvent.mouseLocation }
        let inWindow = convert(sender.draggingLocation, to: nil)
        return window.convertPoint(toScreen: inWindow)
    }

    private func containsInternalItem(in sender: NSDraggingInfo) -> Bool {
        let changeCount = sender.draggingPasteboard.changeCount
        if internalDragCacheChangeCount == changeCount {
            return internalDragCacheResult
        }
        let result = ItemDragPasteboard.containsInternalItem(sender.draggingPasteboard)
        internalDragCacheChangeCount = changeCount
        internalDragCacheResult = result
        return result
    }

    private func clearCache() {
        internalDragCacheChangeCount = nil
        internalDragCacheResult = false
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        clearCache()
        return draggingUpdated(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard containsInternalItem(in: sender) else {
            return []
        }
        // Match highlight: only show move/copy when icon-center targeting has a dest.
        guard hasValidDestination?() == true else { return [] }
        return NSEvent.modifierFlags.contains(.option) ? .copy : .move
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        clearCache()
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        clearCache()
    }

    override func concludeDragOperation(_ sender: NSDraggingInfo?) {
        clearCache()
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        containsInternalItem(in: sender)
            && hasValidDestination?() == true
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { clearCache() }
        let ids = Set(ItemDragPasteboard.itemIDs(from: sender.draggingPasteboard))
        guard !ids.isEmpty else { return false }
        let isCopy = NSEvent.modifierFlags.contains(.option)
        return onDrop?(ids, isCopy, cursorScreenPoint(from: sender)) ?? false
    }
}
