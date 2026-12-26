import AppKit

extension WindowBackgroundDragView.Host {
    func trackWindowDrag(event: NSEvent) {
        guard let window = window as? LauncherWindow else { return }
        window.trackUserMove(with: event) {
            DispatchQueue.main.async { self.onClick?() }
        }
    }
}
