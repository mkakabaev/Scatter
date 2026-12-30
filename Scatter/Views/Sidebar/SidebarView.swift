import SwiftUI

/// Launcher sidebar: collections on top, Recent pinned below. Owns the layout, the fill, and item drops.
struct SidebarView: View {
    @Environment(AppStore.self) private var store
    @Environment(ItemDragSessionController.self) private var itemDragSession
    var onRequestNew: () -> Void
    var onRequestRename: (AppState.Collection) -> Void
    /// The owner confirms before deleting a collection that still has items.
    var onRequestDelete: (AppState.Collection) -> Void

    @State private var sidebarHeight: CGFloat = 0

    var body: some View {
        let recents = store.recentItems(limit: RecentListMetrics.rowLimit(
            sidebarHeight: sidebarHeight,
            collectionCount: store.state.collections.count
        ))
        VStack(spacing: 0) {
            // Traffic-light / top chrome — window drag when not in an item session. Outside the
            // scroll view so a scrolled list never slides under the window buttons.
            WindowBackgroundDragView(onClick: {})
                .frame(height: 30)
                .frame(maxWidth: .infinity)

            CollectionsSection(
                onRequestNew: onRequestNew,
                onRequestRename: onRequestRename,
                onRequestDelete: onRequestDelete
            )

            if !recents.isEmpty {
                RecentItemsSection(recents: recents)
            }

            // Lift the viewport's bottom edge off the window corner.
            WindowBackgroundDragView(onClick: {})
                .frame(height: 6)
                .frame(maxWidth: .infinity)
        }
        // List-wide drop surface: chrome / gaps / filler under the cursor still commit when the
        // icon-center highlight is showing (bottom-edge grabs diverge).
        .overlay {
            SidebarItemDropSurface(
                session: itemDragSession,
                hasValidDestination: { itemDragSession.hoverCollectionID != nil },
                onDrop: commitSidebarItemDrop
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { sidebarHeight = $0 }
        .background(store.state.settings.sidebarColor.color)
        .transparentCanvasInk(usesTransparentInk)
        .surfacePainted(store.state.settings.sidebarColor)
        .contextMenu {
            Button("New Collection…") { onRequestNew() }
        }
    }

    /// The sidebar fill is painted over the canvas fill; use their combined opacity.
    private var usesTransparentInk: Bool {
        Surface.usesTransparentChrome(
            for: store.state.settings.sidebarColor,
            over: store.state.settings.backgroundColor
        )
    }

    /// Shared with the canvas path: prefer highlight, then icon-center probe.
    private func commitSidebarItemDrop(
        itemIDs: Set<UUID>,
        isCopy: Bool,
        cursorScreen: CGPoint
    ) -> Bool {
        let dest = itemDragSession.hoverCollectionID
            ?? {
                guard let icon = itemDragSession.iconCenterScreenPoint(
                    settings: store.state.settings,
                    cursorScreenPoint: cursorScreen
                ) else { return nil }
                return itemDragSession.sidebarTarget(
                    atScreenPoint: icon,
                    orderedCollectionIDs: store.sortedCollections.map(\.id),
                    excluding: store.selectedCollection?.id
                )
            }()
        guard let dest else { return false }
        guard !store.isPresentingBlockingUI else {
            Feedback.somethingWentWrong()
            return false
        }
        if isCopy {
            return store.copyItems(itemIDs, toCollection: dest)
        }
        store.moveItems(itemIDs, toCollection: dest)
        return store.selectedCollection?.id == dest
    }
}
