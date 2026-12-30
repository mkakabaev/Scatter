import AppKit
import Foundation
import ImageIO
import QuickLookThumbnailing
import UniformTypeIdentifiers

/// Image / video poster frames for launcher tiles (generated on ingest; sidecars hydrate at launch).
enum FileThumbnailGenerator {
    /// Images and movies only — not PDF, audio, or generic documents.
    static func isSupported(at url: URL) -> Bool {
        guard let type = contentType(of: url) else { return false }
        return type.conforms(to: .image) || type.conforms(to: .movie)
    }

    /// Best Quick Look thumbnail, center-cropped to a square (aspect fill), encoded as PNG.
    /// Never upscales: output side is the thumbnail's shorter edge (its longer edge fits `IconMetrics.maxStoredPixels`).
    static func pngThumbnail(for url: URL) async -> Data? {
        let request = QLThumbnailGenerator.Request(
            fileAt: url,
            size: CGSize(width: IconMetrics.maxStoredPixels, height: IconMetrics.maxStoredPixels),
            scale: 1, // `size` is already in pixels.
            representationTypes: .thumbnail
        )
        guard let image = await bestCGImage(for: request) else { return nil }
        return squarePNGData(from: image)
    }

    /// Quick Look's icon (not a content preview) for `url`, as Finder draws it.
    static func icon(for url: URL, pointSize: CGFloat) async -> CGImage? {
        let request = QLThumbnailGenerator.Request(
            fileAt: url,
            size: CGSize(width: pointSize, height: pointSize),
            scale: IconMetrics.renderScale,
            representationTypes: .icon
        )
        request.iconMode = true
        return await bestCGImage(for: request)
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

    /// `squarePNGData(from:)` for encoded image bytes (e.g. a link that is itself a picture).
    static func squarePNGData(fromImageData data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        return squarePNGData(from: image)
    }

    /// Center-crop to square (aspect fill), then downscale only when larger than `IconMetrics.maxStoredPixels`.
    private static func squarePNGData(from source: CGImage) -> Data? {
        let pixelsWide = source.width
        let pixelsHigh = source.height
        guard pixelsWide >= 1, pixelsHigh >= 1 else { return nil }

        let cropSide = min(pixelsWide, pixelsHigh)
        let cropRect = CGRect(
            x: (pixelsWide - cropSide) / 2,
            y: (pixelsHigh - cropSide) / 2,
            width: cropSide,
            height: cropSide
        )
        guard let cropped = source.cropping(to: cropRect) else { return nil }

        let outputSide = min(cropSide, IconMetrics.maxStoredPixels)
        if outputSide == cropSide {
            return NSBitmapImageRep(cgImage: cropped).representation(using: .png, properties: [:])
        }

        guard let context = CGContext(
            data: nil,
            width: outputSide,
            height: outputSide,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        context.draw(cropped, in: CGRect(x: 0, y: 0, width: outputSide, height: outputSide))
        guard let rendered = context.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: rendered).representation(using: .png, properties: [:])
    }
}
