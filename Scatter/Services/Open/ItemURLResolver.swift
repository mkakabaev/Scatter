import Foundation

/// Resolve a launcher item’s target URL from stored bookmark / `urlString` (launch-only; no security scope).
enum ItemURLResolver {
    struct Resolution {
        var url: URL
        /// When the item bookmark was stale, fresh `.minimalBookmark` bytes to persist.
        var refreshedBookmarkData: Data? = nil
    }

    /// On-disk availability of a file / folder / app target. URL items are always `.available`.
    enum TargetStatus: Equatable {
        case available
        /// Bookmark followed the target into a Trash folder (still on disk until emptied).
        case trashed
        /// Nothing resolves to an existing path.
        case missing
    }

    static func resolve(_ item: LauncherItem) -> URL? {
        resolveDetailed(item)?.url
    }

    /// `resolved` is `resolve(item)` (callers usually already have it).
    static func status(of item: LauncherItem, resolved: URL?) -> TargetStatus {
        guard item.kind != .url else { return .available }
        guard let resolved, FileManager.default.fileExists(atPath: resolved.path) else { return .missing }
        return isInTrash(resolved) ? .trashed : .available
    }

    /// Home `~/.Trash` or a volume's `.Trashes` (path check only — no Trash directory access).
    static func isInTrash(_ url: URL) -> Bool {
        url.standardizedFileURL.pathComponents.contains { $0 == ".Trash" || $0 == ".Trashes" }
    }

    /// Prefer bookmark when its target still exists (tracks moves; avoids a replaced file at the
    /// old `urlString` path). If the bookmark path is missing, fall back to an on-disk `urlString`.
    /// HTTP(S) tiles use `urlString` only. Returns refreshed bookmark bytes when the bookmark was
    /// stale and that path still exists.
    static func resolveDetailed(_ item: LauncherItem) -> Resolution? {
        if let urlString = item.urlString,
           let url = URL(string: urlString),
           url.isHTTPWithHost {
            return Resolution(url: url)
        }

        let bookmarkResolution: Resolution? = {
            guard let bookmarkData = item.bookmarkData,
                  let resolved = MinimalBookmark.resolve(bookmarkData) else { return nil }
            return Resolution(url: resolved.url, refreshedBookmarkData: resolved.refreshedData)
        }()

        if let bookmarkResolution,
           FileManager.default.fileExists(atPath: bookmarkResolution.url.path) {
            return bookmarkResolution
        }

        if let fromURLString = fileURLResolution(from: item.urlString) {
            return fromURLString
        }

        // Bookmark resolved to a missing path and urlString was absent or also missing.
        // (If resolve itself failed after delete, this is nil — same as no bookmark.)
        return bookmarkResolution
    }

    /// Stored file path / `file://` string, whether or not the target still exists.
    /// Remove uses this so a managed `urlString` is recycled even when the bookmark followed Trash.
    static func storedFileURL(from urlString: String?) -> URL? {
        guard let urlString else { return nil }
        if urlString.hasPrefix("/") {
            return URL(fileURLWithPath: urlString)
        }
        guard let url = URL(string: urlString), url.isFileURL else { return nil }
        return url
    }

    /// On-disk file URL from a stored path / `file://` string when the target exists.
    private static func fileURLResolution(from urlString: String?) -> Resolution? {
        guard let urlString else { return nil }
        if urlString.hasPrefix("/"), FileManager.default.fileExists(atPath: urlString) {
            return Resolution(url: URL(fileURLWithPath: urlString))
        }
        if let url = URL(string: urlString),
           url.isFileURL,
           FileManager.default.fileExists(atPath: url.path) {
            return Resolution(url: url)
        }
        return nil
    }

    static func isCodeWorkspace(_ item: LauncherItem) -> Bool {
        guard item.kind == .file else { return false }
        return isCodeWorkspace(item, resolvedTarget: resolve(item))
    }

    /// Same as `isCodeWorkspace(_:)` when the caller already resolved `item` (avoids a second bookmark resolve).
    static func isCodeWorkspace(_ item: LauncherItem, resolvedTarget: URL?) -> Bool {
        guard item.kind == .file, let ext = pathExtension(of: item, resolvedTarget: resolvedTarget) else { return false }
        return FileExtension.codeWorkspace.matches(ext)
    }

    private static func pathExtension(of item: LauncherItem, resolvedTarget: URL?) -> String? {
        if let url = resolvedTarget {
            return url.pathExtension
        }
        guard let urlString = item.urlString else { return nil }
        if let url = URL(string: urlString) {
            return url.pathExtension
        }
        if urlString.hasPrefix("/") {
            return (urlString as NSString).pathExtension
        }
        return nil
    }
}
