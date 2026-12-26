import SwiftUI
import AppKit

struct LauncherItemView: View {
    @Environment(\.colorScheme) private var colorScheme

    let item: LauncherItem
    let iconSize: CGFloat
    let labelSize: CGFloat
    let titleLineLimit: Int
    let isSelected: Bool
    var iconRefreshToken: Int = 0

    private var reservedTitleHeight: CGFloat {
        TileMetrics.titleHeight(labelSize: labelSize, titleLineLimit: titleLineLimit)
    }
    private var titleWidth: CGFloat { iconSize + TileMetrics.titleSideInset * 2 }

    /// SwiftUI’s rendered title height. Seeded with an estimate so the first frame is already shrunk.
    @State private var measuredTitleHeight: CGFloat?

    private var usedTitleHeight: CGFloat {
        let textHeight = measuredTitleHeight ?? estimatedTitleHeight
        guard textHeight > 0 else { return reservedTitleHeight }
        return min(textHeight, reservedTitleHeight)
    }

    var body: some View {
        let usedTitleHeight = usedTitleHeight
        let huggedFillHeight = huggedFillHeight(usedTitleHeight: usedTitleHeight)
        VStack(spacing: TileMetrics.iconTitleSpacing) {
            LauncherItemIconView(item: item, size: iconSize, refreshToken: iconRefreshToken)
                .equatable()

            Text(item.displayName)
                .font(.system(size: labelSize))
                .foregroundStyle(.surfacePrimary)
                .lineLimit(titleLineLimit)
                .truncationMode(.tail)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .background(
                    GeometryReader { proxy in
                        Color.clear.preference(key: TitleBlockHeightKey.self, value: proxy.size.height)
                    }
                )
                // Hug used lines (capped at settings limit) so the tile fits painted / row pitch.
                .frame(width: titleWidth, height: usedTitleHeight, alignment: .top)
                .background {
                    if isSelected {
                        Capsule(style: .continuous)
                            .fill(selectionFill)
                            .padding(.horizontal, -Self.titleCapsuleOutset)
                            .padding(.vertical, -Self.titleCapsuleOutset)
                    }
                }
                .surfacePainted(isSelected ? selectionSurfaceFill : nil)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(.horizontal, TileMetrics.horizontalPadding)
        .padding(.vertical, TileMetrics.verticalPadding)
        .background(alignment: .top) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(tileFill)
                .frame(height: huggedFillHeight, alignment: .top)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.displayName)
        .accessibilityValue(item.kind.accessibilityValue)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .onPreferenceChange(TitleBlockHeightKey.self) { measuredTitleHeight = $0 }
        // Item swatch over the canvas → black/white title (Finder folder-window contrast, no shadow).
        .surfacePainted(item.backgroundColor)
    }

    /// Painted tile height. Tracks the measured title and stops at the reserved slot, so unused lines stay unpainted.
    private func huggedFillHeight(usedTitleHeight: CGFloat) -> CGFloat? {
        guard usedTitleHeight > 0 else { return nil }
        return iconSize + usedTitleHeight + TileMetrics.verticalChrome
    }

    private var tileFill: Color {
        item.backgroundColor?.color ?? .clear
    }

    private var selectionFill: Color {
        Color(nsColor: resolved(.selectedControlColor))
    }

    private var selectionSurfaceFill: HexColor? {
        HexColor(resolved(.selectedControlColor))
    }

    /// Resolve dynamic selection colors for the current appearance so contrast matches the painted fill.
    private func resolved(_ color: NSColor) -> NSColor {
        var value = color
        NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            value = color.usingColorSpace(.sRGB) ?? color
        }
        return value
    }

    /// Extra capsule fill around the title block; layout stays on the hugged title frame.
    private static let titleCapsuleOutset: CGFloat = 3

    /// `paintedHeight` already holds the TextKit title estimate for the current settings; measure only without it.
    private var estimatedTitleHeight: CGFloat {
        let painted = item.paintedHeight - iconSize - TileMetrics.verticalChrome
        if item.paintedHeight > 0, painted > 0 { return painted }
        return TileMetrics.measuredTitleBlockHeight(
            text: item.displayName,
            labelSize: labelSize,
            titleLineLimit: titleLineLimit,
            width: titleWidth
        )
    }
}

private struct TitleBlockHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}
