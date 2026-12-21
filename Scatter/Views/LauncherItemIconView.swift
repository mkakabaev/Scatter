import SwiftUI

/// Main item icon with optional Open With app badge (bottom-trailing).
/// System app/folder icons keep their baked-in shadow; custom favicon / media PNGs get a matching soft shadow via `IconProvider`.
struct LauncherItemIconView: View, Equatable {
    let item: LauncherItem
    let size: CGFloat

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.size == rhs.size
            && lhs.item.id == rhs.item.id
            && lhs.item.kind == rhs.item.kind
            && lhs.item.bookmarkData == rhs.item.bookmarkData
            && lhs.item.urlString == rhs.item.urlString
            && lhs.item.openWithBookmarkData == rhs.item.openWithBookmarkData
            && lhs.item.openWithBundleIdentifier == rhs.item.openWithBundleIdentifier
            && lhs.item.iconPNGData == rhs.item.iconPNGData
    }

    private var badgeSize: CGFloat { max(16, size * 0.38) }

    var body: some View {
        let images = IconProvider.tileImages(for: item, size: size, badgeSize: badgeSize)
        ZStack(alignment: .bottomTrailing) {
            Image(nsImage: images.icon)
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)

            if let badge = images.badge {
                Image(nsImage: badge)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: badgeSize, height: badgeSize)
                    .offset(x: 2, y: 2)
            }
        }
        .frame(width: size, height: size)
    }
}
