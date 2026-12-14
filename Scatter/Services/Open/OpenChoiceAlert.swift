import AppKit

/// Drop / paste Open With chooser. Uses `NSAlert` so every editor + Cancel stay visible —
/// SwiftUI `.alert` on macOS truncates long button stacks (VS Code / Cancel were dropped).
///
/// Prefer a **sheet** on the launcher window so the alert tracks that display and skips the
/// `runModal()` activation dance (wrong screen + noticeable show/dismiss lag for `.accessory` apps).
@MainActor
enum OpenChoiceAlert {
    enum Choice {
        /// Open With unset — follow live LS/Finder default.
        case systemDefault
        /// Assign this editor (including the current type default as a snapshot).
        case app(CodeWorkspaceAppLocator.App)
        case cancel
    }

    /// Presents as a sheet on `window` when possible; falls back to an app-modal alert.
    /// `icon` replaces the default app icon (used for a single dropped file/folder).
    /// `itemDefaultURL` is the LS/Finder handler for the dropped item(s) — that app gets
    /// `(default)` in the button list (not the global `*.code-workspace` type default).
    static func run(
        title: String,
        apps: [CodeWorkspaceAppLocator.App],
        itemDefaultURL: URL? = nil,
        icon: NSImage? = nil,
        sheetOn window: NSWindow?
    ) async -> Choice {
        let ordered = orderedApps(apps, itemDefaultURL: itemDefaultURL)
        let alert = makeAlert(
            title: title,
            apps: ordered,
            itemDefaultURL: itemDefaultURL,
            icon: icon
        )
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
        return choice(for: response, apps: ordered)
    }

    /// File/Finder default first, then A–Z (ignores `*.code-workspace` type-default ordering).
    private static func orderedApps(
        _ apps: [CodeWorkspaceAppLocator.App],
        itemDefaultURL: URL?
    ) -> [CodeWorkspaceAppLocator.App] {
        apps.sorted { a, b in
            let aDef = itemDefaultURL.map { $0 == a.url } ?? false
            let bDef = itemDefaultURL.map { $0 == b.url } ?? false
            if aDef != bDef { return aDef }
            return a.displayName.localizedCaseInsensitiveCompare(b.displayName) == .orderedAscending
        }
    }

    private static func makeAlert(
        title: String,
        apps: [CodeWorkspaceAppLocator.App],
        itemDefaultURL: URL?,
        icon: NSImage?
    ) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = "Choose how this item opens by default."
        alert.alertStyle = .informational
        if let icon {
            alert.icon = icon
        }
        alert.addButton(withTitle: "Default")
        for app in apps {
            let isItemDefault = itemDefaultURL.map { $0 == app.url } ?? false
            let label = isItemDefault ? "\(app.displayName) (default)" : app.displayName
            alert.addButton(withTitle: label)
        }
        let cancel = alert.addButton(withTitle: "Cancel")
        cancel.keyEquivalent = "\u{1b}"
        return alert
    }

    private static func choice(
        for response: NSApplication.ModalResponse,
        apps: [CodeWorkspaceAppLocator.App]
    ) -> Choice {
        let first = NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        let index = response.rawValue - first
        if index == 0 {
            return .systemDefault
        }
        if index >= 1, index <= apps.count {
            return .app(apps[index - 1])
        }
        return .cancel
    }
}
