import Foundation

/// Resolve a launcher item’s target URL from stored bookmark / `urlString` (launch-only; no security scope).
enum ItemURLResolver {
    struct Resolution {
        var url: URL
        /// When the item bookmark was stale, fresh `.minimalBookmark` bytes to persist.
        var refreshedBookmarkData: Data? = nil
    }

    static func resolve(_ item: LauncherItem) -> URL? {
        resolveDetailed(item)?.url
    }

    /// Prefer bookmark when present (tracks moves; avoids a replaced file at the old `urlString` path).
    /// Fall back to on-disk `urlString`. HTTP(S) tiles use `urlString` only.
    /// Returns refreshed bookmark bytes when the bookmark was stale.
    static func resolveDetailed(_ item: LauncherItem) -> Resolution? {
        if let urlString = item.urlString,
           let url = URL(string: urlString),
           url.isHTTP {
            return Resolution(url: url)
        }

        if let bookmarkData = item.bookmarkData,
           let resolved = MinimalBookmark.resolve(bookmarkData) {
            return Resolution(url: resolved.url, refreshedBookmarkData: resolved.refreshedData)
        }

        if let urlString = item.urlString {
            if urlString.hasPrefix("/"), FileManager.default.fileExists(atPath: urlString) {
                return Resolution(url: URL(fileURLWithPath: urlString))
            }
            if let url = URL(string: urlString),
               url.isFileURL,
               FileManager.default.fileExists(atPath: url.path) {
                return Resolution(url: url)
            }
        }
        return nil
    }

    static func isCodeWorkspace(_ item: LauncherItem) -> Bool {
        if let url = resolve(item) {
            return url.pathExtension.lowercased() == "code-workspace"
        }
        if let urlString = item.urlString, let url = URL(string: urlString) {
            return url.pathExtension.lowercased() == "code-workspace"
        }
        if let urlString = item.urlString, urlString.hasPrefix("/") {
            return (urlString as NSString).pathExtension.lowercased() == "code-workspace"
        }
        return false
    }
}
