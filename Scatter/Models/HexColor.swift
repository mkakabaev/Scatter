import AppKit
import SwiftUI

/// Persistence DTO for sRGB hex (`#RRGGBB` / `#AARRGGBB`).
/// Trusted construction (`init(rawValue:)`) traps if the hex is invalid.
/// Untrusted input uses `init?(parsing:)` / `Decodable` (invalid JSON hex throws; callers fall back).
/// Hex ↔ `NSColor` codec: `Services/Persistence/NSColor+Hex.swift`.
/// Runtime contrast: `Services/SurfaceContrast.swift`.
struct HexColor: Hashable, Codable, Equatable {
    private let rawValue: String

    /// Trusted hex. Invalid input is a programmer error (defaults, swatch literals).
    init(rawValue: String) {
        guard let value = HexColor(parsing: rawValue) else {
            fatalError("Invalid HexColor: \(rawValue); expected #RRGGBB or #AARRGGBB")
        }
        self = value
    }

    /// Untrusted hex from decode or other external input.
    init?(parsing string: String) {
        guard let normalized = NSColor(hex: string)?.hexString else { return nil }
        self.rawValue = normalized
    }

    init?(_ nsColor: NSColor) {
        self.init(parsing: nsColor.hexString)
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
        try container.encode(rawValue)
    }
}
