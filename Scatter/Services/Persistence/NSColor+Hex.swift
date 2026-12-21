import AppKit

extension NSColor {
    /// Parse `#RRGGBB` / `#AARRGGBB` (optional `#`). Used only by `HexColor` persistence.
    convenience init?(hex: String) {
        var cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if cleaned.hasPrefix("#") { cleaned.removeFirst() }
        guard cleaned.count == 6 || cleaned.count == 8,
              cleaned.allSatisfy({ $0.isASCII && $0.isHexDigit }),
              let value = UInt64(cleaned, radix: 16) else { return nil }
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
        // Must match `hexString`, which converts via `.sRGB`.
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
}
