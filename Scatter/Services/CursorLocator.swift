import AppKit

enum CursorLocator {
    private static let defaultAppURL = URL(fileURLWithPath: "/Applications/Cursor.app")
    private static let bundleIdentifiers = [
        "com.todesktop.230313mzl4w4u92",
        "com.cursor.Cursor",
    ]

    static var bundleIdentifier: String? {
        for bid in bundleIdentifiers {
            if NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) != nil {
                return bid
            }
        }
        if FileManager.default.fileExists(atPath: defaultAppURL.path) {
            return Bundle(url: defaultAppURL)?.bundleIdentifier ?? bundleIdentifiers[0]
        }
        return nil
    }

    static var applicationURL: URL? {
        if let bid = bundleIdentifier,
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) {
            return url
        }
        return FileManager.default.fileExists(atPath: defaultAppURL.path) ? defaultAppURL : nil
    }

    /// Whether `url` is a Cursor.app install (known bundle IDs, else path match to `applicationURL`).
    static func matchesApplication(at url: URL) -> Bool {
        if let bid = Bundle(url: url)?.bundleIdentifier {
            return bundleIdentifiers.contains(bid)
        }
        guard let cursor = applicationURL else { return false }
        return url.resolvingSymlinksInPath().standardizedFileURL
            == cursor.resolvingSymlinksInPath().standardizedFileURL
    }
}
