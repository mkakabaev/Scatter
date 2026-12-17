import AppKit

/// Confirm replacing the live library with a dropped `.scatterlib`.
@MainActor
enum SnapshotRestoreAlert {
    /// `true` when the user confirms. Sheet on `window` when visible; otherwise app-modal.
    static func confirm(sheetOn window: NSWindow?) async -> Bool {
        let alert = NSAlert()
        alert.messageText = "Restore Snapshot?"
        alert.informativeText =
            "Replace the current layout, icons, and pasted images with this snapshot? This cannot be undone."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Restore")
        alert.addButton(withTitle: "Cancel")

        let response: NSApplication.ModalResponse
        if let window, window.isVisible {
            response = await withCheckedContinuation { continuation in
                alert.beginSheetModal(for: window) { response in
                    continuation.resume(returning: response)
                }
            }
        } else {
            response = alert.runModal()
        }
        return response == .alertFirstButtonReturn
    }
}
