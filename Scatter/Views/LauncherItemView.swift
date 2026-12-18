import SwiftUI
import AppKit

struct LauncherItemView: View {
    let item: LauncherItem
    let iconSize: CGFloat
    let labelSize: CGFloat
    let titleLineLimit: Int
    let isSelected: Bool
    /// Window / canvas fill under the tile (titles composite item swatch over this).
    let canvasBackground: HexColor

    private var reservedTitleHeight: CGFloat {
        TileMetrics.titleHeight(labelSize: labelSize, titleLineLimit: titleLineLimit)
    }
    private var titleWidth: CGFloat { iconSize + TileMetrics.titleSideInset * 2 }

    /// SwiftUI’s rendered title height. Seeded with an AppKit estimate so the first frame is already shrunk.
    @State private var measuredTitleHeight: CGFloat?

    private var usedTitleHeight: CGFloat {
        let textHeight = measuredTitleHeight ?? estimatedTitleHeight
        guard textHeight > 0 else { return reservedTitleHeight }
        return min(textHeight, reservedTitleHeight)
    }

    var body: some View {
        VStack(spacing: TileMetrics.iconTitleSpacing) {
            LauncherItemIconView(item: item, size: iconSize)
                .equatable()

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
                // Hug used lines (capped at settings limit) so the tile fits painted / row pitch.
                .frame(width: titleWidth, height: usedTitleHeight, alignment: .top)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(.horizontal, TileMetrics.horizontalPadding)
        .padding(.vertical, TileMetrics.verticalPadding)
        .background(alignment: .top) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(tileFill)
                .frame(height: huggedFillHeight, alignment: .top)
        }
        .overlay(alignment: .top) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(selectionStroke, lineWidth: selectionStrokeWidth)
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
        guard usedTitleHeight > 0 else { return nil }
        return iconSize + usedTitleHeight + TileMetrics.verticalChrome
    }

    private var tileColor: Color? {
        item.backgroundColor?.color
    }

    /// Item swatch over canvas → black/white title (Finder folder-window contrast, no shadow).
    private var paintedSurface: NSColor {
        NSColor.paintedSurface(
            swatch: item.backgroundColor?.nsColor,
            over: canvasBackground.nsColor
        )
    }

    private var titleColor: Color {
        paintedSurface.primaryContentColor
    }

    private var tileFill: Color {
        tileColor ?? .clear
    }

    /// Accent ring only (no fill wash).
    private var selectionStroke: Color {
        isSelected ? Color.accentColor.opacity(0.85) : .clear
    }

    private let selectionStrokeWidth: CGFloat = 3.5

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
