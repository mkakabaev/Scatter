import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum IconProvider {
    /// Custom PNG ImageRenderer results keyed by PNG bytes + point size + backing scale.
    @MainActor
    private static var faviconCache: [FaviconCacheKey: NSImage] = [:]

    /// Main tile icon. Custom `iconPNGData` (favicon or media thumb) uses squircle inset framing.
    /// Image / video posters (including pasted bitmaps) also get a soft drop shadow; favicons do not.
    /// `*.code-workspace` uses the effective handler icon (Scatter Open With → Finder/LS
    /// per-file binding → global `.code-workspace` default) — not always the type-wide default.
    @MainActor
    static func icon(for item: LauncherItem, size: CGFloat) -> NSImage {
        let image: NSImage
        if ItemURLResolver.isCodeWorkspace(item), let handler = workspaceHandlerURL(for: item) {
            image = NSWorkspace.shared.icon(forFile: handler.path)
        } else if let data = item.iconPNGData, let custom = NSImage(data: data) {
            // URL favicons and image/video ingest thumbnails share the same squircle framing.
            custom.isTemplate = false
            return insetLikeMacOSIcon(
                custom,
                pngData: data,
                pointSize: size,
                castsShadow: isMediaPreviewIcon(item)
            )
        } else if item.kind == .url {
            image = NSWorkspace.shared.icon(for: UTType.html)
        } else if let url = ItemURLResolver.resolve(item) {
            image = NSWorkspace.shared.icon(forFile: url.path)
        } else {
            image = NSImage(named: NSImage.applicationIconName) ?? NSImage()
        }
        return scaled(image, to: size)
    }

    /// File tiles with custom PNG are image/video posters (or ⌘V pastes) — not URL favicons.
    private static func isMediaPreviewIcon(_ item: LauncherItem) -> Bool {
        guard item.kind == .file, let url = ItemURLResolver.resolve(item) else { return false }
        return FileThumbnailGenerator.isSupported(at: url)
    }

    /// System icon for an app (or any on-disk) URL. Default size matches AppKit menu rows.
    static func icon(forApplicationAt url: URL, size: CGFloat = 16) -> NSImage {
        scaled(NSWorkspace.shared.icon(forFile: url.path), to: size)
    }

    /// Small Open With badge. `nil` when none, apps, or `.code-workspace` (main icon already
    /// reflects Scatter Open With or the Finder/LS handler for that file).
    @MainActor
    static func openWithBadgeIcon(for item: LauncherItem, size: CGFloat) -> NSImage? {
        guard item.supportsOpenWith else { return nil }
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

    /// Draw `image` at the icon-grid body size so a full-bleed favicon matches neighboring app icons.
    /// Web icons get a continuous (squircle) clip via SwiftUI `RoundedRectangle(..., style: .continuous)`.
    @MainActor
    private static func insetLikeMacOSIcon(
        _ image: NSImage,
        pngData: Data,
        pointSize: CGFloat,
        castsShadow: Bool
    ) -> NSImage {
        let scale = NSScreen.screens.map(\.backingScaleFactor).max() ?? 2
        let key = FaviconCacheKey(pngData: pngData, pointSize: pointSize, scale: scale, castsShadow: castsShadow)
        if let cached = faviconCache[key] {
            return cached
        }
        let renderer = ImageRenderer(
            content: WebIconCanvas(image: image, pointSize: pointSize, castsShadow: castsShadow)
        )
        renderer.scale = scale
        guard let rendered = renderer.nsImage else {
            return scaled(image, to: pointSize)
        }
        rendered.isTemplate = false
        faviconCache[key] = rendered
        return rendered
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

@MainActor
private struct FaviconCacheKey: Hashable {
    let pngHash: Int
    let pngCount: Int
    let pointSize: CGFloat
    let scale: CGFloat
    let castsShadow: Bool

    init(pngData: Data, pointSize: CGFloat, scale: CGFloat, castsShadow: Bool) {
        var hasher = Hasher()
        hasher.combine(pngData)
        pngHash = hasher.finalize()
        pngCount = pngData.count
        self.pointSize = pointSize
        self.scale = scale
        self.castsShadow = castsShadow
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
    let castsShadow: Bool

    var body: some View {
        let content = pointSize * Self.macOSIconContentScale
        let source = image.size
        let sourceSide = max(source.width, source.height, 1)
        let fitted = content / sourceSide
        let drawSize = CGSize(width: source.width * fitted, height: source.height * fitted)
        let cornerRadius = min(drawSize.width, drawSize.height) * Self.cornerRadiusFraction
        // Soft depth for photo/video posters; kept inside the icon-grid margin so canvas `.clipped()` is safe.
        let shadowRadius = max(2, content * 0.05)
        let shadowY = max(1, content * 0.035)

        Image(nsImage: image)
            .resizable()
            .interpolation(.high)
            .frame(width: drawSize.width, height: drawSize.height)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .shadow(
                color: castsShadow ? Color.black.opacity(0.2) : .clear,
                radius: castsShadow ? shadowRadius : 0,
                y: castsShadow ? shadowY : 0
            )
            .frame(width: pointSize, height: pointSize)
    }
}
