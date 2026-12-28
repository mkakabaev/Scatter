import AppKit
import SwiftUI

/// sRGB color stored as 8-bit channels. JSON stays `#RRGGBB` / `#AARRGGBB`.
/// Trusted construction (`init(rawValue:)`) traps if the hex is invalid.
/// Untrusted input uses `init?(parsing:)` / `Decodable` (invalid JSON hex throws; callers fall back).
/// Runtime contrast: `Services/SurfaceContrast.swift`.
struct HexColor: Hashable, Codable, Equatable {
    let alpha: UInt8
    let red: UInt8
    let green: UInt8
    let blue: UInt8

    /// Trusted hex. Invalid input is a programmer error (defaults, swatch literals).
    init(rawValue: String) {
        guard let value = HexColor(parsing: rawValue) else {
            fatalError("Invalid HexColor: \(rawValue); expected #RRGGBB or #AARRGGBB")
        }
        self = value
    }
    
    /// Picker / system colors. Reads sRGB channels; does not round-trip through hex.
    init?(_ nsColor: NSColor) {
        guard let rgb = nsColor.usingColorSpace(.sRGB) else { return nil }
        self.init(
            alpha: Self.byte(rgb.alphaComponent),
            red: Self.byte(rgb.redComponent),
            green: Self.byte(rgb.greenComponent),
            blue: Self.byte(rgb.blueComponent)
        )
    }

    /// Untrusted hex from decode or other external input. Parsed once into channels.
    private init?(parsing string: String) {
        var cleaned = string.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if cleaned.hasPrefix("#") { cleaned.removeFirst() }
        guard cleaned.count == 6 || cleaned.count == 8,
              cleaned.allSatisfy({ $0.isASCII && $0.isHexDigit }),
              let value = UInt32(cleaned, radix: 16) else { return nil }
        if cleaned.count == 8 {
            alpha = UInt8((value & 0xFF00_0000) >> 24)
            red = UInt8((value & 0x00FF_0000) >> 16)
            green = UInt8((value & 0x0000_FF00) >> 8)
            blue = UInt8(value & 0x0000_00FF)
        } else {
            alpha = 255
            red = UInt8((value & 0x00FF_0000) >> 16)
            green = UInt8((value & 0x0000_FF00) >> 8)
            blue = UInt8(value & 0x0000_00FF)
        }
    }

    private init(alpha: UInt8, red: UInt8, green: UInt8, blue: UInt8) {
        self.alpha = alpha
        self.red = red
        self.green = green
        self.blue = blue
    }

    private static func byte(_ component: CGFloat) -> UInt8 {
        UInt8(clamping: Int(round(component * 255)))
    }    

    /// sRGB components; input to `SurfaceContrast`.
    var resolved: Color.Resolved {
        Color.Resolved(
            red: Float(red) / 255,
            green: Float(green) / 255,
            blue: Float(blue) / 255,
            opacity: Float(alpha) / 255
        )
    }

    var color: Color {
        Color(resolved)
    }

    /// Alpha 0. Item swatches treat this as no color (`LauncherItem.backgroundColor`).
    var isFullyTransparent: Bool {
        alpha == 0
    }

    /// Opaque colors stay `#RRGGBB`. Translucent colors use `#AARRGGBB`.
    private var hexString: String {
        if alpha < 255 {
            return String(format: "#%02X%02X%02X%02X", alpha, red, green, blue)
        }
        return String(format: "#%02X%02X%02X", red, green, blue)
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let string = try container.decode(String.self)
        guard let value = HexColor(parsing: string) else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Invalid color hex: \(string)"
            )
        }
        self = value
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(hexString)
    }
}
