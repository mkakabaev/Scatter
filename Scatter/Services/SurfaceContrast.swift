import AppKit
import SwiftUI

/// Painted fill that content sits on, carried in `\.surface`.
/// Fill owners set it (window root: canvas; sidebar, splitter and tiles: `surfacePainted` over the inherited surface);
/// content reads ink through `SurfaceInk` styles or `surface.palette`, never from the fill color itself.
/// Read `surface.palette` directly only where the surface is set by an ancestor and the API needs a `Color`
/// (shadow, `Canvas`, AppKit drawing).
struct Surface: Equatable, Sendable {
    private let color: Color.Resolved

    init(_ fill: HexColor) {
        self.init(fill.resolved)
    }

    /// Light vs dark ink. 0.179 is the WCAG equal black/white contrast crossover;
    /// 0.185 keeps white ink a bit longer on mid-dark fills.
    private var isLight: Bool {
        let luminance = 0.2126 * color.linearRed + 0.7152 * color.linearGreen + 0.0722 * color.linearBlue
        return luminance > 0.185
    }

    var palette: SurfacePalette {
        isLight ? .light : .dark
    }

    /// System selection fill resolved for this surface’s light/dark tint, not macOS appearance.
    private var selectedControlNSColor: NSColor {
        var value = NSColor.selectedControlColor
        NSAppearance(named: isLight ? .aqua : .darkAqua)?.performAsCurrentDrawingAppearance {
            value = value.usingColorSpace(.sRGB) ?? value
        }
        return value
    }

    var selectedControlFill: Color {
        Color(nsColor: selectedControlNSColor)
    }

    var selectedControlHex: HexColor? {
        HexColor(selectedControlNSColor)
    }

    fileprivate init(_ color: Color.Resolved) {
        self.color = color
    }

    /// `fill` composited over this surface; nil leaves it unchanged.
    fileprivate func painted(_ fill: HexColor?) -> Surface {
        guard let fill else { return self }
        return Surface(fill.resolved.compositing(over: color))
    }
}

/// Every ink / chrome color drawn on a surface; `Surface.palette` picks `light` or `dark` by luminance.
struct SurfacePalette: Sendable {
    /// Tile titles, sidebar names, gear.
    let primary: Color
    let secondary: Color
    /// Sidebar item counts.
    let tertiary: Color
    /// Selected sidebar row.
    let selectionWash: Color
    /// Drag grid lines.
    let hairline: Color
    /// Sidebar / canvas splitter.
    let divider: Color
    /// Floating panels over the surface (background picker).
    let windowBackground: Color
    let windowBorder: Color
    let windowShadow: Color

    static let light = SurfacePalette(
        primary: .black.opacity(0.88),
        secondary: .black.opacity(0.5),
        tertiary: .black.opacity(0.35),
        selectionWash: .black.opacity(0.12),
        hairline: .black.opacity(0.08),
        divider: .black.opacity(0.12),
        windowBackground: .white,
        windowBorder: .black.opacity(0.12),
        windowShadow: .black.opacity(0.22)
    )

    static let dark = SurfacePalette(
        primary: .white.opacity(0.92),
        secondary: .white.opacity(0.55),
        tertiary: .white.opacity(0.35),
        selectionWash: .white.opacity(0.12),
        hairline: .white.opacity(0.08),
        divider: .white.opacity(0.12),
        windowBackground: Color(white: 0.1176),
        windowBorder: .white.opacity(0.12),
        windowShadow: .black.opacity(0.4)
    )
}

extension EnvironmentValues {
    @Entry var surface = Surface(Color.Resolved(red: 1, green: 1, blue: 1))
}

extension View {
    /// Ink below follows `fill` painted over the inherited surface. Drawing the fill stays with the caller.
    func surfacePainted(_ fill: HexColor?) -> some View {
        transformEnvironment(\.surface) { $0 = $0.painted(fill) }
    }
}

/// Palette color resolved from `\.surface` where it is drawn, not where the view reads its environment —
/// so content inside a view that applies `surfacePainted` to its own body still gets that view's surface.
struct SurfaceInk: ShapeStyle {
    enum Role: Sendable {
        case primary, secondary, tertiary, selectionWash, windowBackground, windowBorder
    }

    let role: Role

    func resolve(in environment: EnvironmentValues) -> Color {
        let palette = environment.surface.palette
        switch role {
        case .primary: return palette.primary
        case .secondary: return palette.secondary
        case .tertiary: return palette.tertiary
        case .selectionWash: return palette.selectionWash
        case .windowBackground: return palette.windowBackground
        case .windowBorder: return palette.windowBorder
        }
    }
}

extension ShapeStyle where Self == SurfaceInk {
    static var surfacePrimary: SurfaceInk { SurfaceInk(role: .primary) }
    static var surfaceSecondary: SurfaceInk { SurfaceInk(role: .secondary) }
    static var surfaceTertiary: SurfaceInk { SurfaceInk(role: .tertiary) }
    static var surfaceSelectionWash: SurfaceInk { SurfaceInk(role: .selectionWash) }
    static var surfaceWindowBackground: SurfaceInk { SurfaceInk(role: .windowBackground) }
    static var surfaceWindowBorder: SurfaceInk { SurfaceInk(role: .windowBorder) }
}

private extension Color.Resolved {
    /// Porter-Duff source-over in sRGB; result RGB is unpremultiplied.
    func compositing(over background: Color.Resolved) -> Color.Resolved {
        let sa = opacity
        let da = background.opacity
        let outA = sa + da * (1 - sa)
        guard outA > 0 else { return Color.Resolved(red: 0, green: 0, blue: 0, opacity: 0) }
        func channel(_ s: Float, _ d: Float) -> Float {
            (s * sa + d * da * (1 - sa)) / outA
        }
        return Color.Resolved(
            red: channel(red, background.red),
            green: channel(green, background.green),
            blue: channel(blue, background.blue),
            opacity: outA
        )
    }
}
