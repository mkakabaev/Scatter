import AppKit
import SwiftUI

/// Recently opened items pinned under the sidebar collections. Click opens, ⌘-click reveals,
/// Option keeps the window. Never touches canvas selection: a row may live in another collection.
struct RecentItemsSection: View {
    @Environment(AppStore.self) private var store
    let recents: [RecentItem]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Recent")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.surfaceTertiary)
                .padding(.horizontal, SidebarRowMetrics.horizontalPadding)
                .padding(.bottom, 4)
                .frame(
                    maxWidth: .infinity,
                    minHeight: RecentListMetrics.headerHeight,
                    maxHeight: RecentListMetrics.headerHeight,
                    alignment: .bottomLeading
                )
                .accessibilityAddTraits(.isHeader)
                // Sidebar chrome moves the window.
                .overlay { WindowBackgroundDragView(onClick: {}) }

            VStack(alignment: .leading, spacing: SidebarRowMetrics.spacing) {
                ForEach(recents) { recent in
                    row(recent)
                }
            }
            .background { contextMenuSurface }
            .padding(.leading, -2)
        }
        .padding(.leading, 8)
    }

    /// Right-click only: pops item menus the same way as the canvas. Clicks pass through to the rows.
    private var contextMenuSurface: some View {
        GeometryReader { geo in
            WindowBackgroundDragView(
                onClick: {},
                passesMouseEventsThrough: true,
                itemFrames: recents.enumerated().map { index, recent in
                    .init(id: recent.id, frame: CGRect(
                        x: 0,
                        y: Double(index) * SidebarRowMetrics.pitch,
                        width: geo.size.width,
                        height: SidebarRowMetrics.height
                    ))
                },
                itemContextMenuItems: { itemID in
                    // An empty menu makes the right-mouse monitor pass the event on untouched.
                    guard !store.isSearching, !store.isPresentingBlockingUI,
                          let item = store.findItem(itemID) else { return [] }
                    return LauncherItemMenus.recentMenu(for: item, store: store)
                }
            )
        }
    }

    private func row(_ recent: RecentItem) -> some View {
        HStack(spacing: 6) {
            LauncherItemIconView(
                item: recent.item,
                size: RecentListMetrics.iconSize,
                refreshToken: store.mainWindowShowCount,
                showsBadge: false
            )
            .background {
                // Behind the icon only: a filled row would read as a selected collection.
                if let swatch = recent.item.backgroundColor?.color {
                    RoundedRectangle(cornerRadius: RecentListMetrics.iconPlateCornerRadius, style: .continuous)
                        .fill(swatch)
                        .padding(-RecentListMetrics.iconPlateOutset)
                }
            }
            Text(recent.item.displayName)
                .foregroundStyle(.surfacePrimary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .sidebarRowLayout()
        .contentShape(Rectangle())
        .help("\(recent.item.displayName) — \(recent.collectionName)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(recent.item.displayName)
        .accessibilityValue("\(recent.item.kind.accessibilityValue), \(recent.collectionName)")
        .accessibilityAddTraits(.isButton)
        .onTapGesture { open(recent.item) }
    }

    private func open(_ item: LauncherItem) {
        guard !store.isPresentingBlockingUI else { return }
        // Flags of the click itself — a later `NSEvent.modifierFlags` read can miss a released key.
        let flags = NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags
        let keep = CanvasView.clickKeepsWindow(for: flags)
        if flags.contains(.command) {
            LauncherOpen.reveal(item, store: store, policy: .explicit(keep))
        } else {
            LauncherOpen.open(item, store: store, policy: .explicit(keep))
        }
    }
}
