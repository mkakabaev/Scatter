import AppKit
import SwiftUI

/// Publishes the name-list viewport in AppKit screen coordinates for wheel routing.
struct NameListViewportReporter: NSViewRepresentable {
    var onFrame: (CGRect?) -> Void

    func makeNSView(context: Context) -> NameListViewportNSView {
        let view = NameListViewportNSView()
        view.onFrame = onFrame
        return view
    }

    func updateNSView(_ nsView: NameListViewportNSView, context: Context) {
        nsView.onFrame = onFrame
        nsView.publishFrame()
    }

    static func dismantleNSView(_ nsView: NameListViewportNSView, coordinator: ()) {
        nsView.onFrame?(nil)
    }
}

final class NameListViewportNSView: NSView {
    var onFrame: ((CGRect?) -> Void)?

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        publishFrame()
    }

    override func layout() {
        super.layout()
        publishFrame()
    }

    func publishFrame() {
        guard let window else {
            onFrame?(nil)
            return
        }
        onFrame?(window.convertToScreen(convert(bounds, to: nil)))
    }
}
