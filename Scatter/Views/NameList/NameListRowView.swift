import SwiftUI

struct NameListRowView: View {
    @Environment(\.surface) private var surface

    let item: LauncherItem
    let labelSize: CGFloat
    let isSelected: Bool
    var iconRefreshToken: Int = 0
    /// Drag snapshots pass this so ImageRenderer does not wait on `onAppear`.
    var pasteSubtitle: String? = nil

    @State private var loadedPasteSubtitle: String?

    private var iconSize: CGFloat { NameListMetrics.iconSize(labelSize: labelSize) }

    private var displayedPasteSubtitle: String? {
        pasteSubtitle ?? loadedPasteSubtitle
    }

    /// A filled row always means selected; the item swatch stays behind the icon.
    private var rowFill: Color {
        isSelected ? surface.selectedControlFill : .clear
    }

    private var rowSurfaceFill: HexColor? {
        isSelected ? surface.selectedControlHex : nil
    }

    var body: some View {
        HStack(alignment: .center, spacing: NameListMetrics.iconTitleSpacing) {
            LauncherItemIconView(
                item: item,
                size: iconSize,
                refreshToken: iconRefreshToken
            )
            .equatable()
            .background {
                if let swatch = item.backgroundColor?.color {
                    RoundedRectangle(cornerRadius: NameListMetrics.iconPlateCornerRadius, style: .continuous)
                        .fill(swatch)
                        .padding(-NameListMetrics.iconPlateOutset)
                }
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(item.displayName)
                    .font(.system(size: labelSize))
                    .foregroundStyle(.surfacePrimary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if let displayedPasteSubtitle {
                    Text(displayedPasteSubtitle)
                        .font(.system(size: max(10, labelSize - 1)))
                        .foregroundStyle(.surfaceSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
        }
        .padding(.horizontal, NameListMetrics.horizontalPadding)
        .padding(.vertical, NameListMetrics.verticalPadding)
        .background {
            RoundedRectangle(cornerRadius: NameListMetrics.rowCornerRadius, style: .continuous)
                .fill(rowFill)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(item.kind.accessibilityValue)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .surfacePainted(rowSurfaceFill)
        .onAppear(perform: loadPasteSubtitleIfNeeded)
        .onChange(of: iconRefreshToken) { _, _ in
            loadedPasteSubtitle = nil
            loadPasteSubtitleIfNeeded()
        }
    }

    private var accessibilityLabel: String {
        guard let displayedPasteSubtitle else { return item.displayName }
        return "\(item.displayName), \(displayedPasteSubtitle)"
    }

    private func loadPasteSubtitleIfNeeded() {
        guard pasteSubtitle == nil else { return }
        loadedPasteSubtitle = CanvasItemToolTip.pasteSubtitle(for: item)
    }
}
