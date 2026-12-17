import AppKit

extension WindowBackgroundDragView.Host {
    func updateItemContextMenuMonitoring() {
        if itemContextMenuItems != nil {
            installItemContextMenuMonitoring()
        } else {
            tearDownItemContextMenuMonitoring()
        }
    }

    private func installItemContextMenuMonitoring() {
        guard rightMouseMonitor == nil else { return }
        rightMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: .rightMouseDown) { [weak self] event in
            guard let self else { return event }
            // Tiles sit above this NSView, so `menu(for:)` is not asked for item hits. Consume the
            // event and pop an AppKit menu so browser rows can use `NSMenuItem.image` / bold titles.
            guard let itemID = self.itemIDAtEvent(event),
                  let builder = self.itemContextMenuItems else {
                return event
            }
            let items = builder(itemID)
            guard !items.isEmpty else { return event }

            let point = self.convert(event.locationInWindow, from: nil)
            self.lastMenuPoint = point
            self.menuHandlers.removeAll(keepingCapacity: true)
            let menu = self.buildMenu(from: items, point: point)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                NSMenu.popUpContextMenu(menu, with: event, for: self)
            }
            return nil
        }
    }

    private func itemIDAtEvent(_ event: NSEvent) -> UUID? {
        guard let window, event.window === window else { return nil }
        return itemID(at: convert(event.locationInWindow, from: nil))
    }

    /// Hit-test in this view’s flipped coordinates. Blocked chrome (e.g. palette) wins over tiles.
    func itemID(at point: CGPoint) -> UUID? {
        guard bounds.contains(point) else { return nil }
        // The monitor sees every right-click in the window, including ones on a control that
        // covers a tile. Those belong to the control, not to the tile underneath.
        guard !itemContextMenuBlockedRects.contains(where: { $0.contains(point) }) else { return nil }
        return itemFrames.last(where: { $0.frame.contains(point) })?.id
    }

    nonisolated private func tearDownItemContextMenuMonitoring() {
        if let rightMouseMonitor {
            NSEvent.removeMonitor(rightMouseMonitor)
        }
        rightMouseMonitor = nil
    }

    // MARK: - Context menu

    override func menu(for event: NSEvent) -> NSMenu? {
        guard !contextMenuItems.isEmpty else { return nil }
        lastMenuPoint = convert(event.locationInWindow, from: nil)
        // Item menus are owned by the right-mouse monitor (`itemContextMenuItems`).
        if itemFrames.contains(where: { $0.frame.contains(lastMenuPoint) }) {
            return nil
        }
        if itemContextMenuBlockedRects.contains(where: { $0.contains(lastMenuPoint) }) {
            return nil
        }
        menuHandlers.removeAll(keepingCapacity: true)
        onContextMenuOpen?()
        return buildMenu(from: contextMenuItems, point: lastMenuPoint)
    }

    private func buildMenu(
        from items: [WindowBackgroundDragView.MenuItem],
        point: CGPoint
    ) -> NSMenu {
        let menu = NSMenu()
        // Without this, AppKit re-enables items that have a valid target/action.
        menu.autoenablesItems = false
        for item in items {
            if item.isSeparator {
                menu.addItem(.separator())
                continue
            }
            if let children = item.children {
                let mi = NSMenuItem(title: item.title, action: nil, keyEquivalent: "")
                mi.submenu = buildMenu(from: children, point: point)
                // Disable the parent when every leaf under it is disabled.
                mi.isEnabled = hasEnabledLeaf(in: children, point: point)
                menu.addItem(mi)
                continue
            }
            let enabled = item.isEnabled?(point) ?? true
            let handler = ContextMenuHandler(point: point, isEnabled: enabled, run: item.action)
            menuHandlers.append(handler)
            let mi = NSMenuItem(
                title: item.title,
                action: #selector(ContextMenuHandler.invoke(_:)),
                keyEquivalent: item.keyEquivalent
            )
            mi.target = handler
            mi.isEnabled = enabled
            mi.state = item.isOn ? .on : .off
            if item.isBold {
                let size = NSFont.menuFont(ofSize: 0).pointSize
                mi.attributedTitle = NSAttributedString(
                    string: item.title,
                    attributes: [.font: NSFont.boldSystemFont(ofSize: size)]
                )
            }
            if let image = item.image {
                mi.image = image
                Self.forceMenuImageVisible(mi)
            }
            menu.addItem(mi)
        }
        return menu
    }

    /// macOS 26+ may hide menu images unless visibility is forced (SwiftUI Label never reaches here).
    private static func forceMenuImageVisible(_ item: NSMenuItem) {
        let key = "preferredImageVisibility"
        guard item.responds(to: NSSelectorFromString("setPreferredImageVisibility:")) else { return }
        // `NSImageVisibility.visible` / UIKit equivalent raw value is 1.
        item.setValue(1, forKey: key)
    }

    private func hasEnabledLeaf(
        in items: [WindowBackgroundDragView.MenuItem],
        point: CGPoint
    ) -> Bool {
        for item in items {
            if item.isSeparator { continue }
            if let children = item.children {
                if hasEnabledLeaf(in: children, point: point) { return true }
                continue
            }
            if item.isEnabled?(point) ?? true { return true }
        }
        return false
    }
}

/// Leaf context-menu action target. Kept alive by `WindowBackgroundDragView.Host.menuHandlers`.
final class ContextMenuHandler: NSObject {
    private let point: CGPoint
    private let isEnabled: Bool
    private let run: (CGPoint) -> Void

    init(point: CGPoint, isEnabled: Bool, run: @escaping (CGPoint) -> Void) {
        self.point = point
        self.isEnabled = isEnabled
        self.run = run
    }

    @objc fileprivate func invoke(_ sender: Any?) {
        guard isEnabled else { return }
        run(point)
    }
}
