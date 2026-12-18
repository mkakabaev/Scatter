import SwiftUI
import AppKit

/// Local scroll-wheel monitor that steps collections.
///
/// One fire moves one collection. A cooldown (and dropping the momentum phase)
/// collapses macOS wheel acceleration and pixel-smoothing into that single step.
/// Direction is the physical wheel motion: Natural Scrolling is undone via
/// `isDirectionInvertedFromDevice`, so System Settings scroll direction does not apply.
struct CollectionWheelMonitor: NSViewRepresentable {
    /// Minimum time between collection steps. The accelerated / smoothed tail of one notch lands inside this window.
    /// `nonisolated` so the event-monitor coordinator can read it off the main actor.
    nonisolated private static let stepCooldown: TimeInterval = 0.1

    var isEnabled: (NSEvent) -> Bool
    /// `+1` next collection, `-1` previous.
    var onStep: (Int) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.install(isEnabled: isEnabled, onStep: onStep)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.isEnabled = isEnabled
        context.coordinator.onStep = onStep
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.remove()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    final class Coordinator {
        var isEnabled: ((NSEvent) -> Bool)?
        var onStep: ((Int) -> Void)?
        private var monitor: Any?

        /// Points of physical travel required before a fire. One classic notch is one line (~16pt).
        private static let stepThreshold: CGFloat = 8
        /// Line deltas are not in points. Scale so a single notch clears `stepThreshold`.
        private static let lineHeight: CGFloat = 16
        /// Quiet gap that drops a partial gesture which never reached the threshold.
        private static let gestureGap: TimeInterval = 0.12

        private var pending: CGFloat = 0
        private var lastStepUptime: TimeInterval = 0
        private var lastPendingUptime: TimeInterval = 0

        func install(isEnabled: @escaping (NSEvent) -> Bool, onStep: @escaping (Int) -> Void) {
            self.isEnabled = isEnabled
            self.onStep = onStep
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self else { return event }
                return self.handle(event)
            }
        }

        func remove() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
            }
            monitor = nil
        }

        deinit {
            remove()
        }

        private func handle(_ event: NSEvent) -> NSEvent? {
            guard isEnabled?(event) == true else {
                pending = 0
                return event
            }

            // Flick inertia and the trackpad preview must not start another step,
            // and must not fall through into the sidebar scroller.
            if event.momentumPhase.rawValue != 0
                || event.phase.contains(.mayBegin)
                || event.phase.contains(.cancelled) {
                return nil
            }

            guard let points = Self.physicalVerticalPoints(event) else {
                if event.phase.contains(.ended) { pending = 0 }
                if Self.isMostlyHorizontal(event) { return event }
                return nil
            }

            let now = ProcessInfo.processInfo.systemUptime
            if now - lastStepUptime < CollectionWheelMonitor.stepCooldown {
                pending = 0
                return nil
            }
            if now - lastPendingUptime > Self.gestureGap {
                pending = 0
            }
            lastPendingUptime = now
            pending += points
            guard abs(pending) >= Self.stepThreshold else { return nil }

            // Physical down (negative) → next. Physical up → previous.
            let step = pending < 0 ? 1 : -1
            pending = 0
            lastStepUptime = now
            onStep?(step)
            return nil
        }

        /// Device-relative vertical travel in points.
        /// Negative = physical wheel down, positive = physical wheel up.
        private static func physicalVerticalPoints(_ event: NSEvent) -> CGFloat? {
            let scale: CGFloat = event.hasPreciseScrollingDeltas ? 1 : lineHeight
            var dx = event.scrollingDeltaX
            var dy = event.scrollingDeltaY
            if dx == 0, dy == 0 {
                dx = event.deltaX
                dy = event.deltaY
            }
            dx *= scale
            dy *= scale
            if abs(dy) < 0.001 { return nil }
            if abs(dx) > abs(dy) { return nil }
            return event.isDirectionInvertedFromDevice ? dy : -dy
        }

        private static func isMostlyHorizontal(_ event: NSEvent) -> Bool {
            let scale: CGFloat = event.hasPreciseScrollingDeltas ? 1 : lineHeight
            var dx = event.scrollingDeltaX
            var dy = event.scrollingDeltaY
            if dx == 0, dy == 0 {
                dx = event.deltaX
                dy = event.deltaY
            }
            return abs(dx * scale) > abs(dy * scale)
        }
    }
}
