import AppKit
import UniformTypeIdentifiers

@MainActor
enum BrowserLocator {
    struct Browser: Equatable {
        var url: URL
        var displayName: String
        var isDefault: Bool
    }

    /// Short TTL so URL-drop / Open With paths do not rescan Launch Services every pointer move.
    private static let cacheTTL: TimeInterval = 30
    private static var cachedBrowsers: (value: [Browser], fetchedAt: Date)?

    /// Apps that handle both `https:` and HTML — a practical installed-browser list.
    /// System default first, then A–Z by display name. URLs are standardized.
    static var installedBrowsers: [Browser] {
        if let cached = cachedBrowsers,
           Date().timeIntervalSince(cached.fetchedAt) < cacheTTL {
            return cached.value
        }
        let value = scanInstalledBrowsers()
        cachedBrowsers = (value, Date())
        return value
    }

    private static func scanInstalledBrowsers() -> [Browser] {
        guard let httpsURL = URL(string: "https:") else { return [] }
        let https = Set(NSWorkspace.shared.urlsForApplications(toOpen: httpsURL))
        let html = Set(NSWorkspace.shared.urlsForApplications(toOpen: .html))
        let defaultURL = NSWorkspace.shared.urlForApplication(toOpen: httpsURL)?.standardizedFileURL
        return https.intersection(html).map { app in
            let url = app.standardizedFileURL
            return Browser(
                url: url,
                displayName: FileDisplayName.of(url),
                isDefault: url == defaultURL
            )
        }
        .sorted { a, b in
            if a.isDefault != b.isDefault { return a.isDefault }
            return a.displayName.localizedCaseInsensitiveCompare(b.displayName) == .orderedAscending
        }
    }

    /// Frontmost app when it is an installed browser and **not** the system https default.
    /// Used for URL **drag** ingest: Scatter is nonactivating, so the source browser usually stays frontmost.
    /// Returns nil for the default browser (system handler is enough) or a non-browser frontmost app.
    static var nonDefaultFrontmostBrowser: Browser? {
        guard let frontURL = NSWorkspace.shared.frontmostApplication?.bundleURL?.standardizedFileURL else {
            return nil
        }
        return installedBrowsers.first { !$0.isDefault && $0.url == frontURL }
    }

    /// Safari when installed and **not** the system https default.
    /// Used for ⌘V when the pasteboard also has `com.apple.linkpresentation.metadata`.
    static var nonDefaultSafari: Browser? {
        installedBrowsers.first {
            !$0.isDefault && Bundle(url: $0.url)?.bundleIdentifier == "com.apple.Safari"
        }
    }
}
