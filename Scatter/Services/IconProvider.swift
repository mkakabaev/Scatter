import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum IconProvider {
    /// Ready-to-draw icons: framed custom PNGs (`faviconKey`) and the last Quick Look folder icons (`folderIconKey`).
    /// Survives `invalidateTileImages`, so a launcher show paints the previous folder icon while the new one loads.
    /// Bounded via `NSCache` so Settings icon-size scrubbing and removed items don't grow memory unboundedly.
    @MainActor
    private static let renderedIconCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 256
        cache.totalCostLimit = 32 * 1024 * 1024
        return cache
    }()

    struct TileImages {
        var icon: NSImage
        /// Small Open With badge. `nil` when none, apps, or `.code-workspace` (main icon already
        /// reflects Scatter Open With or the Finder/LS handler for that file).
        var badge: NSImage?
        /// Trashed / missing tiles dim and swap the Open With badge for a status badge.
        var status: ItemURLResolver.TargetStatus = .available
        /// Set for folder tiles: `icon` may still be the plain system folder until `loadFolderIcon` returns.
        var folderURL: URL?
    }

    private struct TileKey: Hashable {
        var id: UUID
        var kind: LauncherItem.Kind
        var bookmarkData: Data?
        var urlString: String?
        var openWithBookmarkData: Data?
        var openWithBundleIdentifier: String?
        var iconPNGData: Data?
        var size: CGFloat
        var badgeSize: CGFloat
    }

    /// Resolved tile images per item inputs + size, so re-renders skip bookmark / LS resolution.
    /// Cleared on every launcher show (`invalidateTileImages`) to pick up moved targets and changed handlers.
    @MainActor private static var tileImageCache: [TileKey: TileImages] = [:]
    private static let tileImageCacheLimit = 512

    @MainActor
    static func invalidateTileImages() {
        tileImageCache.removeAll()
    }

    /// Main tile icon plus Open With badge. Custom `iconPNGData` (favicon or media thumb) uses squircle inset
    /// framing plus a soft drop shadow tuned to sit beside system app icons.
    /// `*.code-workspace` uses the effective handler icon (Scatter Open With → Finder/LS
    /// per-file binding → global `.code-workspace` default) — not always the type-wide default.
    @MainActor
    static func tileImages(for item: LauncherItem, size: CGFloat, badgeSize: CGFloat) -> TileImages {
        let key = TileKey(
            id: item.id,
            kind: item.kind,
            bookmarkData: item.bookmarkData,
            urlString: item.urlString,
            openWithBookmarkData: item.openWithBookmarkData,
            openWithBundleIdentifier: item.openWithBundleIdentifier,
            iconPNGData: item.iconPNGData,
            size: size,
            badgeSize: badgeSize
        )
        if let cached = tileImageCache[key] { return withFolderIcon(cached, size: size) }

        let target = item.kind == .url ? nil : ItemURLResolver.resolve(item)
        let openWith = item.supportsOpenWith && item.hasOpenWith ? OpenWithResolver.resolve(for: item)?.url : nil
        let isWorkspace = ItemURLResolver.isCodeWorkspace(item, resolvedTarget: target)

        let icon: NSImage
        var folderURL: URL?
        if isWorkspace, let handler = workspaceHandlerURL(openWith: openWith, target: target) {
            icon = scaled(NSWorkspace.shared.icon(forFile: handler.path), to: size)
        } else if let data = item.iconPNGData,
                  let rendered = insetLikeMacOSIcon(pngData: data, pointSize: size) {
            // URL favicons and image/video ingest thumbnails share the same squircle + shadow.
            icon = rendered
        } else if item.kind == .url {
            icon = scaled(NSWorkspace.shared.icon(for: UTType.html), to: size)
        } else if let target {
            icon = scaled(NSWorkspace.shared.icon(forFile: target.path), to: size)
            if item.kind == .folder { folderURL = target }
        } else {
            icon = scaled(NSImage(named: NSImage.applicationIconName) ?? NSImage(), to: size)
        }
        let badge = isWorkspace ? nil : openWith.map { self.icon(forApplicationAt: $0, size: badgeSize) }
        let status = ItemURLResolver.status(of: item, resolved: target)

        let images = TileImages(icon: icon, badge: badge, status: status, folderURL: folderURL)
        if tileImageCache.count >= tileImageCacheLimit {
            tileImageCache.removeAll()
        }
        tileImageCache[key] = images
        return withFolderIcon(images, size: size)
    }

    /// Finder-style folder icon: Quick Look draws paper in non-empty folders, `NSWorkspace` never does.
    /// Nil when Quick Look has no icon or the task was cancelled — keep the current one.
    @MainActor
    static func loadFolderIcon(for url: URL, size: CGFloat) async -> NSImage? {
        guard let cgImage = await FileThumbnailGenerator.icon(for: url, pointSize: size),
              !Task.isCancelled else { return nil }
        let image = NSImage(cgImage: cgImage, size: NSSize(width: size, height: size))
        renderedIconCache.setObject(
            image,
            forKey: folderIconKey(url, size: size),
            cost: cgImage.bytesPerRow * cgImage.height
        )
        return image
    }

    @MainActor
    private static func withFolderIcon(_ images: TileImages, size: CGFloat) -> TileImages {
        guard let url = images.folderURL,
              let icon = renderedIconCache.object(forKey: folderIconKey(url, size: size)) else { return images }
        var images = images
        images.icon = icon
        return images
    }

    private static func folderIconKey(_ url: URL, size: CGFloat) -> NSString {
        "folder:\(size.bitPattern):\(url.path)" as NSString
    }

    /// System icon for an app (or any on-disk) URL. Default size matches AppKit menu rows.
    static func icon(forApplicationAt url: URL, size: CGFloat = 16) -> NSImage {
        scaled(NSWorkspace.shared.icon(forFile: url.path), to: size)
    }

    /// Effective app that should brand a `.code-workspace` tile.
    @MainActor
    private static func workspaceHandlerURL(openWith: URL?, target: URL?) -> URL? {
        if let openWith {
            return openWith.standardizedFileURL
        }
        if let target,
           let handler = NSWorkspace.shared.urlForApplication(toOpen: target)?.standardizedFileURL {
            return handler
        }
        return CodeWorkspaceAppLocator.application?.url
    }

    /// Grid-framed favicon bitmap for a webloc custom icon. `pixelSide` is the canvas size in pixels.
    @MainActor
    static func weblocIconBitmap(pngData: Data, pixelSide: Int) -> CGImage? {
        guard pixelSide >= 1,
              let rendered = insetLikeMacOSIcon(
                pngData: pngData,
                pointSize: CGFloat(pixelSide) / IconMetrics.renderScale
              )
        else { return nil }
        var rect = CGRect(origin: .zero, size: rendered.size)
        return rendered.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }

    /// Draw `pngData` at the icon-grid body size so a full-bleed favicon matches neighboring app icons.
    /// Checks `renderedIconCache` before decoding PNG bytes.
    /// Web icons get a continuous (squircle) clip via SwiftUI `RoundedRectangle(..., style: .continuous)`.
    @MainActor
    private static func insetLikeMacOSIcon(
        pngData: Data,
        pointSize: CGFloat
    ) -> NSImage? {
        let key = faviconKey(pngData: pngData, pointSize: pointSize)
        if let cached = renderedIconCache.object(forKey: key) {
            return cached
        }
        guard let image = NSImage(data: pngData) else {
            return nil
        }
        image.isTemplate = false
        let renderer = ImageRenderer(
            content: WebIconCanvas(image: image, pointSize: pointSize)
        )
        renderer.scale = IconMetrics.renderScale
        guard let rendered = renderer.nsImage else {
            return scaled(image, to: pointSize)
        }
        rendered.isTemplate = false
        let pixelSide = max(1, Int((pointSize * IconMetrics.renderScale).rounded(.up)))
        renderedIconCache.setObject(rendered, forKey: key, cost: pixelSide * pixelSide * 4)
        return rendered
    }

    private static func faviconKey(pngData: Data, pointSize: CGFloat) -> NSString {
        var hasher = Hasher()
        hasher.combine(pngData)
        return "favicon:\(hasher.finalize()):\(pngData.count):\(pointSize.bitPattern)" as NSString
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
