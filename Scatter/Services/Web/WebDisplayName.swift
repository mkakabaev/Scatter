import Foundation

/// HTTP(S) URL labels for launcher items — usable page titles + host / path fallback.
/// Expects already-decoded text; lossy-decode markers are handled at the decode boundary.
enum WebDisplayName {
    /// Nil when empty or whitespace-only. Control characters dropped; capped like HTML titles.
    static func usableTitle(_ title: String?) -> String? {
        guard let title else { return nil }
        let stripped = String(title.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })
        let collapsed = stripped.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        guard !collapsed.isEmpty else { return nil }
        guard collapsed.count > WebHTML.maxTitleLength else { return collapsed }
        return String(collapsed.prefix(WebHTML.maxTitleLength)).trimmingCharacters(in: .whitespaces)
    }

    static func of(title: String?, url: URL) -> String {
        let fallback = WebTitleRewrite.pathLabel(for: url) ?? url.host ?? url.absoluteString
        guard let title = usableTitle(title), !WebTitleRewrite.isPlaceholderTitle(title, for: url) else {
            return fallback
        }
        return WebTitleRewrite.apply(title, to: url)
    }
}

extension URL {
    var isHTTP: Bool {
        let scheme = scheme?.lowercased()
        return scheme == "http" || scheme == "https"
    }

    /// http(s) with a non-empty host — `https://` or `http: hello` would make a dead tile.
    var isHTTPWithHost: Bool {
        guard isHTTP, let host, !host.isEmpty else { return false }
        return true
    }

    /// Trims whitespace; returns nil unless the string is a valid http(s) URL with a host.
    static func httpURL(from string: String) -> URL? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), url.isHTTPWithHost else { return nil }
        return url
    }
}
