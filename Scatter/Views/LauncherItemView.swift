import SwiftUI

struct LauncherItemView: View {
    let item: LauncherItem
    let iconSize: CGFloat
    let labelSize: CGFloat
    let titleLineLimit: Int
    let isSelected: Bool
    /// Window / canvas fill under the tile (titles composite item swatch over this).
    let canvasBackground: ColorHex

    private var titleHeight: CGFloat {
        TileMetrics.titleHeight(labelSize: labelSize, titleLineLimit: titleLineLimit)
    }
    private var titleWidth: CGFloat { iconSize + TileMetrics.titleSideInset * 2 }

    /// SwiftUI’s rendered title height. Seeded with an AppKit estimate so the first frame is already shrunk.
    @State private var measuredTitleHeight: CGFloat?

    var body: some View {
        VStack(spacing: TileMetrics.iconTitleSpacing) {
            LauncherItemIconView(item: item, size: iconSize)

            Text(item.displayName)
                .font(.system(size: labelSize))
                .foregroundStyle(titleOnLight ? Color.black.opacity(0.88) : Color.white.opacity(0.92))
                .lineLimit(titleLineLimit)
                .truncationMode(.tail)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .background(
                    GeometryReader { proxy in
                        Color.clear.preference(key: TitleBlockHeightKey.self, value: proxy.size.height)
                    }
                )
                .frame(width: titleWidth, height: titleHeight, alignment: .top)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(.horizontal, TileMetrics.horizontalPadding)
        .padding(.vertical, TileMetrics.verticalPadding)
        .background(alignment: .top) {
            RoundedRectangle(cornerRadius: 10)
                .fill(tileFill)
                .frame(height: huggedFillHeight, alignment: .top)
        }
        .overlay(alignment: .top) {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(isSelected ? Color.accentColor.opacity(0.8) : Color.clear, lineWidth: 2)
                .frame(height: huggedFillHeight, alignment: .top)
        }
        .help(item.displayName)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.displayName)
        .accessibilityValue(item.kind.accessibilityValue)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .onPreferenceChange(TitleBlockHeightKey.self) { measuredTitleHeight = $0 }
    }

    /// Painted tile height. Tracks the measured title and stops at the reserved slot, so unused lines stay unpainted.
    private var huggedFillHeight: CGFloat? {
        let textHeight = measuredTitleHeight ?? estimatedTitleHeight
        guard textHeight > 0 else { return nil }
        return iconSize + min(textHeight, titleHeight) + TileMetrics.verticalChrome
    }

    private var tileColor: Color? {
        item.backgroundColor?.color
    }

    /// Light effective fill (item swatch over canvas) → black title; else white (Finder folder-window contrast, no shadow).
    private var titleOnLight: Bool {
        if let swatch = item.backgroundColor {
            return swatch.compositing(over: canvasBackground).isLightBackground
        }
        return canvasBackground.isLightBackground
    }

    private var tileFill: Color {
        if let tileColor {
            return tileColor
        }
        return isSelected ? Color.white.opacity(0.14) : Color.clear
    }

    private var estimatedTitleHeight: CGFloat {
        TileMetrics.measuredTitleBlockHeight(
            text: item.displayName,
            labelSize: labelSize,
            titleLineLimit: titleLineLimit,
            width: titleWidth
        )
    }
}

private struct TitleBlockHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}
