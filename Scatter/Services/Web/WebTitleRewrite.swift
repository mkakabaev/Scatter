import Foundation

/// Site-specific title rewrites for URL tiles.
enum WebTitleRewrite {
    /// Path fallback when the tile has no usable title (`$1`, `$1/$2`, …).
    private struct PathRule {
        var hosts: Set<String>
        var path: String
        var fallback: String
        /// First path segments that are site pages, not a profile / repo owner.
        var skipFirstPathSegments: Set<String>
    }

    /// GitHub profile (`/{login}`) and repository home (`/{owner}/{repo}`).
    private static let pathRules: [PathRule] = [
        PathRule(
            hosts: ["github.com"],
            path: #"^/([^/]+)/?$"#,
            fallback: "$1",
            skipFirstPathSegments: githubReservedFirstSegments
        ),
        PathRule(
            hosts: ["github.com"],
            path: #"^/([^/]+)/([^/]+)/?$"#,
            fallback: "$1/$2",
            skipFirstPathSegments: githubReservedFirstSegments
        ),
    ]

    private static let githubTitleHosts: Set<String> = ["github.com", "gist.github.com"]
    private static let githubTitleSuffix = " · GitHub"
    private static let githubTitlePrefix = "GitHub - "
    private static let githubProfilePath = #"^/([^/]+)/?$"#

    /// Login or `owner/repo` from the first matching path rule. Nil when no rule matches.
    static func pathLabel(for url: URL) -> String? {
        guard let matched = matchingPathRule(for: url) else { return nil }
        let label = matched.pathRegex
            .replacementString(
                for: matched.pathMatch,
                in: matched.path,
                offset: 0,
                template: matched.rule.fallback
            )
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return label.isEmpty ? nil : label
    }

    /// True when `title` is the URL, host, or host/path rather than a page name.
    static func isPlaceholderTitle(_ title: String, for url: URL) -> Bool {
        if title == url.absoluteString { return true }
        guard pathLabel(for: url) != nil, let host = url.host, !host.isEmpty else { return false }
        if title.caseInsensitiveCompare(host) == .orderedSame { return true }
        let bareHost = normalizedHost(host) ?? host
        if title.caseInsensitiveCompare(bareHost) == .orderedSame { return true }
        let path = url.path.hasSuffix("/") && url.path.count > 1 ? String(url.path.dropLast()) : url.path
        for candidateHost in [host, bareHost, "www.\(bareHost)"] {
            let hostPath = path.isEmpty || path == "/" ? candidateHost : candidateHost + path
            if title.caseInsensitiveCompare(hostPath) == .orderedSame { return true }
            if let scheme = url.scheme,
               title.caseInsensitiveCompare("\(scheme)://\(hostPath)") == .orderedSame {
                return true
            }
        }
        return false
    }

    static func apply(_ title: String, to url: URL) -> String {
        guard let host = normalizedHost(url.host), githubTitleHosts.contains(host) else { return title }
        var rewritten = stripGitHubChrome(title)
        if isGitHubProfile(url) {
            rewritten = stripParenthetical(rewritten)
        }
        return rewritten.isEmpty ? title : rewritten
    }

    /// Drop trailing ` · GitHub` (repeat for doubled suffixes) and a leading `GitHub - `.
    private static func stripGitHubChrome(_ title: String) -> String {
        var result = title.trimmingCharacters(in: .whitespacesAndNewlines)
        while result.hasSuffix(githubTitleSuffix) {
            result = String(result.dropLast(githubTitleSuffix.count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if result.hasPrefix(githubTitlePrefix) {
            result = String(result.dropFirst(githubTitlePrefix.count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return result
    }

    /// `login (Display Name)` → `login`. Leaves titles without a parenthetical unchanged.
    private static func stripParenthetical(_ title: String) -> String {
        guard let regex = compile(#"\s+\([^)]*\)"#) else { return title }
        let ns = title as NSString
        let stripped = regex.stringByReplacingMatches(
            in: title,
            range: NSRange(location: 0, length: ns.length),
            withTemplate: ""
        )
        .trimmingCharacters(in: .whitespacesAndNewlines)
        return stripped.isEmpty ? title : stripped
    }

    private static func isGitHubProfile(_ url: URL) -> Bool {
        guard normalizedHost(url.host) == "github.com" else { return false }
        let path = url.path.isEmpty ? "/" : url.path
        guard let regex = compile(githubProfilePath), firstMatch(regex, in: path) != nil else {
            return false
        }
        let first = path.split(separator: "/").first.map { String($0).lowercased() }
        guard let first, !githubReservedFirstSegments.contains(first) else { return false }
        return true
    }

    /// Top-level GitHub paths that are site pages, not a user or org login.
    private static let githubReservedFirstSegments: Set<String> = [
        "about", "account", "apps", "collections", "contact", "copilot", "customer-stories",
        "dashboard", "enterprise", "events", "explore", "features", "gist", "git-guides",
        "home", "issues", "join", "login", "logout", "marketplace", "new", "notifications",
        "organizations", "orgs", "pricing", "pulls", "search", "security", "sessions",
        "settings", "signup", "site", "sponsors", "stars", "topics", "trending", "users",
    ]

    private struct MatchedPathRule {
        var rule: PathRule
        var path: String
        var pathRegex: NSRegularExpression
        var pathMatch: NSTextCheckingResult
    }

    private static func matchingPathRule(for url: URL) -> MatchedPathRule? {
        guard let host = normalizedHost(url.host) else { return nil }
        let path = url.path.isEmpty ? "/" : url.path
        let firstSegment = path.split(separator: "/").first.map { String($0).lowercased() }
        for rule in pathRules {
            guard rule.hosts.contains(host),
                  firstSegment.map({ !rule.skipFirstPathSegments.contains($0) }) ?? true,
                  let pathRegex = compile(rule.path),
                  let pathMatch = firstMatch(pathRegex, in: path)
            else { continue }
            return MatchedPathRule(rule: rule, path: path, pathRegex: pathRegex, pathMatch: pathMatch)
        }
        return nil
    }

    private static func normalizedHost(_ host: String?) -> String? {
        guard var host = host?.lowercased(), !host.isEmpty else { return nil }
        if host.hasPrefix("www.") {
            host.removeFirst(4)
        }
        return host
    }

    private static func compile(_ pattern: String) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: pattern)
    }

    private static func firstMatch(_ regex: NSRegularExpression, in string: String) -> NSTextCheckingResult? {
        let ns = string as NSString
        return regex.firstMatch(in: string, range: NSRange(location: 0, length: ns.length))
    }
}
