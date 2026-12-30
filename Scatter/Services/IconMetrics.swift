import Foundation

/// Pixel sizes for icon bitmaps. Point sizes and layout live in `TileMetrics`.
enum IconMetrics {
    /// Bitmap pixels per point. Every built-in display on macOS 14+ Macs is 2x; 1x external monitors downsample.
    static let renderScale: CGFloat = 2

    /// Largest side of a saved favicon or thumbnail (`ItemIconStore`). Saved once, so it leaves room above
    /// what the largest tile needs (`TileMetrics.maxIconSize` at `renderScale`). Smaller sources are never upscaled.
    static let maxStoredPixels = 512
}
