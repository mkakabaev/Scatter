import AppKit
import SwiftUI

/// Canonical sRGB hex (`#RRGGBB` / `#AARRGGBB`). Invalid input fails at the boundary.
struct ColorHex: Hashable, Codable, Equatable {
    let rawValue: String

    init?(rawValue: String) {
        guard let normalized = NSColor(hex: rawValue)?.hexString else { return nil }
        self.rawValue = normalized
    }

    init?(_ nsColor: NSColor) {
        self.init(rawValue: nsColor.hexString)
    }

    var nsColor: NSColor {
        NSColor(hex: rawValue) ?? .black
    }

    var color: Color {
        Color(nsColor: nsColor)
    }

    var isLightBackground: Bool {
        nsColor.isLightBackground
    }

    /// Source-over blend in sRGB (e.g. translucent sidebar chrome over the window fill).
    func compositing(over base: ColorHex) -> ColorHex {
        ColorHex(nsColor.compositing(over: base.nsColor)) ?? self
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let string = try container.decode(String.self)
        guard let value = ColorHex(rawValue: string) else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Invalid color hex: \(string)"
            )
        }
        self = value
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

private extension NSColor {
    convenience init?(hex: String) {
        var cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if cleaned.hasPrefix("#") { cleaned.removeFirst() }
        guard cleaned.count == 6 || cleaned.count == 8 else { return nil }
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        let a, r, g, b: Double
        if cleaned.count == 8 {
            a = Double((value & 0xFF000000) >> 24) / 255
            r = Double((value & 0x00FF0000) >> 16) / 255
            g = Double((value & 0x0000FF00) >> 8) / 255
            b = Double(value & 0x000000FF) / 255
        } else {
            a = 1
            r = Double((value & 0xFF0000) >> 16) / 255
            g = Double((value & 0x00FF00) >> 8) / 255
            b = Double(value & 0x0000FF) / 255
        }
        // Must match `hexString` / luminance, which convert via `.sRGB`.
        // `calibratedRed:` is a different space and breaks color-picker round-trips.
        self.init(srgbRed: r, green: g, blue: b, alpha: a)
    }

    /// Opaque colors stay `#RRGGBB` (swatch-friendly). Translucent colors use `#AARRGGBB`.
    var hexString: String {
        guard let rgb = usingColorSpace(.sRGB) else { return "#FF0000" }
        let r = Int(round(rgb.redComponent * 255))
        let g = Int(round(rgb.greenComponent * 255))
        let b = Int(round(rgb.blueComponent * 255))
        let a = Int(round(rgb.alphaComponent * 255))
        if a < 255 {
            return String(format: "#%02X%02X%02X%02X", a, r, g, b)
        }
        return String(format: "#%02X%02X%02X", r, g, b)
    }

    /// Black text contrasts better than white above this sRGB relative luminance.
    var isLightBackground: Bool {
        guard let rgb = usingColorSpace(.sRGB) else { return false }
        func linear(_ channel: CGFloat) -> CGFloat {
            channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        let luminance = 0.2126 * linear(rgb.redComponent)
            + 0.7152 * linear(rgb.greenComponent)
            + 0.0722 * linear(rgb.blueComponent)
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
}
