import AppKit

extension WindowBackgroundDragView {
    /// Tile under the mouse in the visible launcher window, if any (same hit rules as item context menus).
    static func itemIDUnderMouse() -> UUID? {
        guard let window = LauncherWindow.visible,
              let canvas = Host.canvasItemHitTarget(in: window.contentView) else {
            return nil
        }
        let windowPoint = window.convertPoint(fromScreen: NSEvent.mouseLocation)
        let local = canvas.convert(windowPoint, from: nil)
        return canvas.itemID(at: local)
    }

    /// Pointer location in the canvas drop view when it sits over that view; else nil (sidebar / outside).
    /// Uses only a visible launcher — never `keyWindow`, which may be Settings.
    static func canvasPointUnderMouse() -> CGPoint? {
        guard let window = LauncherWindow.visible,
              let canvas = Host.canvasDropTarget(in: window.contentView) else {
            return nil
        }
        let windowPoint = window.convertPoint(fromScreen: NSEvent.mouseLocation)
        let local = canvas.convert(windowPoint, from: nil)
        guard canvas.bounds.contains(local) else { return nil }
        return local
    }

    /// Convert a point in canvas drop-view coordinates to AppKit screen coordinates.
    static func convertCanvasPointToScreen(_ point: CGPoint) -> CGPoint? {
        guard let window = LauncherWindow.visible,
              let canvas = Host.canvasDropTarget(in: window.contentView) else {
            return nil
        }
        let inWindow = canvas.convert(point, to: nil)
        return window.convertPoint(toScreen: inWindow)
    }

    /// Convert an AppKit screen point into canvas drop-view coordinates.
    static func convertScreenPointToCanvas(_ screenPoint: CGPoint) -> CGPoint? {
        guard let window = LauncherWindow.visible,
              let canvas = Host.canvasDropTarget(in: window.contentView) else {
            return nil
        }
        let windowPoint = window.convertPoint(fromScreen: screenPoint)
        return canvas.convert(windowPoint, from: nil)
    }

    /// Walk every launcher window’s canvas drop view and delete deferred paste/webloc temps.
    static func flushAllDragTempsForTerminate() {
        for window in NSApp.windows {
            Host.canvasDropTarget(in: window.contentView)?.flushDragTempsForTerminate()
        }
    }
}
