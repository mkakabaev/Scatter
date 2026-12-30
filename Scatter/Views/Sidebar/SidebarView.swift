import SwiftUI

/// Launcher sidebar: collections on top, Recent pinned below.
struct SidebarView: View {
    @Environment(AppStore.self) private var store
    @Environment(ItemDragSessionController.self) private var itemDragSession
    var onRequestNew: () -> Void
    var onRequestRename: (AppState.Collection) -> Void
    /// The owner confirms before deleting a collection that still has items.
    var onRequestDelete: (AppState.Collection) -> Void

    @State private var draggingCollectionID: UUID?
    @State private var dragTranslation: CGFloat = 0
    /// Index in the list after the dragged row is removed.
    @State private var insertionIndex: Int?
    @State private var rowFrames: [UUID: CGRect] = [:]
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

            GeometryReader { geo in
                ScrollViewReader { scroller in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            VStack(alignment: .leading, spacing: SidebarRowMetrics.spacing) {
                                ForEach(store.sortedCollections) { collection in
                                    collectionRow(collection)
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.bottom, 4)
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                            .coordinateSpace(name: "collection-sidebar")
                            .overlay(alignment: .topLeading) { insertionLine }
                            .onPreferenceChange(CollectionRowFramesKey.self) { frames in
                                // The dragged row's frame follows the pointer. Ignore that so the gesture is not reset.
                                if let draggingCollectionID {
                                    var stable = rowFrames
                                    for (id, frame) in frames where id != draggingCollectionID {
                                        stable[id] = frame
                                    }
                                    if stable != rowFrames { rowFrames = stable }
                                } else {
                                    rowFrames = frames
                                }
                            }

                            // Fill leftover viewport below the last row (collapses when the list is long).
                            WindowBackgroundDragView(onClick: {})
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                        .frame(minHeight: geo.size.height, alignment: .top)
                        .animation(.easeOut(duration: 0.16), value: store.sortedCollections.map(\.id))
                    }
                    // Scrolled rows still draw outside the scroll view unless clipped here.
                    .clipped()
                    // The collection wheel monitor consumes vertical scrolling, so a long list never
                    // scrolls by hand — keep the selected row (wheel / ⌘↑↓ / ⌘1–9 target) in view.
                    .onChange(of: store.state.settings.selectedCollectionID) { _, id in
                        guard let id else { return }
                        scroller.scrollTo(id)
                    }
                    // Recent rows appearing (or a shorter window) can push the selected row out of view.
                    .onChange(of: geo.size.height) { _, _ in
                        guard let id = store.state.settings.selectedCollectionID else { return }
                        scroller.scrollTo(id)
                    }
                }
            }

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

    private func collectionRow(_ collection: AppState.Collection) -> some View {
        let isSelected = store.selectedCollection?.id == collection.id
        let isDropTarget = itemDragSession.hoverCollectionID == collection.id
        return HStack {
            Text(collection.name)
                .foregroundStyle(.surfacePrimary)
                .lineLimit(1)
            Spacer(minLength: 0)
            Text("\(collection.items.count)")
                .font(.system(size: 11))
                .foregroundStyle(.surfaceTertiary)
        }
        .sidebarRowLayout()
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(rowBackground(isSelected: isSelected, isDropTarget: isDropTarget))
        )
        .overlay {
            if isDropTarget {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(Color.accentColor.opacity(0.9), lineWidth: 1.5)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(collection.name)
        .accessibilityValue(collection.items.count == 1 ? "1 item" : "\(collection.items.count) items")
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
        .onTapGesture {
            store.selectCollection(collection.id)
        }
        .background(rowFrameReader(collection.id))
        .overlay {
            SidebarRowFrameReporter(
                collectionID: collection.id,
                session: itemDragSession
            )
        }
        .offset(y: draggingCollectionID == collection.id ? dragTranslation : 0)
        .zIndex(draggingCollectionID == collection.id ? 1 : 0)
        .highPriorityGesture(reorderGesture(for: collection))
        .contextMenu {
            Button("New Collection…") { onRequestNew() }
            Button("Rename…") { onRequestRename(collection) }
            Divider()
            Button("Delete", role: .destructive) {
                onRequestDelete(collection)
            }
            .disabled(store.state.collections.count <= 1)
        }
    }

    private func rowBackground(isSelected: Bool, isDropTarget: Bool) -> AnyShapeStyle {
        if isDropTarget { return AnyShapeStyle(Color.accentColor.opacity(0.28)) }
        if isSelected { return AnyShapeStyle(.surfaceSelectionWash) }
        return AnyShapeStyle(Color.clear)
    }

    private func rowFrameReader(_ id: UUID) -> some View {
        GeometryReader { geo in
            Color.clear
                .preference(
                    key: CollectionRowFramesKey.self,
                    value: [id: geo.frame(in: .named("collection-sidebar"))]
                )
        }
    }

    private func reorderGesture(for collection: AppState.Collection) -> some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .named("collection-sidebar"))
            .onChanged { value in
                draggingCollectionID = collection.id
                dragTranslation = value.translation.height
                insertionIndex = insertionIndex(at: value.location.y, dragging: collection.id)
            }
            .onEnded { _ in
                if let draggingCollectionID, let insertionIndex {
                    store.moveCollection(draggingCollectionID, toInsertionIndex: insertionIndex)
                }
                draggingCollectionID = nil
                dragTranslation = 0
                insertionIndex = nil
            }
    }

    /// Index among the rows that are not being dragged. `0` inserts at the top.
    private func insertionIndex(at y: CGFloat, dragging: UUID) -> Int {
        var index = 0
        for collection in store.sortedCollections where collection.id != dragging {
            guard let frame = rowFrames[collection.id] else { continue }
            if y < frame.midY { return index }
            index += 1
        }
        return index
    }

    @ViewBuilder
    private var insertionLine: some View {
        if let draggingCollectionID,
           let insertionIndex,
           let from = store.sortedCollections.firstIndex(where: { $0.id == draggingCollectionID }),
           insertionIndex != from,
           let y = insertionLineY(dragging: draggingCollectionID, index: insertionIndex) {
            Capsule()
                .fill(Color.accentColor)
                .frame(height: 2)
                .padding(.horizontal, 10)
                .offset(y: y - 1)
                .allowsHitTesting(false)
        }
    }

    private func insertionLineY(dragging: UUID, index: Int) -> CGFloat? {
        let others = store.sortedCollections.filter { $0.id != dragging }
        if index <= 0, let frame = others.first.flatMap({ rowFrames[$0.id] }) {
            return frame.minY
        }
        if index >= others.count, let frame = others.last.flatMap({ rowFrames[$0.id] }) {
            return frame.maxY
        }
        if others.indices.contains(index), let frame = rowFrames[others[index].id] {
            return frame.minY
        }
        return nil
    }

}

private struct CollectionRowFramesKey: PreferenceKey {
    static let defaultValue: [UUID: CGRect] = [:]
    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}
