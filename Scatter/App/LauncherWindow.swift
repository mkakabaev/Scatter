import AppKit
import QuickLookUI

/// Nonactivating launcher panel: can be key (type-to-search) without stealing the menu bar.
/// Swallows Esc / unhandled keys without AppKit’s alert beep.
final class LauncherWindow: NSPanel {
    var onCancel: (() -> Void)?

    override var canBecomeKey: Bool { true }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onCancel?()
            return
        }
        // Do not call super — NSWindow.keyDown beeps for keys the first responder ignores.
    }

    // Quick Look walks the key window’s responder chain when the panel opens.
    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool {
        QuickLookPreview.shared.isSessionActive
    }

    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        QuickLookPreview.shared.attach(to: panel)
    }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        QuickLookPreview.shared.detach(from: panel)
    }
}

extension LauncherWindow {
    /// The sole launcher panel (AppDelegate creates one). Still found while ordered out.
    static var shared: LauncherWindow? {
        NSApp.windows.first { $0 is LauncherWindow } as? LauncherWindow
    }

    /// `shared` only while ordered in — nil when hidden (use for hit-testing / presenting UI).
    static var visible: LauncherWindow? {
        shared.flatMap { $0.isVisible ? $0 : nil }
    }

    /// True when the launcher panel is the key window (not Settings / About / QL).
    static var isKey: Bool {
        NSApp.keyWindow is LauncherWindow
    }
}
