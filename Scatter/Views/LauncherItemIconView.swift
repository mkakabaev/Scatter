import SwiftUI

/// Main item icon with optional Open With app badge (bottom-trailing).
/// System app/folder icons keep their baked-in shadow; custom favicon / media PNGs get a matching soft shadow via `IconProvider`.
struct LauncherItemIconView: View, Equatable {
    let item: LauncherItem
    let size: CGFloat
    /// Bump to re-read `IconProvider` after it drops its cache (launcher show) — trashed / missing
    /// status and moved targets change on disk, not in `item`.
    var refreshToken: Int = 0
    /// Off for icons too small to carry the 16pt minimum badge; unavailable targets still dim.
    var showsBadge = true

    /// Latest Quick Look folder icon; kept while a new size loads so resizing doesn't flash the plain folder.
    @State private var folderIcon: FolderIcon?

    private struct FolderIcon {
        var url: URL
        var image: NSImage
    }

    private struct FolderIconRequest: Equatable {
        var url: URL?
        var size: CGFloat
        var refreshToken: Int
    }

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.size == rhs.size
            && lhs.showsBadge == rhs.showsBadge
            && lhs.refreshToken == rhs.refreshToken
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
        let isUnavailable = images.status != .available
        let loadedFolderIcon = folderIcon.flatMap { $0.url == images.folderURL ? $0.image : nil }
        ZStack(alignment: .bottomTrailing) {
            Image(nsImage: loadedFolderIcon ?? images.icon)
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
                .opacity(isUnavailable ? Self.unavailableIconOpacity : 1)

            if showsBadge {
                if isUnavailable {
                    statusBadge(images.status)
                        .offset(x: 2, y: 2)
                } else if let badge = images.badge {
                    Image(nsImage: badge)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: badgeSize, height: badgeSize)
                        .offset(x: 2, y: 2)
                }
            }
        }
        .frame(width: size, height: size)
        .task(id: FolderIconRequest(url: images.folderURL, size: size, refreshToken: refreshToken)) {
            guard let url = images.folderURL,
                  let image = await IconProvider.loadFolderIcon(for: url, size: size) else { return }
            folderIcon = FolderIcon(url: url, image: image)
        }
    }

    private static let unavailableIconOpacity: Double = 0.4

    private func statusBadge(_ status: ItemURLResolver.TargetStatus) -> some View {
        let symbol = status == .trashed ? "trash.circle.fill" : "exclamationmark.circle.fill"
        let fill: Color = status == .trashed ? .gray : .orange
        return Image(systemName: symbol)
            .resizable()
            .symbolRenderingMode(.palette)
            .foregroundStyle(.white, fill)
            .frame(width: badgeSize, height: badgeSize)
            .shadow(color: .black.opacity(0.25), radius: 1, y: 0.5)
    }
}
