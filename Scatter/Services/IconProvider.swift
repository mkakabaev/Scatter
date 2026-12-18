import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum IconProvider {
    /// Custom PNG ImageRenderer results keyed by PNG bytes + point size + backing scale.
    /// Bounded via `NSCache` so Settings icon-size scrubbing and removed items don't grow memory unboundedly.
    @MainActor
    private static let faviconCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 256
        cache.totalCostLimit = 32 * 1024 * 1024
        return cache
    }()

    /// Main tile icon. Custom `iconPNGData` (favicon or media thumb) uses squircle inset framing
    /// plus a soft drop shadow tuned to sit beside system app icons.
    /// `*.code-workspace` uses the effective handler icon (Scatter Open With → Finder/LS
    /// per-file binding → global `.code-workspace` default) — not always the type-wide default.
    @MainActor
    static func icon(for item: LauncherItem, size: CGFloat) -> NSImage {
        let image: NSImage
        if ItemURLResolver.isCodeWorkspace(item), let handler = workspaceHandlerURL(for: item) {
            image = NSWorkspace.shared.icon(forFile: handler.path)
        } else if let data = item.iconPNGData,
                  let rendered = insetLikeMacOSIcon(pngData: data, pointSize: size) {
            // URL favicons and image/video ingest thumbnails share the same squircle + shadow.
            return rendered
        } else if item.kind == .url {
            image = NSWorkspace.shared.icon(for: UTType.html)
        } else if let url = ItemURLResolver.resolve(item) {
            image = NSWorkspace.shared.icon(forFile: url.path)
        } else {
            image = NSImage(named: NSImage.applicationIconName) ?? NSImage()
        }
        return scaled(image, to: size)
    }

    /// System icon for an app (or any on-disk) URL. Default size matches AppKit menu rows.
    static func icon(forApplicationAt url: URL, size: CGFloat = 16) -> NSImage {
        scaled(NSWorkspace.shared.icon(forFile: url.path), to: size)
    }

    /// Small Open With badge. `nil` when none, apps, or `.code-workspace` (main icon already
    /// reflects Scatter Open With or the Finder/LS handler for that file).
    @MainActor
    static func openWithBadgeIcon(for item: LauncherItem, size: CGFloat) -> NSImage? {
        guard item.supportsOpenWith, item.hasOpenWith else { return nil }
        guard let resolved = OpenWithResolver.resolve(for: item) else {
            return nil
        }
        if ItemURLResolver.isCodeWorkspace(item) {
            return nil
        }
        return icon(forApplicationAt: resolved.url, size: size)
    }

    /// Effective app that should brand a `.code-workspace` tile.
    @MainActor
    private static func workspaceHandlerURL(for item: LauncherItem) -> URL? {
        if let openWith = OpenWithResolver.resolve(for: item)?.url {
            return openWith.standardizedFileURL
        }
        if let target = ItemURLResolver.resolve(item),
           let handler = NSWorkspace.shared.urlForApplication(toOpen: target)?.standardizedFileURL {
            return handler
        }
        return CodeWorkspaceAppLocator.application?.url
    }

    /// Draw `pngData` at the icon-grid body size so a full-bleed favicon matches neighboring app icons.
    /// Checks `faviconCache` before decoding PNG bytes.
    /// Web icons get a continuous (squircle) clip via SwiftUI `RoundedRectangle(..., style: .continuous)`.
    @MainActor
    private static func insetLikeMacOSIcon(
        pngData: Data,
        pointSize: CGFloat
    ) -> NSImage? {
        let scale = NSScreen.screens.map(\.backingScaleFactor).max() ?? 2
        let key = faviconCacheKey(pngData: pngData, pointSize: pointSize, scale: scale)
        if let cached = faviconCache.object(forKey: key) {
            return cached
        }
        guard let image = NSImage(data: pngData) else {
            return nil
        }
        image.isTemplate = false
        let renderer = ImageRenderer(
            content: WebIconCanvas(image: image, pointSize: pointSize)
        )
        renderer.scale = scale
        guard let rendered = renderer.nsImage else {
            return scaled(image, to: pointSize)
        }
        rendered.isTemplate = false
        let pixelSide = max(1, Int((pointSize * scale).rounded(.up)))
        faviconCache.setObject(rendered, forKey: key, cost: pixelSide * pixelSide * 4)
        return rendered
    }

    private static func faviconCacheKey(
        pngData: Data,
        pointSize: CGFloat,
        scale: CGFloat
    ) -> NSString {
        var hasher = Hasher()
        hasher.combine(pngData)
        return "\(hasher.finalize()):\(pngData.count):\(pointSize.bitPattern):\(scale.bitPattern)" as NSString
    }

    /// Never mutate `NSWorkspace` / shared icon instances — always draw into a fresh image.
    private static func scaled(_ image: NSImage, to size: CGFloat) -> NSImage {
        let target = NSSize(width: size, height: size)
        return NSImage(size: target, flipped: false) { bounds in
            image.draw(
                in: bounds,
                from: NSRect(origin: .zero, size: image.size),
                operation: .copy,
                fraction: 1
            )
            return true
        }
    }
}

/// Favicon / media-thumb inset on the macOS icon grid, clipped with a continuous squircle.
private struct WebIconCanvas: View {
    /// Apple’s macOS icon grid: an 824 px body centered on a 1024 px canvas (100 px transparent margin).
    private static let macOSIconContentScale: CGFloat = 824.0 / 1024.0

    /// Corner radius as a fraction of the favicon body side — matches macOS app-icon continuous rounding (~22.37%).
    private static let cornerRadiusFraction: CGFloat = 0.2237

    let image: NSImage
    let pointSize: CGFloat

    var body: some View {
        let content = pointSize * Self.macOSIconContentScale
        let source = image.size
        let sourceSide = max(source.width, source.height, 1)
        let fitted = content / sourceSide
        let drawSize = CGSize(width: source.width * fitted, height: source.height * fitted)
        let cornerRadius = min(drawSize.width, drawSize.height) * Self.cornerRadiusFraction
        // Match baked-in system app-icon shadows: tighter blur / offset, kept inside the icon-grid margin.
        let shadowRadius = max(1.5, content * 0.032)
        let shadowY = max(0.75, content * 0.02)

        Image(nsImage: image)
            .resizable()
            .interpolation(.high)
            .frame(width: drawSize.width, height: drawSize.height)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .shadow(color: Color.black.opacity(0.18), radius: shadowRadius, y: shadowY)
            .frame(width: pointSize, height: pointSize)
    }
}
