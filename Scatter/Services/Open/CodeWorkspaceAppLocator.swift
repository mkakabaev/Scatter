import AppKit

/// Installed Code OSS–style editors for `*.code-workspace` (VS Code, Cursor, and forks).
///
/// Discovery: Launch Services handlers that **declare** `code-workspace` ∪ well-known bundle IDs
/// that resolve on disk. (Raw `urlsForApplications` also returns TextEdit, browsers, etc.)
/// Short TTL cache — same stance as `BrowserLocator`.
@MainActor
enum CodeWorkspaceAppLocator {
    struct App: Equatable {
        var url: URL
        var displayName: String
        var bundleIdentifier: String?
        var isDefault: Bool

    }

    /// Seed list for forks that may not appear in LS until they claim the type (or after a fresh install).
    private static let wellKnownBundleIdentifiers: [String] = [
        "com.todesktop.230313mzl4w4u92", // Cursor
        "com.microsoft.VSCode",
        "com.microsoft.VSCodeInsiders",
        "com.google.antigravity-ide",
        "com.exafunction.windsurf",
        "com.vscodium.codium",
    ]

    private static let cacheTTL: TimeInterval = 30
    private static var cachedApps: (value: [App], fetchedAt: Date)?

    /// Launch Services needs an on-disk file; a missing path returns nil even when a handler exists.
    private static func probeURL() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("scatter-probe.code-workspace")
        if !FileManager.default.fileExists(atPath: url.path) {
            try? Data("{}\n".utf8).write(to: url)
        }
        return url
    }

    /// Installed editors: default first, then A–Z. Empty when none are found.
    static var installedApplications: [App] {
        if let cached = cachedApps,
           Date().timeIntervalSince(cached.fetchedAt) < cacheTTL {
            return cached.value
        }
        let value = scanInstalledApplications()
        cachedApps = (value, Date())
        return value
    }

    /// Default `.code-workspace` Launch Services handler, if any (workspace tile icons / badge).
    static var application: App? {
        installedApplications.first(where: \.isDefault)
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

    private static func scanInstalledApplications() -> [App] {
        let probe = probeURL()
        let defaultURL = NSWorkspace.shared.urlForApplication(toOpen: probe)?.standardizedFileURL

        var byKey: [String: URL] = [:]
        for url in NSWorkspace.shared.urlsForApplications(toOpen: probe) {
            let standardized = url.standardizedFileURL
            // LS lists many apps that can open “any” file; keep only real workspace editors.
            guard declaresCodeWorkspace(at: standardized) else { continue }
            byKey[dedupeKey(for: standardized)] = standardized
        }
        for bid in wellKnownBundleIdentifiers {
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid)?
                .standardizedFileURL else { continue }
            byKey[dedupeKey(for: url)] = url
        }

        return byKey.values.map { url in
            App(
                url: url,
                displayName: FileDisplayName.of(url),
                bundleIdentifier: Bundle(url: url)?.bundleIdentifier,
                isDefault: defaultURL.map { $0 == url } ?? false
            )
        }
        .sorted { a, b in
            if a.isDefault != b.isDefault { return a.isDefault }
            return a.displayName.localizedCaseInsensitiveCompare(b.displayName) == .orderedAscending
        }
    }

    /// `true` when the app’s Info.plist claims the `code-workspace` document type.
    private static func declaresCodeWorkspace(at appURL: URL) -> Bool {
        guard let types = Bundle(url: appURL)?.infoDictionary?["CFBundleDocumentTypes"] as? [[String: Any]] else {
            return false
        }
        for type in types {
            let exts = type["CFBundleTypeExtensions"] as? [String] ?? []
            if exts.contains(where: { $0.caseInsensitiveCompare("code-workspace") == .orderedSame }) {
                return true
            }
        }
        return false
    }

    private static func dedupeKey(for url: URL) -> String {
        if let bid = Bundle(url: url)?.bundleIdentifier, !bid.isEmpty {
            return "bid:\(bid)"
        }
        return "path:\(url.resolvingSymlinksInPath().path)"
    }
}
