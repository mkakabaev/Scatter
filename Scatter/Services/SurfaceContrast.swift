import AppKit
import SwiftUI

/// Label ink and fill compositing for painted surfaces (tiles, search rows, sidebar).
extension NSColor {
    /// Black text contrasts better than white above this sRGB relative luminance.
    var isLightBackground: Bool {
        guard let rgb = usingColorSpace(.sRGB) else { return false }
        func linear(_ channel: CGFloat) -> CGFloat {
            channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        let luminance = 0.2126 * linear(rgb.redComponent)
            + 0.7152 * linear(rgb.greenComponent)
            + 0.0722 * linear(rgb.blueComponent)
        // 0.179 is the WCAG equal black/white contrast crossover; 0.185 is a product
        // choice that keeps white ink a bit longer on mid-dark fills.
        return luminance > 0.185
    }

    /// Porter-Duff source-over; result RGB is unpremultiplied.
    func compositing(over background: NSColor) -> NSColor {
        guard let src = usingColorSpace(.sRGB),
              let dst = background.usingColorSpace(.sRGB) else { return self }
        let sa = src.alphaComponent
        let da = dst.alphaComponent
        let outA = sa + da * (1 - sa)
        guard outA > 0 else { return NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0) }
        func channel(_ s: CGFloat, _ d: CGFloat) -> CGFloat {
            (s * sa + d * da * (1 - sa)) / outA
        }
        return NSColor(
            srgbRed: channel(src.redComponent, dst.redComponent),
            green: channel(src.greenComponent, dst.greenComponent),
            blue: channel(src.blueComponent, dst.blueComponent),
            alpha: outA
        )
    }

    /// Painted surface under content: optional swatch over `base` (nil → base alone).
    static func paintedSurface(swatch: NSColor?, over base: NSColor) -> NSColor {
        swatch.map { $0.compositing(over: base) } ?? base
    }

    /// Black or white ink for labels on this fill (caller picks opacity).
    var contentInk: Color {
        isLightBackground ? .black : .white
    }

    /// Primary labels on this surface (tile titles, search hit names).
    var primaryContentColor: Color {
        contentInk.opacity(isLightBackground ? 0.88 : 0.92)
    }

    /// Secondary / muted labels on this surface.
    var secondaryContentColor: Color {
        contentInk.opacity(isLightBackground ? 0.5 : 0.55)
    }
}
