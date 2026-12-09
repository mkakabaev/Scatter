import SwiftUI
import AppKit

struct CanvasView: View {
    @EnvironmentObject var store: AppStore
    /// Write path only — Environment key, not EnvironmentObject, so preview moves do not redraw the canvas.
    @Environment(\.itemDragPreviewController) private var itemDragPreview
    @State private var dragOrigins: [UUID: CGPoint] = [:]
    /// Live free-form positions while dragging — not persisted until `finalizeItemPlacement`.
    @State private var dragPositions: [UUID: CGPoint] = [:]
    @State private var dragMoved: Set<UUID> = []
    @State private var dropTargetFrame: CGRect?
    /// Canvas tile coordinate space in global coords (window-level drag preview).
    @State private var canvasFrameGlobal: CGRect = .null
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
    static let canvasCoordinateSpace = "canvas"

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

    /// Small but intentional pointer travel before a drag begins.
    private let dragThreshold: CGFloat = 4

    /// Draw dragged icon last so it sits above every other tile.
    private var orderedItems: [LauncherItem] {
        let items = store.visibleItems
        guard let draggingID = dragMoved.first else { return items }
        var rest = items.filter { $0.id != draggingID }
        if let dragging = items.first(where: { $0.id == draggingID }) {
            rest.append(dragging)
        }
        return rest
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                WindowBackgroundDragView(
                    onClick: {
                        if store.isSelectingItems { return }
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
                        let origin = visualPosition(for: $0)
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
                    itemContextMenuBlockedRects: contextMenuBlockedRects
                )
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)

                // Above tiles so a Finder/browser drag is tracked over icons too.
                // Clicks pass through; drag routing does not use hit testing.
                WindowBackgroundDragView(
                    onClick: {},
                    onURLsDropped: { contents, point in
                        handleCanvasDrop(contents, at: point)
                    },
                    onExternalDragChanged: { noteExternalDrag($0) },
                    passesMouseEventsThrough: true
                )
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                .allowsHitTesting(false)
                .zIndex(2_000)

                if dropTargetFrame != nil || externalDropDepth > 0 {
                    dragGridOverlay
                        .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                        .allowsHitTesting(false)
                        .zIndex(400)
                }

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
                    let origin = visualPosition(for: item)
                    let isDragging = dragMoved.contains(item.id)
                    LauncherItemView(
                        item: item,
                        iconSize: iconSize,
                        labelSize: labelSize,
                        titleLineLimit: titleLineLimit,
                        isSelected: itemIsSelected(item)
                    )
                    .frame(width: tileWidth, height: tileHeight, alignment: .top)
                    .offset(x: origin.x, y: origin.y)
                    // Source tile hides once the window-level preview is up (preview can cross the sidebar).
                    .opacity(isDragging ? 0 : 1)
                    .animation(isDragging ? nil : AppStore.layoutAnimation, value: item.position)
                    .zIndex(isDragging ? 1_000 : 0)
                    .gesture(itemPointerGesture(item))
                }

