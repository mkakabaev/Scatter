import SwiftUI
import AppKit

struct CanvasView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject private var itemDragSession: ItemDragSessionController
    @State private var dropTargetFrame: CGRect?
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
    /// Selection action bar frame in canvas coordinates; `.null` while it is not shown.
    @State private var selectionBarFrame: CGRect = .null

    /// Held until Default / Open With {workspace app} / Cancel — whole batch is atomic.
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
    var tileHeight: CGFloat {
        TileMetrics.tileHeight(iconSize: iconSize, labelSize: labelSize, titleLineLimit: titleLineLimit)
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
                                height: tileHeight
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

                if let dropTargetFrame, dropTargetFrame != .null {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.accentColor.opacity(0.85), style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color.accentColor.opacity(0.14))
                        )
                        .frame(width: dropTargetFrame.width, height: dropTargetFrame.height)
                        .offset(x: dropTargetFrame.minX, y: dropTargetFrame.minY)
                        .allowsHitTesting(false)
                        .zIndex(500)
                }

                ForEach(orderedItems) { item in
                    let origin = item.position
                    let hideSource = itemDragSession.draggingItemID == item.id
                        && itemDragSession.hidesSource
                    LauncherItemView(
                        item: item,
                        iconSize: iconSize,
                        labelSize: labelSize,
                        titleLineLimit: titleLineLimit,
                        isSelected: itemIsSelected(item),
                        canvasBackground: store.state.settings.backgroundColor
                    )
                    .frame(width: tileWidth, height: tileHeight, alignment: .top)
                    .offset(x: origin.x, y: origin.y)
                    .opacity(hideSource ? 0 : 1)
                    .animation(hideSource ? nil : AppStore.layoutAnimation, value: item.position)
                    // Pointer is owned by `WindowBackgroundDragView` (NSDraggingSession).
                    .allowsHitTesting(false)
                }

                if store.backgroundPickerItemID != nil {
                    Color.black.opacity(0.001)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            store.backgroundPickerItemID = nil
                        }
                        .zIndex(1_500)
                }

                if let pickerID = store.backgroundPickerItemID,
                   orderedItems.contains(where: { $0.id == pickerID }) {
                    let massIDs = backgroundPickerTargetIDs(anchorID: pickerID)
                    // Multi: pin below the lowest selected tile when possible.
                    let layoutAnchor = backgroundPickerLayoutAnchor(for: massIDs)
                        ?? orderedItems.first(where: { $0.id == pickerID })!
                    ItemBackgroundPicker(
                        selectedColor: sharedBackgroundColor(for: massIDs),
                        canvasIsLight: store.state.settings.backgroundColor.nsColor.isLightBackground,
                        onChange: { color in
                            store.setItemsBackground(massIDs, color: color)
                        },
                        onPickPreset: {
                            store.backgroundPickerItemID = nil
                        }
                    )
                    .offset(pickerOffset(for: layoutAnchor))
                    .zIndex(1_600)
                }

                if store.isMultiSelecting {
                    selectionActionBar
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 16)
                        .zIndex(1_200)
                }

                if !store.isSearching {
                    overflowChevrons(canvasSize: geo.size)
                        .zIndex(1_100)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .coordinateSpace(name: Self.canvasCoordinateSpace)
            .onPreferenceChange(SelectionBarFrameKey.self) { selectionBarFrame = $0 }
            .padding(.top, Self.canvasTopInset)
            .onAppear { canvasSize = geo.size }
            .onChange(of: geo.size) { _, newSize in canvasSize = newSize }
            .onChange(of: store.pasteRequestID) { _, _ in
                pasteFromClipboard()
            }
            .onChange(of: store.visibleItems.map(\.id)) { _, ids in
                if let id = store.backgroundPickerItemID, !ids.contains(id) {
                    store.backgroundPickerItemID = nil
                }
                store.pruneItemSelection(toVisibleIDs: Set(ids))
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
        .confirmationDialog(
            openChoiceTitle,
            isPresented: Binding(
                get: { pendingDrop != nil },
                set: { if !$0 { pendingDrop = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Default") {
                commitPendingDrop(openWithWorkspaceApp: false)
            }
            Button(openWithWorkspaceAppButtonTitle) {
                guard CodeWorkspaceAppLocator.application != nil else {
                    pendingDrop = nil
                    store.reportIngestFailure(
                        "That application could not be found. Install it or choose Default."
                    )
                    return
                }
                commitPendingDrop(openWithWorkspaceApp: true)
            }
            Button("Cancel", role: .cancel) {
                pendingDrop = nil
            }
        } message: {
            Text("Choose how this item opens by default.")
        }
        .onChange(of: pendingDrop != nil) { _, isPresenting in
            store.isPresentingItemOpenChoice = isPresenting
        }
        .onChange(of: store.isMainWindowVisible) { _, visible in
            // Hide must discard an unfinished batch so the dialog cannot resurrect on next show.
            if !visible {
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
            isMultiSelecting: { store.isMultiSelecting },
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
            onSessionBegan: { itemID, hideSource, grabOffset in
                itemDragSession.begin(itemID: itemID, hideSource: hideSource, grabOffset: grabOffset)
            },
            onHideSourceChanged: { hide in
                itemDragSession.setHidesSource(hide)
            },
            onSessionEnded: {
                dropTargetFrame = nil
                store.clearItemDragHover()
                itemDragSession.end()
            },
            onExternalDelete: { itemID in
                store.removeItem(itemID)
            },
            onInternalDragUpdated: { itemID, cursorInView, _ in
                updateInternalCanvasDrag(itemID: itemID, cursorInView: cursorInView)
            },
            onInternalDragExited: {
                publishDropTarget(nil)
            },
            onInternalDrop: { itemID, cursorInView, isCopy in
                commitInternalCanvasDrop(itemID: itemID, cursorInView: cursorInView, isCopy: isCopy)
            },
            onDragMovedInView: { cursorInView in
                syncItemDragSidebarHover(cursorInView: cursorInView)
            }
        )
    }

    private func tileOrigin(forCursor cursorInView: CGPoint) -> CGPoint {
        itemDragSession.tileOrigin(forCursorInCanvasView: cursorInView)
    }

    /// Sidebar hover follows the icon center (same probe as canvas cell targeting).
    private func syncItemDragSidebarHover(cursorInView: CGPoint) {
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

    /// Snap UI when the icon center is in the lattice and not over another collection.
    /// Still accepts when the icon is over a sidebar collection so canvas can receive and re-route the drop.
    private func updateInternalCanvasDrag(itemID: UUID, cursorInView: CGPoint) -> Bool {
        syncItemDragSidebarHover(cursorInView: cursorInView)
        let proposed = tileOrigin(forCursor: cursorInView)
        if let icon = itemDragSession.iconCenterScreenPoint(
            cursorInCanvasView: cursorInView,
            settings: store.state.settings
        ), store.itemDragSidebarTarget(atScreenPoint: icon) != nil {
            publishDropTarget(nil)
            return true
        }
        guard isIconCenterInGrid(forTileOrigin: proposed) else {
            publishDropTarget(nil)
            return false
        }
        guard let collection = store.selectedCollection else {
            publishDropTarget(nil)
            return false
        }
        let frame = SnapToGrid.previewFrame(
            itemID: itemID,
            proposed: proposed,
            items: collection.items,
            settings: store.state.settings,
            canvasSize: canvasSize
        )
        let target = frame == .null ? nil : frame
        publishDropTarget(target)
        return target != nil
    }

    private func commitInternalCanvasDrop(itemID: UUID, cursorInView: CGPoint, isCopy: Bool) -> Bool {
        let proposed = tileOrigin(forCursor: cursorInView)
        if let icon = itemDragSession.iconCenterScreenPoint(
            cursorInCanvasView: cursorInView,
            settings: store.state.settings
        ), let dest = store.itemDragSidebarTarget(atScreenPoint: icon) {
            if isCopy {
                store.copyItem(itemID, toCollection: dest)
            } else {
                store.moveItem(itemID, toCollection: dest)
            }
            publishDropTarget(nil)
            return true
        }
        guard isIconCenterInGrid(forTileOrigin: proposed) else { return false }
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

    /// Drag tracking runs in `.eventTracking` — schedule UI so the pale grid paints mid-drag.
    private func publishDropTarget(_ frame: CGRect?) {
        if RunLoop.current.currentMode == .eventTracking {
            Task { @MainActor in
                dropTargetFrame = frame
            }
        } else {
            dropTargetFrame = frame
        }
    }

    private func itemIsSelected(_ item: LauncherItem) -> Bool {
        store.selectedItemIDs.contains(item.id)
    }

    /// Multi-select Background… applies to the whole set when the menu target is a member.
    private func backgroundPickerTargetIDs(anchorID: UUID) -> Set<UUID> {
        if store.isMultiSelecting, store.selectedItemIDs.contains(anchorID) {
            return store.selectedItemIDs
        }
        return [anchorID]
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

    private var selectionActionBar: some View {
        let count = store.selectedItemIDs.count
        return HStack(spacing: 12) {
            Text("\(count) Selected")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.primary)
            Spacer(minLength: 8)
            Menu("Move to Collection") {
                ForEach(store.sortedCollections) { collection in
                    Button(collection.name) {
                        store.moveItems(store.selectedItemIDs, toCollection: collection.id)
                    }
                    .disabled(collection.id == store.selectedCollection?.id)
                }
            }
            Button("Remove", role: .destructive) {
                store.removeItems(store.selectedItemIDs)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .background(
            GeometryReader { proxy in
                Color.clear.preference(
                    key: SelectionBarFrameKey.self,
                    value: proxy.frame(in: .named(Self.canvasCoordinateSpace))
                )
            }
        )
    }

    /// The search overlay or an alert covers the whole canvas. A right-click there is not meant
    /// for the tile (or empty canvas) underneath.
    private var canvasContextMenusBlocked: Bool {
        store.isSearching || store.isPresentingBlockingUI
    }

    /// Controls drawn above the tiles. A right-click on one must not open the menu of a tile it covers.
    private var contextMenuBlockedRects: [CGRect] {
        var rects: [CGRect] = []
        if let pickerID = store.backgroundPickerItemID,
           orderedItems.contains(where: { $0.id == pickerID }) {
            let massIDs = backgroundPickerTargetIDs(anchorID: pickerID)
            if let layoutAnchor = backgroundPickerLayoutAnchor(for: massIDs)
                ?? orderedItems.first(where: { $0.id == pickerID }) {
                let offset = pickerOffset(for: layoutAnchor)
                rects.append(CGRect(
                    x: offset.width,
                    y: offset.height,
                    width: ItemBackgroundPicker.width,
                    height: ItemBackgroundPicker.height
                ))
            }
        }
        if store.isMultiSelecting, !selectionBarFrame.isNull {
            rects.append(selectionBarFrame)
        }
        return rects
    }

    private func noteExternalDrag(_ active: Bool) {
        externalDropDepth = max(0, externalDropDepth + (active ? 1 : -1))
    }

    /// Pale lattice of snap cells, shown with the dashed drop target and during Finder/browser drags.
    private var dragGridOverlay: some View {
        let lineColor = store.state.settings.backgroundColor.nsColor.isLightBackground
            ? Color.black.opacity(0.16)
            : Color.white.opacity(0.16)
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
        var y = origin.y + tileHeight + 6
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

private struct SelectionBarFrameKey: PreferenceKey {
    static let defaultValue: CGRect = .null
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if !next.isNull { value = next }
    }
}
