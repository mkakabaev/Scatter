import AppKit
import SwiftUI

/// Persistence DTO for sRGB hex (`#RRGGBB` / `#AARRGGBB`). Invalid input fails at the boundary.
/// Hex ↔ `NSColor` codec: `Services/Persistence/NSColor+Hex.swift`.
/// Runtime contrast: `Services/SurfaceContrast.swift`.
struct HexColor: Hashable, Codable, Equatable {
    private let rawValue: String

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

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let string = try container.decode(String.self)
        guard let value = HexColor(rawValue: string) else {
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
