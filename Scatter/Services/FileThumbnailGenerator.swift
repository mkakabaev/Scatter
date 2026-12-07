import AppKit
import Foundation
import QuickLookThumbnailing
import UniformTypeIdentifiers

/// On-disk image / video poster frames for launcher tiles (ingest only).
enum FileThumbnailGenerator {
    /// Same floor as favicons so Settings icon size stays sharp.
    static let maxIconPixels = WebFavicon.maxIconPixels

    /// Images and movies only — not PDF, audio, or generic documents.
    static func isSupported(at url: URL) -> Bool {
        guard let type = contentType(of: url) else { return false }
        return type.conforms(to: .image) || type.conforms(to: .movie)
    }

    /// Best Quick Look thumbnail, scaled down to `maxIconPixels`, encoded as PNG.
    static func pngThumbnail(for url: URL) async -> Data? {
        let scale = await MainActor.run {
            NSScreen.screens.map(\.backingScaleFactor).max() ?? 2
        }
        let pointSide = CGFloat(maxIconPixels) / scale
        let request = QLThumbnailGenerator.Request(
            fileAt: url,
            size: CGSize(width: pointSide, height: pointSide),
            scale: scale,
            representationTypes: .thumbnail
        )
        guard let image = await bestCGImage(for: request) else { return nil }
        return pngData(from: image)
    }

    private static func contentType(of url: URL) -> UTType? {
        if let type = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType {
            return type
        }
        return UTType(filenameExtension: url.pathExtension)
    }

    private static func bestCGImage(for request: QLThumbnailGenerator.Request) async -> CGImage? {
        await withCheckedContinuation { continuation in
            QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { representation, _ in
                continuation.resume(returning: representation?.cgImage)
            }
        }
    }

    private static func pngData(from source: CGImage) -> Data? {
        let pixelsWide = source.width
        let pixelsHigh = source.height
        let sourcePixels = max(pixelsWide, pixelsHigh)
        guard sourcePixels >= 1 else { return nil }
        let scale = min(1, Double(maxIconPixels) / Double(sourcePixels))
        let width = max(1, Int((Double(pixelsWide) * scale).rounded(.down)))
        let height = max(1, Int((Double(pixelsHigh) * scale).rounded(.down)))
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let rendered = context.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: rendered).representation(using: .png, properties: [:])
    }
}
