import Foundation

/// Loads favicon PNG and page title for a dropped/pasted http(s) link (one shared HTML prefix fetch).
enum WebLinkFetcher {
    /// Icon downloads tried per link before settling for the best one so far.
    private static let maxIconDownloads = 8

    struct PageAssets {
        var png: Data?
        var title: String?
    }

    /// Favicon PNG plus page title from the same HTML fetch (`<title>` / `og:title` / `twitter:title`).
    static func fetch(for pageURL: URL) async -> PageAssets {
        guard pageURL.isHTTP else { return PageAssets() }
        if Task.isCancelled { return PageAssets() }

        var title: String?
        var candidates: [URL] = []
        let policy = WebLinkHTTP.FetchPolicy(pageURL: pageURL)

        if let page = await WebLinkHTTP.fetchPrefix(from: pageURL, limit: WebLinkHTTP.htmlByteLimit, policy: policy) {
            if Task.isCancelled { return PageAssets() }
            if WebFavicon.looksLikeImage(page.data) {
                // A cut-off prefix would draw half the picture: fetch the whole body (nil over the image cap).
                let whole = page.isComplete ? page.data : await WebLinkHTTP.downloadImage(pageURL, policy: policy)
                if Task.isCancelled { return PageAssets() }
                if let whole, let rendered = await WebFavicon.renderedPNG(from: whole) {
                    // The link is the picture itself: square crop like image-file thumbnails.
                    let png = FileThumbnailGenerator.squarePNGData(fromImageData: rendered.png) ?? rendered.png
                    return PageAssets(png: png, title: nil)
                }
            }
            let html = WebHTML.decode(page.data, contentTypeCharset: page.charset)
            if let html {
                title = WebHTML.pageTitle(in: html)
            }
            candidates = await WebFavicon.iconCandidates(
                html: html,
                pageURL: pageURL,
                finalURL: page.finalURL,
                policy: policy
            )
        } else {
            candidates = await WebFavicon.iconCandidates(
                html: nil,
                pageURL: pageURL,
                finalURL: pageURL,
                policy: policy
            )
        }

        var seen = Set<String>()
        var best: WebFavicon.RenderedIcon?
        var downloads = 0
        for candidate in candidates {
            if Task.isCancelled { return PageAssets() }
            guard seen.insert(candidate.absoluteString).inserted else { continue }
            guard downloads < maxIconDownloads else { break }
            guard policy.permits(candidate) else { continue }
            downloads += 1
            guard let data = await WebLinkHTTP.downloadImage(candidate, policy: policy) else { continue }
            if Task.isCancelled { return PageAssets() }
            guard let rendered = await WebFavicon.renderedPNG(from: data) else { continue }
            if best == nil || rendered.sourceArea > best!.sourceArea {
                best = rendered
            }
            // Already fills the stored size — skip weaker leftovers.
            if let best, best.sourceSide >= IconMetrics.maxStoredPixels { break }
        }
        return PageAssets(png: best?.png, title: title)
    }
}
