import SwiftUI

struct LauncherItemView: View {
    let item: LauncherItem
    let iconSize: CGFloat
    let labelSize: CGFloat
    let titleLineLimit: Int
    let isSelected: Bool
    /// Window / canvas fill under the tile (titles composite item swatch over this).
    let canvasBackground: HexColor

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
                .foregroundStyle(titleColor)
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
                .overlay {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(selectionWash)
                }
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

    /// Item swatch over canvas → black/white title (Finder folder-window contrast, no shadow).
    private var titleColor: Color {
        NSColor.paintedSurface(
            swatch: item.backgroundColor?.nsColor,
            over: canvasBackground.nsColor
        ).primaryContentColor
    }

    private var tileFill: Color {
        if let tileColor {
            return tileColor
        }
        return isSelected ? Color.white.opacity(0.14) : Color.clear
    }

    /// Accent wash only over an item swatch (unswatched selection uses pale white fill).
    private var selectionWash: Color {
        guard isSelected, tileColor != nil else { return .clear }
        return Color.accentColor.opacity(0.12)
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
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}