                if store.backgroundPickerItemID != nil {
                    Color.black.opacity(0.001)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if !store.isSamplingItemBackground {
                                store.backgroundPickerItemID = nil
                            }
                        }
                        .zIndex(1_500)
                }

                if let pickerID = store.backgroundPickerItemID,
                   let target = orderedItems.first(where: { $0.id == pickerID }) {
                    ItemBackgroundPicker(
                        selectedColor: target.backgroundColor,
                        isSampling: $store.isSamplingItemBackground,
                        onSelect: { color in
                            store.setItemBackground(target.id, color: color)
                            store.backgroundPickerItemID = nil
                        }
                    )
                    .offset(pickerOffset(for: target))
                    .zIndex(1_600)
                }

                if store.isSelectingItems, !store.selectedItemIDs.isEmpty {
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
            .background(
                GeometryReader { proxy in
                    Color.clear.preference(
                        key: CanvasGlobalFrameKey.self,
                        value: proxy.frame(in: .global)
                    )
                }
            )
            .onPreferenceChange(SelectionBarFrameKey.self) { selectionBarFrame = $0 }
            .onPreferenceChange(CanvasGlobalFrameKey.self) { canvasFrameGlobal = $0 }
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

    func visualPosition(for item: LauncherItem) -> CGPoint {
        dragPositions[item.id] ?? item.position.cgPoint
    }

    private func itemIsSelected(_ item: LauncherItem) -> Bool {
        if store.isSelectingItems {
            return store.selectedItemIDs.contains(item.id)
        }
        // Accent is keyboard-driven; mouse open keeps `selectedItemID` without drawing it.
        guard store.isCanvasSelectionHighlighted else { return false }
        return store.selectedItemID == item.id
    }

    private func handleClick(_ item: LauncherItem) {
        store.setCanvasSelection(item.id, highlighted: false)
        let flags = NSEvent.modifierFlags
        let keepOpen = flags.contains(.option)
        if flags.contains(.command) {
            ItemOpener.reveal(item, keepWindowOpen: keepOpen, store: store)
            return
        }
        // Shift-click enters multi-select (same seed as item Select…); ⌘ still reveals above.
        if flags.contains(.shift), store.visibleItems.count > 1 {
            store.enterItemSelection(seeding: [item.id])
            return
        }
        ItemOpener.open(item, settings: store.state.settings, keepWindowOpen: keepOpen, store: store)
    }

    /// Drag starts after a small pointer shift; a click with little/no movement opens the item.
    /// Option at the move threshold leaves a same-cell clone and keeps dragging the original
    /// (sidebar drop then moves the original, so the clone stays — copy into another collection).
    /// In select mode: click toggles membership; reposition drag is suppressed (no sidebar drop).
    /// Normal mode: pointer over another sidebar collection moves the item there on drop.
    /// Visual follow uses a window-level preview (`ItemDragPreviewController`) so the tile can cross the sidebar.
    private func itemPointerGesture(_ item: LauncherItem) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .onChanged { value in
                if store.isSelectingItems { return }
                if dragOrigins[item.id] == nil {
                    dragOrigins[item.id] = item.position.cgPoint
                    store.setCanvasSelection(item.id, highlighted: false)
                }
                guard let start = dragOrigins[item.id] else { return }
                let dx = value.location.x - value.startLocation.x
                let dy = value.location.y - value.startLocation.y
                let distance = hypot(dx, dy)
                guard distance >= dragThreshold else { return }
                if !dragMoved.contains(item.id),
                   NSEvent.modifierFlags.contains(.option) {
                    store.duplicateItemInPlace(item.id)
                }
                dragMoved.insert(item.id)

                let unclamped = CGPoint(x: start.x + dx, y: start.y + dy)
                if !canvasFrameGlobal.isNull {
                    itemDragPreview?.set(
                        itemID: item.id,
                        globalOrigin: CGPoint(
                            x: canvasFrameGlobal.minX + unclamped.x,
                            y: canvasFrameGlobal.minY + unclamped.y
                        )
                    )
                }

                let hoverID = store.collectionID(atGlobalPoint: value.location)
                let overSidebar = isPointerOverSidebar(value.location)
                let droppingOnOther = hoverID != nil && hoverID != store.selectedCollection?.id
                store.setItemDragHoverCollection(droppingOnOther ? hoverID : nil)
                // Sidebar (other collection, current row, empty chrome, splitter): no canvas snap UI.
                if droppingOnOther || overSidebar {
                    dropTargetFrame = nil
                    return
                }

                let proposed = CGPoint(x: max(0, unclamped.x), y: max(0, unclamped.y))
                dragPositions[item.id] = proposed
                updateDropTarget(for: item.id, proposed: proposed)
            }
            .onEnded { value in
                if store.isSelectingItems {
                    store.toggleItemSelection(item.id)
                    return
                }
                let moved = dragMoved.contains(item.id)
                let start = dragOrigins[item.id]
                let hoverID = store.itemDragHoverCollectionID
                defer {
                    dragOrigins[item.id] = nil
                    dragPositions[item.id] = nil
                    dragMoved.remove(item.id)
                    dropTargetFrame = nil
                    store.clearItemDragHover()
                    itemDragPreview?.clear()
                }
                if moved, let hoverID, hoverID != store.selectedCollection?.id {
                    store.moveItem(item.id, toCollection: hoverID)
                } else if moved, let start, !isPointerOverSidebar(value.location) {
                    let dx = value.location.x - value.startLocation.x
                    let dy = value.location.y - value.startLocation.y
                    store.finalizeItemPlacement(
                        item.id,
                        at: CGPoint(x: max(0, start.x + dx), y: max(0, start.y + dy)),
                        canvasSize: canvasSize
                    )
                } else if !moved {
                    handleClick(item)
                }
                // Moved but released over sidebar chrome / current collection: leave item in place.
            }
    }

    private var selectionActionBar: some View {
        let count = store.selectedItemIDs.count
        return HStack(spacing: 12) {
            Text(count == 1 ? "1 Selected" : "\(count) Selected")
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
            Button("Done") {
                store.exitItemSelection()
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
           let target = orderedItems.first(where: { $0.id == pickerID }) {
            let offset = pickerOffset(for: target)
            rects.append(CGRect(
                x: offset.width,
                y: offset.height,
                width: ItemBackgroundPicker.width,
                height: ItemBackgroundPicker.height
            ))
        }
        if store.isSelectingItems, !store.selectedItemIDs.isEmpty, !selectionBarFrame.isNull {
            rects.append(selectionBarFrame)
        }
        return rects
    }

    private func noteExternalDrag(_ active: Bool) {
        externalDropDepth = max(0, externalDropDepth + (active ? 1 : -1))
    }

    /// Pale lattice of snap cells, shown with the dashed drop target and during Finder/browser drags.
    private var dragGridOverlay: some View {
        let lineColor = store.state.settings.backgroundColor.isLightBackground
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

    /// Left of the canvas (sidebar + splitter). Used to suppress canvas snap chrome during item drag.
    private func isPointerOverSidebar(_ globalPoint: CGPoint) -> Bool {
        guard !canvasFrameGlobal.isNull else { return false }
        return globalPoint.x < canvasFrameGlobal.minX
    }

    private func updateDropTarget(for itemID: UUID, proposed: CGPoint) {
        guard let collection = store.selectedCollection else {
            dropTargetFrame = nil
            return
        }
        let frame = SnapToGrid.previewFrame(
            itemID: itemID,
            proposed: proposed,
            items: collection.items,
            settings: store.state.settings,
            canvasSize: canvasSize
        )
        dropTargetFrame = frame == .null ? nil : frame
    }

    private func pickerOffset(for item: LauncherItem) -> CGSize {
        let margin: CGFloat = 8
        let width = ItemBackgroundPicker.width
        let height = ItemBackgroundPicker.height
        let origin = visualPosition(for: item)
        var x = origin.x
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
    static var defaultValue: CGRect = .null
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if !next.isNull { value = next }
    }
}

private struct CanvasGlobalFrameKey: PreferenceKey {
    static var defaultValue: CGRect = .null
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if !next.isNull { value = next }
    }
}
