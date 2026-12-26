import AppKit
import Carbon.HIToolbox

extension WindowBackgroundDragView.Host {
    /// Empty-canvas drag: select every tile the box touches, live. A press without movement is a
    /// click (`onClick`), or `onDoubleClick` when that mouse-up is a double-click. Escape ends
    /// the box and puts back the selection from before it.
    func trackMarquee(event: NSEvent, handling: WindowBackgroundDragView.MarqueeHandling) {
        guard let window else { return }
        let start = convert(event.locationInWindow, from: nil)
        let original = handling.selection()
        var isBoxing = false
        var deferredKeys: [NSEvent] = []

        window.trackEvents(
            matching: [.leftMouseDragged, .leftMouseUp, .keyDown],
            timeout: NSEvent.foreverDuration,
            mode: .eventTracking
        ) { tracked, stop in
            guard let tracked else { return }
            switch tracked.type {
            case .keyDown:
                guard tracked.keyCode == UInt16(kVK_Escape) else {
                    deferredKeys.append(tracked)
                    return
                }
                if isBoxing {
                    handling.showBox(nil)
                    handling.setSelection(original)
                }
                stop.pointee = true
            case .leftMouseUp:
                if isBoxing {
                    handling.showBox(nil)
                } else {
                    let isDoubleClick = tracked.clickCount == 2
                    DispatchQueue.main.async {
                        if isDoubleClick, let onDoubleClick = self.onDoubleClick {
                            onDoubleClick()
                        } else {
                            self.onClick?()
                        }
                    }
                }
                stop.pointee = true
            default:
                // Clamp so the box never reaches tiles clipped off the canvas edge.
                let raw = self.convert(tracked.locationInWindow, from: nil)
                let point = CGPoint(
                    x: min(max(raw.x, self.bounds.minX), self.bounds.maxX),
                    y: min(max(raw.y, self.bounds.minY), self.bounds.maxY)
                )
                if !isBoxing {
                    guard hypot(point.x - start.x, point.y - start.y) >= self.dragThreshold else { return }
                    isBoxing = true
                }
                let box = CGRect(
                    x: min(start.x, point.x),
                    y: min(start.y, point.y),
                    width: abs(point.x - start.x),
                    height: abs(point.y - start.y)
                )
                handling.showBox(box)
                handling.setSelection(Set(self.itemFrames.filter { Self.touches(box, $0.frame) }.map(\.id)))
            }
        }
        for key in deferredKeys {
            NSApp.postEvent(key, atStart: false)
        }
    }

    /// Closed-edge overlap: a box with zero width or height still touches the tiles it crosses
    /// (`CGRect.intersects` treats such a rect as empty).
    private static func touches(_ box: CGRect, _ frame: CGRect) -> Bool {
        box.minX <= frame.maxX && box.maxX >= frame.minX
            && box.minY <= frame.maxY && box.maxY >= frame.minY
    }
}
