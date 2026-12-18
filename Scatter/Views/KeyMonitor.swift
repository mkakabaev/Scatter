import SwiftUI
import AppKit

/// Carbon/HIToolbox virtual key codes used by launcher key handling and Quick Look.
enum KeyCode: UInt16 {
    case `return` = 36
    case space = 49
    case delete = 51
    case escape = 53
    case keypadEnter = 76
    case leftArrow = 123
    case rightArrow = 124
    case downArrow = 125
    case upArrow = 126
}

/// Installs a single local key monitor while the view is alive.
struct KeyMonitor: NSViewRepresentable {
    var handler: (NSEvent) -> NSEvent?

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.install(handler: handler)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.handler = handler
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.remove()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    final class Coordinator {
        var handler: ((NSEvent) -> NSEvent?)?
        private var monitor: Any?

        func install(handler: @escaping (NSEvent) -> NSEvent?) {
            self.handler = handler
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
                guard let self, let handler = self.handler else { return event }
                return handler(event)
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
    }
}
