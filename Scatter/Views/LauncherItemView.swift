import SwiftUI

struct LauncherItemView: View {
    @Environment(\.surface) private var surface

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
            }

            LauncherItemIconView(item: item, size: iconSize, refreshToken: iconRefreshToken)
                .equatable()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(.horizontal, TileMetrics.horizontalPadding)
        .padding(.vertical, TileMetrics.verticalPadding)
        .background {
            tileBackground
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.displayName)
        .accessibilityValue(item.kind.accessibilityValue)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .onPreferenceChange(TitleBlockSizeKey.self) { size in
            guard size.width > 0, size.height > 0 else { return }
            measuredTitleSize = size
        }
        // Selected tiles sit on the selection fill; unselected tiles sit on the item swatch.
        .surfacePainted(tileSurfaceFill)
    }

    @ViewBuilder
    private var tileBackground: some View {
        let hasSwatch = item.backgroundColor != nil
        let selectionInset: CGFloat = (isSelected && hasSwatch) ? TileMetrics.selectionSwatchInset : 0
        ZStack {
            RoundedRectangle(cornerRadius: TileMetrics.tileCornerRadius, style: .continuous)
                .fill(tileFill)
            if isSelected {
                RoundedRectangle(
                    cornerRadius: max(0, TileMetrics.tileCornerRadius - selectionInset),
                    style: .continuous
                )
                .fill(selectionFill)
                .padding(selectionInset)
            }
        }
    }

    private var tileFill: Color {
        item.backgroundColor?.color ?? .clear
    }

    private var tileSurfaceFill: HexColor? {
        isSelected ? selectionSurfaceFill : item.backgroundColor
    }

    private var selectionFill: Color {
        surface.selectedControlFill
    }

    private var selectionSurfaceFill: HexColor? {
        surface.selectedControlHex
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
