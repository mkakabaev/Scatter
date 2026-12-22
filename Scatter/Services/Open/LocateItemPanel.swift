import AppKit
import UniformTypeIdentifiers

/// Open panel for re-linking a missing tile (Locate…). Kind-matched so a file tile never becomes a folder.
@MainActor
enum LocateItemPanel {
    /// Returns the chosen target, or `nil` if cancelled.
    static func run(for item: LauncherItem) -> URL? {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        switch item.kind {
        case .app:
            panel.canChooseFiles = true
            panel.canChooseDirectories = false
            panel.allowedContentTypes = [.application]
        case .folder:
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
        case .file, .url:
            panel.canChooseFiles = true
            panel.canChooseDirectories = false
        }
        panel.prompt = "Locate"
        panel.message = "Locate “\(item.displayName)”"
        panel.directoryURL = nearestExistingParent(of: item)

        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return url
    }

    /// Closest still-existing ancestor of the last known path (falls back to Home).
    private static func nearestExistingParent(of item: LauncherItem) -> URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        guard let stored = item.urlString else { return home }
        var url = stored.hasPrefix("/") ? URL(fileURLWithPath: stored) : (URL(string: stored) ?? home)
        guard url.isFileURL else { return home }
        while url.path != "/" {
            url = url.deletingLastPathComponent()
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue {
                return url
            }
        }
        return home
    }
}
