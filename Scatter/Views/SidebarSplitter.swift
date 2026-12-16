import AppKit
import SwiftUI

/// Drag hit target between the collection panel and the canvas.
/// Tracking uses AppKit so live width updates do not cancel the drag.
/// Draws only a hairline; ink follows sidebar chrome composited over the window fill.
struct SidebarSplitter: NSViewRepresentable {
    /// Sidebar chrome composited over the window fill (drives divider ink).
    var edgeSurface: NSColor
    var width: CGFloat
    var containerWidth: CGFloat
    var onChange: (Double) -> Void
    var onEnd: (Double) -> Void

    func makeNSView(context: Context) -> SidebarSplitterView {
        SidebarSplitterView()
    }

    func updateNSView(_ view: SidebarSplitterView, context: Context) {
        view.edgeSurface = edgeSurface
        view.currentWidth = width
        view.containerWidth = containerWidth
        view.onChange = onChange
        view.onEnd = onEnd
        view.needsDisplay = true
    }
}

final class SidebarSplitterView: NSView {
    var edgeSurface: NSColor = .black
    var currentWidth: CGFloat = WindowMetrics.defaultSidebarWidth
    var containerWidth: CGFloat = 900
    var onChange: ((Double) -> Void)?
    var onEnd: ((Double) -> Void)?

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .resizeLeftRight)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.setFill()
        bounds.fill()
        edgeSurface.surfaceDividerNSColor.setFill()
        let lineWidth: CGFloat = 0.5
        NSRect(x: 0, y: 0, width: lineWidth, height: bounds.height).fill()
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        let startX = event.locationInWindow.x
        let startWidth = currentWidth
        window.trackEvents(
            matching: [.leftMouseDragged, .leftMouseUp],
            timeout: NSEvent.foreverDuration,
            mode: .eventTracking
        ) { event, stop in
            guard let event else { return }
            let next = WindowMetrics.clampedSidebarWidth(
                Double(startWidth + (event.locationInWindow.x - startX)),
                containerWidth: Double(self.containerWidth)
            )
            if event.type == .leftMouseUp {
                self.onEnd?(next)
                stop.pointee = true
            } else {
                self.onChange?(next)
            }
        }
    }
}
