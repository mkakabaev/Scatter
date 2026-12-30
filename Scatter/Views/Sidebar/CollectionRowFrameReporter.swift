import AppKit
import SwiftUI

/// Registers one collection row’s view for icon-center hit-testing. The session reads the row’s
/// screen frame live (`screenFrame`) — a cached rect goes stale when the window moves or the list scrolls.
/// Does not participate in drops (`hitTest` always nil) — `SidebarItemDropSurface` owns that.
struct CollectionRowFrameReporter: NSViewRepresentable {
    var collectionID: UUID
    var session: ItemDragSessionController

    func makeNSView(context: Context) -> CollectionRowFrameNSView {
        let view = CollectionRowFrameNSView()
        apply(to: view)
        return view
    }

    func updateNSView(_ nsView: CollectionRowFrameNSView, context: Context) {
        apply(to: nsView)
    }

    static func dismantleNSView(_ nsView: CollectionRowFrameNSView, coordinator: ()) {
        nsView.session?.unregisterCollectionRow(nsView, for: nsView.collectionID)
    }

    private func apply(to view: CollectionRowFrameNSView) {
        if view.collectionID != collectionID {
            view.session?.unregisterCollectionRow(view, for: view.collectionID)
        }
        view.collectionID = collectionID
        view.session = session
        view.registerIfInWindow()
    }
}

final class CollectionRowFrameNSView: NSView {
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
            session?.unregisterCollectionRow(self, for: collectionID)
        } else {
            registerIfInWindow()
        }
    }

    fileprivate func registerIfInWindow() {
        guard window != nil else { return }
        session?.registerCollectionRow(self, for: collectionID)
    }
}
