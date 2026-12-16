import SwiftUI
import AppKit

struct CanvasView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject private var itemDragSession: ItemDragSessionController
    @State private var dropTargetFrame: CGRect?
    /// Last non-null landing cell — kept while fading out so the dashed chrome can animate.
    @State private var animatedDropTargetFrame: CGRect?
    @State private var dropTargetVisible = false
    /// Finder/browser drags over this canvas. A depth covers the back drop view and the
    /// pass-through overlay both reporting enter/exit for one drag.
    @State private var externalDropDepth = 0
    @State var renameItemID: UUID?
    @State var renameText: String = ""
    /// New identity each Rename… so the alert `TextField` is recreated.
    /// Clear-on-dismiss alone fails: `""` → name runs before the field is on-screen, so SwiftUI
    /// reuses an empty AppKit field on the 2nd+ present when the bound string is unchanged.
    @State var renameFieldID = UUID()
    @State var canvasSize: CGSize = .zero
    @State var pendingDrop: PendingDrop?

    /// Held until Default / Open With {editor} / Cancel — whole batch is atomic.
    struct PendingDrop: Identifiable {
        let id = UUID()
        /// The whole drop or paste, in pasteboard order; committed only if the dialog confirms.
        let items: [LauncherItem]
        /// Files/folders in `items` that need the Open With confirmation (not `*.code-workspace`).
        let openChoiceIDs: Set<UUID>

        var openChoiceItems: [LauncherItem] {
            items.filter { openChoiceIDs.contains($0.id) }
        }
    }

    /// Named space whose origin is the canvas top-left — the same coordinates as item positions.
    private static let canvasCoordinateSpace = "canvas"

    private var iconSize: CGFloat { store.state.settings.iconSize }
    private var labelSize: CGFloat { store.state.settings.labelSize }
    private var titleLineLimit: Int { store.state.settings.titleLineLimit }
    var tileWidth: CGFloat { TileMetrics.tileWidth(iconSize: iconSize) }
    /// Max-reserved tile height (all title lines) — drop centering / fallback only.
    var tileHeight: CGFloat {
        TileMetrics.tileHeight(iconSize: iconSize, labelSize: labelSize, titleLineLimit: titleLineLimit)
    }

    func paintedHeight(for item: LauncherItem) -> CGFloat {
        item.paintedHeight > 0
            ? item.paintedHeight
            : SnapToGrid.paintedTileHeight(for: item, settings: store.state.settings)
    }

    /// Matches the canvas top padding (traffic-light clearance).
    static let canvasTopInset: CGFloat = 12
    /// Right / bottom margin when expanding the window to fit clipped tiles.
    static let fitContentMargin: CGFloat = SnapToGrid.origin.x

    private var orderedItems: [LauncherItem] {
        store.visibleItems
    }

    private var showsDragGrid: Bool {
        dropTargetFrame != nil || externalDropDepth > 0
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                WindowBackgroundDragView(
                    onClick: {
                        store.clearCanvasSelection()
                    },
                    contextMenuItems: canvasContextMenusBlocked ? [] : emptyCanvasContextMenuItems,
                    onContextMenuOpen: {
                        store.clearSelectionForEmptyContextMenu()
                    },
                    onURLsDropped: { contents, point in
                        handleCanvasDrop(contents, at: point)
                    },
                    onExternalDragChanged: { noteExternalDrag($0) },
                    itemFrames: orderedItems.map {
                        let origin = $0.position
                        return .init(
                            id: $0.id,
                            frame: CGRect(
                                x: origin.x,
                                y: origin.y,
                                width: tileWidth,
                                height: paintedHeight(for: $0)
                            )
                        )
                    },
                    itemContextMenuItems: { itemID in
                        // An empty menu makes the right-mouse monitor pass the event on untouched.
                        guard !canvasContextMenusBlocked,
                              let item = orderedItems.first(where: { $0.id == itemID }) else { return [] }
                        return itemAppKitContextMenu(item)
                    },
                    itemContextMenuBlockedRects: contextMenuBlockedRects,
                    itemDragHandling: itemDragHandling
                )
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)

                // Above tiles so Finder/browser *and* in-app item drags are tracked over icons.
                // Clicks pass through (`hitTest` nil); registered drag types still land here.
                WindowBackgroundDragView(
                    onClick: {},
                    onURLsDropped: { contents, point in
                        handleCanvasDrop(contents, at: point)
                    },
                    onExternalDragChanged: { noteExternalDrag($0) },
                    passesMouseEventsThrough: true,
                    itemDragHandling: itemDragHandling
                )
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                .allowsHitTesting(false)
                .zIndex(2_000)

                dragGridOverlay
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                    .opacity(showsDragGrid ? 1 : 0)
                    .animation(.easeInOut(duration: 0.15), value: showsDragGrid)
                    .allowsHitTesting(false)
                    .zIndex(400)

                if let animatedDropTargetFrame {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.accentColor.opacity(0.85), style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color.accentColor.opacity(0.14))
                        )
                        .frame(width: animatedDropTargetFrame.width, height: animatedDropTargetFrame.height)
                        .offset(x: animatedDropTargetFrame.minX, y: animatedDropTargetFrame.minY)
                        .opacity(dropTargetVisible ? 1 : 0)
                        .allowsHitTesting(false)
                        .zIndex(500)
                }

                ForEach(orderedItems) { item in
                    let origin = item.position
                    let sourceOpacity = itemDragSession.sourceOpacity(for: item.id)
                    LauncherItemView(
                        item: item,
                        iconSize: iconSize,
                        labelSize: labelSize,
                        titleLineLimit: titleLineLimit,
                        isSelected: itemIsSelected(item),
                        canvasBackground: store.state.settings.backgroundColor
                    )
                    .frame(width: tileWidth, height: paintedHeight(for: item), alignment: .top)
                    .offset(x: origin.x, y: origin.y)
                    .opacity(sourceOpacity)
                    .animation(sourceOpacity < 1 ? nil : AppStore.layoutAnimation, value: item.position)
                    // Pointer is owned by `WindowBackgroundDragView` (NSDraggingSession).
                    .allowsHitTesting(false)
                }

                if store.backgroundPicker != nil {
                    Color.black.opacity(0.001)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            store.backgroundPicker = nil
                        }
                        .zIndex(1_500)
                }

                if let session = store.backgroundPicker,
                   let layoutAnchor = backgroundPickerLayoutAnchor(for: session.itemIDs) {
                    ItemBackgroundPicker(
                        selectedColor: sharedBackgroundColor(for: session.itemIDs),
                        canvasIsLight: store.state.settings.backgroundColor.nsColor.isLightBackground,
                        onChange: { color in
                            store.setItemsBackground(session.itemIDs, color: color)
                        },
                        onPickPreset: {
                            store.backgroundPicker = nil
                        }
                    )
                    .offset(pickerOffset(for: layoutAnchor))
                    .zIndex(1_600)
                }

                if !store.isSearching {
                    overflowChevrons(canvasSize: geo.size)
                        .zIndex(1_100)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .coordinateSpace(name: Self.canvasCoordinateSpace)
            .padding(.top, Self.canvasTopInset)
            .onAppear { canvasSize = geo.size }
            .onChange(of: geo.size) { _, newSize in canvasSize = newSize }
            .onChange(of: store.pasteRequestID) { _, _ in
                pasteFromPasteboard()
            }
            .onChange(of: store.visibleItems.map(\.id)) { _, ids in
                let visible = Set(ids)
                store.pruneBackgroundPicker(toVisibleIDs: visible)
                store.pruneItemSelection(toVisibleIDs: visible)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .clipped()
        .alert("Rename", isPresented: Binding(
            get: { renameItemID != nil },
            set: { if !$0 { renameItemID = nil } }
        )) {
            TextField("Name", text: $renameText)
                .id(renameFieldID)
            Button("Cancel", role: .cancel) { renameItemID = nil }
            Button("Rename") {
                if let id = renameItemID {
                    store.renameItem(id, to: renameText)
                }
                renameItemID = nil
            }
        }
        .onChange(of: renameItemID) { _, id in
            store.isPresentingItemRename = id != nil
        }
        .onChange(of: pendingDrop?.id) { _, id in
            store.isPresentingItemOpenChoice = id != nil
            guard id != nil else { return }
            // Sheet on `LauncherWindow` (same display; no extra run-loop defer / runModal lag).
            presentOpenChoiceAlertIfNeeded()
        }
        .onChange(of: store.isMainWindowVisible) { _, visible in
            // Hide must discard an unfinished batch so the dialog cannot resurrect on next show.
            if !visible {
                dismissOpenChoiceSheetIfNeeded()
                pendingDrop = nil
                externalDropDepth = 0
            }
        }
        .onDisappear {
            store.isPresentingItemOpenChoice = false
            store.isPresentingItemRename = false
            externalDropDepth = 0
        }
    }

    private var itemDragHandling: WindowBackgroundDragView.ItemDragHandling {
        WindowBackgroundDragView.ItemDragHandling(
            dragItemIDs: { pressedID in
                dragItemIDs(startingFrom: pressedID)
            },
            onItemClick: { itemID in
                guard let item = store.visibleItems.first(where: { $0.id == itemID }) else { return }
                handleClick(item)
            },
            dragImage: { itemID in
                guard let item = store.findItem(itemID) else { return nil }
                return ItemDragImage.snapshot(
                    item: item,
                    iconSize: iconSize,
                    labelSize: labelSize,
                    titleLineLimit: titleLineLimit,
                    canvasBackground: store.state.settings.backgroundColor
                )
            },
            makeDragWriter: { itemID in
                ItemDragPasteboard.makeDragWriter(itemID: itemID, item: store.findItem(itemID))
            },
            onSessionBegan: { itemIDs, primaryID, hideSource, grabOffset in
                itemDragSession.begin(
                    itemIDs: itemIDs,
                    primaryID: primaryID,
                    hideSource: hideSource,
                    grabOffset: grabOffset
                )
            },
            onHideSourceChanged: { hide in
                itemDragSession.setHidesSource(hide)
            },
            onSessionEnded: {
                publishDropTarget(nil)
                store.clearItemDragHover()
                itemDragSession.end()
            },
            onExternalDelete: { itemIDs in
                store.removeItems(itemIDs)
            },
            onInternalDragUpdated: { itemIDs, cursorInView, _ in
                updateInternalCanvasDrag(itemIDs: itemIDs, cursorInView: cursorInView)
            },
            onInternalDragExited: {
                publishDropTarget(nil)
            },
            onInternalDrop: { itemIDs, cursorInView, isCopy in
                commitInternalCanvasDrop(itemIDs: itemIDs, cursorInView: cursorInView, isCopy: isCopy)
            },
            onDragMovedInView: { cursorInView in
                syncItemDragSidebarHover(cursorInView: cursorInView)
            },
            onSidebarHoverCommit: { itemIDs, isCopy in
                guard !itemDragSession.wasCancelled,
                      let dest = store.itemDragHoverCollectionID else { return false }
                if isCopy {
                    store.copyItems(itemIDs, toCollection: dest)
                } else {
                    store.moveItems(itemIDs, toCollection: dest)
                }
                return true
            }
        )
    }

    /// Multi-drag when the pressed tile is already in a multi selection; otherwise just that tile.
    private func dragItemIDs(startingFrom pressedID: UUID) -> [UUID] {
        let selected = store.selectedItemIDs
        guard selected.contains(pressedID), selected.count >= 2 else { return [pressedID] }
        let ordered = store.visibleItems.filter { selected.contains($0.id) }.map(\.id)
        return [pressedID] + ordered.filter { $0 != pressedID }
    }

    private func tileOrigin(forCursor cursorInView: CGPoint) -> CGPoint {
        itemDragSession.tileOrigin(forCursorInCanvasView: cursorInView)
    }

    /// Sidebar hover follows the icon center (same probe as canvas cell targeting).
    private func syncItemDragSidebarHover(cursorInView: CGPoint) {
        itemDragSession.noteCursorInCanvasView(cursorInView)
        guard itemDragSession.isActive,
              let icon = itemDragSession.iconCenterScreenPoint(
                cursorInCanvasView: cursorInView,
                settings: store.state.settings
              ),
              let dest = store.itemDragSidebarTarget(atScreenPoint: icon)
        else {
            store.clearItemDragHover()
            return
        }
        store.setItemDragHoverCollection(dest)
    }

    /// Prefer the highlighted collection (matches what the user sees) over a fresh probe.
    private func sidebarDropDestination(
        cursorInView: CGPoint? = nil,
        cursorScreenPoint: CGPoint? = nil
    ) -> UUID? {
        if let highlighted = store.itemDragHoverCollectionID {
            return highlighted
        }
        let icon: CGPoint?
        if let cursorInView {
            icon = itemDragSession.iconCenterScreenPoint(
                cursorInCanvasView: cursorInView,
                settings: store.state.settings
            )
        } else {
            icon = itemDragSession.iconCenterScreenPoint(
                settings: store.state.settings,
                cursorScreenPoint: cursorScreenPoint
            )
        }
        guard let icon else { return nil }
        return store.itemDragSidebarTarget(atScreenPoint: icon)
    }

    /// Single-item: snap UI when the icon center is in the lattice (and not over another collection).
    /// Multi-item: sidebar collection only — no pale grid / canvas reposition.
    private func updateInternalCanvasDrag(itemIDs: Set<UUID>, cursorInView: CGPoint) -> Bool {
        syncItemDragSidebarHover(cursorInView: cursorInView)
        let proposed = tileOrigin(forCursor: cursorInView)
        if let icon = itemDragSession.iconCenterScreenPoint(
            cursorInCanvasView: cursorInView,
            settings: store.state.settings
        ), store.itemDragSidebarTarget(atScreenPoint: icon) != nil {
            publishDropTarget(nil)
            return true
        }
        if itemIDs.count >= 2 {
            publishDropTarget(nil)
            return false
        }
        guard let itemID = itemIDs.first else {
            publishDropTarget(nil)
            return false
        }
        guard isIconCenterInGrid(forTileOrigin: proposed) else {
            publishDropTarget(nil)
            return false
        }
        guard let collection = store.selectedCollection else {
            publishDropTarget(nil)
            return false
        }
        // `.null` when landing is the item’s own cell — still publish so the pale grid
        // shows after a small drag shift; dashed target only draws for a real frame.
        let frame = SnapToGrid.previewFrame(
            itemID: itemID,
            proposed: proposed,
            items: collection.items,
            settings: store.state.settings,
            canvasSize: canvasSize
        )
        publishDropTarget(frame)
        return frame != .null
    }

    private func commitInternalCanvasDrop(itemIDs: Set<UUID>, cursorInView: CGPoint, isCopy: Bool) -> Bool {
        let proposed = tileOrigin(forCursor: cursorInView)
        if let dest = sidebarDropDestination(cursorInView: cursorInView) {
            if isCopy {
                store.copyItems(itemIDs, toCollection: dest)
            } else {
                store.moveItems(itemIDs, toCollection: dest)
            }
            publishDropTarget(nil)
            return true
        }
        // Multi: internal accept is sidebar-only (no canvas placeReplacing).
        guard itemIDs.count == 1, let itemID = itemIDs.first else { return false }
        guard isIconCenterInGrid(forTileOrigin: proposed) else { return false }
        guard let collection = store.selectedCollection else { return false }
        // Same cell as the source (or unresolvable): do not move/copy — leave in place.
        let frame = SnapToGrid.previewFrame(
            itemID: itemID,
            proposed: proposed,
            items: collection.items,
            settings: store.state.settings,
            canvasSize: canvasSize
        )
        guard frame != .null else { return false }
        if isCopy {
            store.copyItem(itemID, toPoint: proposed, canvasSize: canvasSize)
        } else {
            store.finalizeItemPlacement(itemID, at: proposed, canvasSize: canvasSize)
        }
        publishDropTarget(nil)
        // Insert may shift tiles past the canvas; grow like the overflow chevron.
        expandWindowToFitContent()
        return true
    }

    private static let dropTargetAnimation = Animation.easeInOut(duration: 0.15)

    /// Drag tracking runs in `.eventTracking` — schedule UI so the pale grid paints mid-drag.
    private func publishDropTarget(_ frame: CGRect?) {
        let apply = {
            dropTargetFrame = frame
            if let frame, frame != .null {
                // Cell hops snap; only opacity is animated for appear / disappear.
                animatedDropTargetFrame = frame
                guard !dropTargetVisible else { return }
                withAnimation(Self.dropTargetAnimation) {
                    dropTargetVisible = true
                }
            } else if dropTargetVisible {
                withAnimation(Self.dropTargetAnimation) {
                    dropTargetVisible = false
                }
            }
        }
        if RunLoop.current.currentMode == .eventTracking {
            Task { @MainActor in
                apply()
            }
        } else {
            apply()
        }
    }

    private func itemIsSelected(_ item: LauncherItem) -> Bool {
        store.selectedItemIDs.contains(item.id)
    }

    /// Lowest tile in the set (largest SwiftUI Y; leftmost on a tie) — picker centers below it.
    private func backgroundPickerLayoutAnchor(for ids: Set<UUID>) -> LauncherItem? {
        store.visibleItems
            .filter { ids.contains($0.id) }
            .max { a, b in
                if a.position.y != b.position.y { return a.position.y < b.position.y }
                return a.position.x > b.position.x
            }
    }

    /// Shared swatch when every target matches; nil when mixed (or all clear).
    private func sharedBackgroundColor(for ids: Set<UUID>) -> HexColor? {
        let colors = store.visibleItems.filter { ids.contains($0.id) }.map(\.backgroundColor)
        guard let first = colors.first else { return nil }
        return colors.allSatisfy { $0 == first } ? first : nil
    }

    private func handleClick(_ item: LauncherItem) {
        let flags = NSEvent.modifierFlags
        if flags.contains(.command) {
            store.setCanvasSelection(item.id)
            LauncherOpen.reveal(item, store: store, policy: .respectOption)
            return
        }
        // Shift-click toggles membership only (Finder-style); ⌘ wins above.
        if flags.contains(.shift) {
            store.toggleItemSelection(item.id)
            return
        }
        store.setCanvasSelection(item.id)
        LauncherOpen.open(item, store: store, policy: .respectOption)
    }

    /// The search overlay or an alert covers the whole canvas. A right-click there is not meant
    /// for the tile (or empty canvas) underneath.
    private var canvasContextMenusBlocked: Bool {
        store.isSearching || store.isPresentingBlockingUI
    }

    /// Controls drawn above the tiles. A right-click on one must not open the menu of a tile it covers.
    private var contextMenuBlockedRects: [CGRect] {
        guard let session = store.backgroundPicker,
              let layoutAnchor = backgroundPickerLayoutAnchor(for: session.itemIDs) else {
            return []
        }
        let offset = pickerOffset(for: layoutAnchor)
        return [
            CGRect(
                x: offset.width,
                y: offset.height,
                width: ItemBackgroundPicker.width,
                height: ItemBackgroundPicker.height
            ),
        ]
    }

    private func noteExternalDrag(_ active: Bool) {
        externalDropDepth = max(0, externalDropDepth + (active ? 1 : -1))
    }

    /// Pale lattice of snap cells: single-item canvas drag once the icon is in the lattice
    /// (including the source cell), and during Finder/browser drags. Dashed target is separate.
    private var dragGridOverlay: some View {
        let lineColor = store.state.settings.backgroundColor.nsColor.isLightBackground
            ? Color.black.opacity(0.08)
            : Color.white.opacity(0.08)
        let items = store.selectedCollection?.items ?? []
        let settings = store.state.settings
        let size = canvasSize
        return Canvas { context, _ in
            let lines = SnapToGrid.dragGridLines(items: items, settings: settings, canvasSize: size)
            guard lines.columnEdges.count > 1, lines.rowEdges.count > 1,
                  let minX = lines.columnEdges.first, let maxX = lines.columnEdges.last,
                  let minY = lines.rowEdges.first, let maxY = lines.rowEdges.last
            else { return }
            var path = Path()
            for x in lines.columnEdges {
                path.move(to: CGPoint(x: x, y: minY))
                path.addLine(to: CGPoint(x: x, y: maxY))
            }
            for y in lines.rowEdges {
                path.move(to: CGPoint(x: minX, y: y))
                path.addLine(to: CGPoint(x: maxX, y: y))
            }
            context.stroke(path, with: .color(lineColor), lineWidth: 1)
        }
    }

    private func isIconCenterInGrid(forTileOrigin topLeft: CGPoint) -> Bool {
        let settings = store.state.settings
        let frame = SnapToGrid.dragGridFrame(
            items: store.selectedCollection?.items ?? [],
            settings: settings,
            canvasSize: canvasSize
        )
        guard frame != .null else { return false }
        return frame.contains(SnapToGrid.iconCenter(forTileOrigin: topLeft, settings: settings))
    }

    private func pickerOffset(for item: LauncherItem) -> CGSize {
        // Keep the soft shadow inside the canvas: `.clipped()` + the sidebar/splitter
        // siblings would otherwise shear it off at the left/right edge.
        let shadowBleed: CGFloat = 20
        let margin: CGFloat = 8 + shadowBleed
        let width = ItemBackgroundPicker.width
        let height = ItemBackgroundPicker.height
        let origin = item.position
        // Center horizontally under the tile; clamp so shadow stays on-canvas.
        var x = origin.x + (tileWidth - width) / 2
        var y = origin.y + paintedHeight(for: item) + 6
        let maxX = max(margin, canvasSize.width - width - margin)
        let maxY = max(margin, canvasSize.height - height - margin)
        if y > maxY {
            y = origin.y - height - 6
        }
        x = min(max(margin, x), maxX)
        y = min(max(margin, y), maxY)
        return CGSize(width: x, height: y)
    }

    func launcherWindow() -> NSWindow? {
        NSApp.windows.first(where: { $0 is LauncherWindow && $0.isVisible })
            ?? NSApp.windows.first(where: { $0 is LauncherWindow })
    }
}
