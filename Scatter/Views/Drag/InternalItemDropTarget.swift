import AppKit
import SwiftUI

/// Sidebar drop surface for in-app item drags. Hit-tests only while a canvas item session is active
/// so collection row clicks / reorder gestures stay intact.
struct InternalItemDropTarget: NSViewRepresentable {
    var collectionID: UUID
    /// When true, this row is the open collection — reject drop (canvas owns same-collection moves).
    var isCurrentCollection: Bool
    var session: ItemDragSessionController
    var onHover: (Bool) -> Void
    var onDrop: (_ itemID: UUID, _ isCopy: Bool) -> Bool

    func makeNSView(context: Context) -> InternalItemDropNSView {
        let view = InternalItemDropNSView()
        apply(to: view)
        return view
    }

    func updateNSView(_ nsView: InternalItemDropNSView, context: Context) {
        apply(to: nsView)
    }

    private func apply(to view: InternalItemDropNSView) {
        view.collectionID = collectionID
        view.isCurrentCollection = isCurrentCollection
        view.session = session
        view.onHover = onHover
        view.onDrop = onDrop
        view.registerForDraggedTypes([ItemDragPasteboard.pasteboardType])
    }
}

final class InternalItemDropNSView: NSView {
    var collectionID: UUID = UUID()
    var isCurrentCollection = false
    weak var session: ItemDragSessionController?
    var onHover: ((Bool) -> Void)?
    var onDrop: ((UUID, Bool) -> Bool)?

    private var hovering = false

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        // Participate only during an in-app item drag so taps / reorder still reach SwiftUI.
        guard session?.isActive == true else { return nil }
        return super.hitTest(point)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        draggingUpdated(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard ItemDragPasteboard.itemID(from: sender.draggingPasteboard) != nil,
              !isCurrentCollection else {
            setHovering(false)
            return []
        }
        setHovering(true)
        return NSEvent.modifierFlags.contains(.option) ? .copy : .move
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        setHovering(false)
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        setHovering(false)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard ItemDragPasteboard.itemID(from: sender.draggingPasteboard) != nil,
              !isCurrentCollection else {
            return false
        }
        return true
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { setHovering(false) }
        guard let itemID = ItemDragPasteboard.itemID(from: sender.draggingPasteboard),
              !isCurrentCollection else {
            return false
        }
        let isCopy = NSEvent.modifierFlags.contains(.option)
        return onDrop?(itemID, isCopy) ?? false
    }

    private func setHovering(_ active: Bool) {
        guard hovering != active else { return }
        hovering = active
        onHover?(active)
    }
}
