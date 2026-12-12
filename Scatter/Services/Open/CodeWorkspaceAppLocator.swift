import AppKit

/// Default Launch Services handler for `*.code-workspace` (VS Code, Cursor, and other Code OSS forks).
///
/// Resolves on each access (no cache) — `urlForApplication(toOpen:)` plus display name / bundle id
/// is ~0.1ms, same stance as `BrowserLocator`.
enum CodeWorkspaceAppLocator {
    struct App: Equatable {
        var url: URL
        var displayName: String
        var bundleIdentifier: String?
    }

    /// Launch Services needs an on-disk file; a missing path returns nil even when a handler exists.
    private static func probeURL() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("scatter-probe.code-workspace")
        if !FileManager.default.fileExists(atPath: url.path) {
            try? Data("{}\n".utf8).write(to: url)
        }
        return url
    }

    /// `nil` when no app claims `.code-workspace`.
    static var application: App? {
        guard let url = NSWorkspace.shared.urlForApplication(toOpen: probeURL())?.standardizedFileURL else {
            return nil
        }
        return App(
            url: url,
            displayName: FileDisplayName.of(url),
            bundleIdentifier: Bundle(url: url)?.bundleIdentifier
        )
    }

    /// Whether `url` is the current `.code-workspace` default handler.
    static func matchesApplication(at url: URL) -> Bool {
        guard let app = application else { return false }
        if let bid = Bundle(url: url)?.bundleIdentifier,
           let expected = app.bundleIdentifier {
            return bid == expected
        }
        return url.resolvingSymlinksInPath().standardizedFileURL
            == app.url.resolvingSymlinksInPath().standardizedFileURL
    }
}
