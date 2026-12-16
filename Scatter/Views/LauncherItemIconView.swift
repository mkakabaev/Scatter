import SwiftUI

/// Main item icon with optional Open With app badge (bottom-trailing).
/// App / folder / favicon tiles stay flat (Finder Icon view); image/video posters get a soft shadow via `IconProvider`.
struct LauncherItemIconView: View {
    let item: LauncherItem
    let size: CGFloat

    private var badgeSize: CGFloat { max(16, size * 0.38) }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Image(nsImage: IconProvider.icon(for: item, size: size))
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)

            if let badge = IconProvider.openWithBadgeIcon(for: item, size: badgeSize) {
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
