import AppKit
import SwiftUI

/// Sidebar drop surface for in-app item drags. Hit-tests only while a canvas item session is active
/// so collection row clicks / reorder gestures stay intact.
/// Hover / commit use the dragged item’s **icon center** (not the cursor) via `onDrop`.
struct InternalItemDropTarget: NSViewRepresentable {
    var collectionID: UUID
    var session: ItemDragSessionController
    /// Publishes this row’s AppKit screen frame for icon-center hit-testing (nil on detach).
    var onScreenFrameChange: (UUID, CGRect?) -> Void
    /// Commit using the highlighted / icon-center destination. `cursorScreen` is the drag
    /// location in AppKit screen coords (fallback probe when hover was never set).
    var onDrop: (_ itemIDs: Set<UUID>, _ isCopy: Bool, _ cursorScreen: CGPoint) -> Bool

    func makeNSView(context: Context) -> InternalItemDropNSView {
        let view = InternalItemDropNSView()
        apply(to: view)
        return view
    }

    func updateNSView(_ nsView: InternalItemDropNSView, context: Context) {
        apply(to: nsView)
    }

    static func dismantleNSView(_ nsView: InternalItemDropNSView, coordinator: ()) {
        nsView.onScreenFrameChange?(nsView.collectionID, nil)
    }

    private func apply(to view: InternalItemDropNSView) {
        view.collectionID = collectionID
        view.session = session
        view.onScreenFrameChange = onScreenFrameChange
        view.onDrop = onDrop
        view.registerForDraggedTypes([.internalItem])
        view.reportScreenFrame()
    }
}

final class InternalItemDropNSView: NSView {
    var collectionID: UUID = UUID()
    weak var session: ItemDragSessionController?
    var onScreenFrameChange: ((UUID, CGRect?) -> Void)?
    var onDrop: ((Set<UUID>, Bool, CGPoint) -> Bool)?

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        // Participate only during an in-app item drag so taps / reorder still reach SwiftUI.
        guard session?.isActive == true else { return nil }
        return super.hitTest(point)
    }

    override func layout() {
        super.layout()
        reportScreenFrame()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            onScreenFrameChange?(collectionID, nil)
        } else {
            reportScreenFrame()
        }
    }

    func reportScreenFrame() {
        guard let window else { return }
        let rectInWindow = convert(bounds, to: nil)
        onScreenFrameChange?(collectionID, window.convertToScreen(rectInWindow))
    }

    private func cursorScreenPoint(from sender: NSDraggingInfo) -> CGPoint {
        guard let window else { return NSEvent.mouseLocation }
        let inWindow = convert(sender.draggingLocation, to: nil)
        return window.convertPoint(toScreen: inWindow)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        draggingUpdated(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        // Accept whenever an internal item is over any sidebar row so drop can re-target by icon center.
        guard ItemDragPasteboard.containsInternalItem(sender.draggingPasteboard) else {
            return []
        }
        return NSEvent.modifierFlags.contains(.option) ? .copy : .move
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        ItemDragPasteboard.containsInternalItem(sender.draggingPasteboard)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let ids = Set(ItemDragPasteboard.itemIDs(from: sender.draggingPasteboard))
        guard !ids.isEmpty else { return false }
        let isCopy = NSEvent.modifierFlags.contains(.option)
        return onDrop?(ids, isCopy, cursorScreenPoint(from: sender)) ?? false
    }
}
