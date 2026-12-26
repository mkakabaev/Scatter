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
    private var tileWidth: CGFloat { TileMetrics.tileWidth(iconSize: iconSize) }
    private var usedTitleWidth: CGFloat {
        TileMetrics.measuredTitleBlockWidth(
            text: item.displayName,
            labelSize: labelSize,
            titleLineLimit: titleLineLimit,
            width: titleWidth
        )
    }
    private var titleSelectionWidth: CGFloat {
        TileMetrics.titleSelectionWidth(usedTitleWidth: usedTitleWidth, tileWidth: tileWidth)
    }
    private var titleSelectionCornerRadius: CGFloat {
        TileMetrics.titleSelectionCornerRadius(
            tileWidth: tileWidth,
            selectionWidth: titleSelectionWidth
        )
    }

    /// SwiftUI’s rendered title size. Seeded with an estimate so the first frame is already shrunk.
    @State private var measuredTitleSize: CGSize?

    private var usedTitleHeight: CGFloat {
        let measured = measuredTitleSize?.height ?? 0
        let textHeight = measured > 0 ? measured : estimatedTitleHeight
        guard textHeight > 0 else { return reservedTitleHeight }
        return min(textHeight, reservedTitleHeight)
    }

    var body: some View {
        let usedTitleHeight = usedTitleHeight
        // Icon paints above the title selection. The clear frame keeps the title in place.
        ZStack(alignment: .top) {
            VStack(spacing: TileMetrics.iconTitleSpacing) {
                Color.clear
                    .frame(width: iconSize, height: iconSize)

                Text(item.displayName)
                    .font(.system(size: labelSize))
                    .foregroundStyle(.surfacePrimary)
                    .lineLimit(titleLineLimit)
                    .truncationMode(.tail)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .background(
                        GeometryReader { proxy in
                            Color.clear.preference(key: TitleBlockSizeKey.self, value: proxy.size)
                        }
                    )
                    // Hug used lines (capped at settings limit). The swatch fills the row item rect.
                    .frame(width: titleWidth, height: usedTitleHeight, alignment: .top)
                    .background {
                        if isSelected {
                            RoundedRectangle(
                                cornerRadius: titleSelectionCornerRadius,
                                style: .continuous
                            )
                            .fill(selectionFill)
                            .frame(
                                width: titleSelectionWidth,
                                height: usedTitleHeight + TileMetrics.titleSelectionPadding * 2
                            )
                        }
                    }
                    .surfacePainted(isSelected ? selectionSurfaceFill : nil)
            }

            LauncherItemIconView(item: item, size: iconSize, refreshToken: iconRefreshToken)
                .equatable()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(.horizontal, TileMetrics.horizontalPadding)
        .padding(.vertical, TileMetrics.verticalPadding)
        .background {
            RoundedRectangle(cornerRadius: TileMetrics.tileCornerRadius, style: .continuous)
                .fill(tileFill)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.displayName)
        .accessibilityValue(item.kind.accessibilityValue)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .onPreferenceChange(TitleBlockSizeKey.self) { size in
            guard size.width > 0, size.height > 0 else { return }
            measuredTitleSize = size
        }
        // Item swatch over the canvas → black/white title (Finder folder-window contrast, no shadow).
        .surfacePainted(item.backgroundColor)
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

private struct TitleBlockSizeKey: PreferenceKey {
    static let defaultValue: CGSize = .zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        let next = nextValue()
        value = CGSize(
            width: max(value.width, next.width),
            height: max(value.height, next.height)
        )
    }
}
