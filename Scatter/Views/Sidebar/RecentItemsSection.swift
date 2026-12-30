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
                .font(.system(size: 11, weight: .semibold))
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
        }
        .padding(.horizontal, 8)
    }

    private func row(_ recent: RecentItem) -> some View {
        HStack(spacing: 8) {
            LauncherItemIconView(
                item: recent.item,
                size: RecentListMetrics.iconSize,
                refreshToken: store.mainWindowShowCount,
                showsBadge: false
            )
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
