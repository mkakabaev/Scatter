import SwiftUI
import AppKit

struct CanvasView: View {
    @Environment(AppStore.self) var store
    /// Isolated from `AppStore` so drag session chrome does not redraw every subscriber.
    @Environment(ItemDragSessionController.self) var itemDragSession
    /// Isolated `@Observable` chrome so drop target / drag grid updates do not re-evaluate `CanvasView.body`.
    @State var dragOverlay = CanvasDragOverlayModel()
    @State var renameItemID: UUID?
    @State var renameText: String = ""
    /// New identity each Rename… so the alert `TextField` is recreated.
    /// Clear-on-dismiss alone fails: `""` → name runs before the field is on-screen, so SwiftUI
    /// reuses an empty AppKit field on the 2nd+ present when the bound string is unchanged.
    @State var renameFieldID = UUID()
    @State var canvasSize: CGSize = .zero
    @State var pendingDrop: CanvasPendingDrop?
    @State private var handledPasteRequestID = 0

    /// Named space whose origin is the canvas top-left — the same coordinates as item positions.
    private static let canvasCoordinateSpace = "canvas"

    var iconSize: CGFloat { store.state.settings.iconSize }
    var labelSize: CGFloat { store.state.settings.labelSize }
    var titleLineLimit: Int { store.state.settings.titleLineLimit }
    var tileWidth: CGFloat { TileMetrics.tileWidth(iconSize: iconSize) }
    /// Max-reserved tile height (all title lines) — drop centering / fallback only.
    var tileHeight: CGFloat {
        TileMetrics.tileHeight(iconSize: iconSize, labelSize: labelSize, titleLineLimit: titleLineLimit)
    }

    /// Tile top-left so the icon center sits on `point` (drop / Add / paste-at-pointer).
    func tileOrigin(centeringIconAt point: CGPoint) -> CGPoint {
        CGPoint(
            x: max(0, point.x - tileWidth / 2),
            y: max(0, point.y - TileMetrics.verticalPadding - iconSize / 2)
        )
    }

    func paintedHeight(for item: LauncherItem) -> CGFloat {
        item.paintedHeight > 0
            ? item.paintedHeight
            : SnapToGrid.paintedTileHeight(for: item, settings: store.state.settings)
    }

    /// Row item rect: tallest painted tile in the row. Swatches fill this height.
    func rowItemHeight(for item: LauncherItem) -> CGFloat {
        orderedItems.lazy
            .filter { $0.gridRow == item.gridRow }
            .map { paintedHeight(for: $0) }
            .max() ?? paintedHeight(for: item)
    }

    static let canvasTopInset: CGFloat = WindowMetrics.canvasTopInset
    /// Right / bottom margin when fitting the window to the tiles.
    static let fitContentMargin: CGFloat = SnapToGrid.origin.x

    private var orderedItems: [LauncherItem] {
        store.visibleItems
    }

    var body: some View {
        GeometryReader { geo in
            let size = CGSize(width: geo.size.width, height: max(0, geo.size.height - Self.canvasTopInset))
            ZStack(alignment: .topLeading) {
                WindowBackgroundDragView(
                    onClick: {
                        store.clearCanvasSelection()
                    },
                    onDoubleClick: {
                        guard store.backgroundPicker == nil, !canvasContextMenusBlocked else { return }
                        fitWindowToContent()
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
                                height: rowItemHeight(for: $0)
                            ),
                            // Registration only — paste size is read in `itemToolTip` at display time.
                            toolTip: canvasContextMenusBlocked ? "" : $0.displayName
                        )
                    },
                    itemToolTip: { itemID in
                        guard !canvasContextMenusBlocked,
                              let item = orderedItems.first(where: { $0.id == itemID }) else { return "" }
                        return CanvasItemToolTip.string(for: item)
                    },
                    itemContextMenuItems: { itemID in
                        // An empty menu makes the right-mouse monitor pass the event on untouched.
                        guard !canvasContextMenusBlocked,
                              let item = orderedItems.first(where: { $0.id == itemID }) else { return [] }
                        return itemAppKitContextMenu(item)
                    },
                    itemContextMenuBlockedRects: contextMenuBlockedRects,
                    itemDragHandling: itemDragHandling,
                    marqueeHandling: marqueeHandling
                )
                .frame(width: size.width, height: size.height, alignment: .topLeading)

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
                .frame(width: size.width, height: size.height, alignment: .topLeading)
                .allowsHitTesting(false)
                .zIndex(2_000)

                CanvasDragGridOverlayView(
                    model: dragOverlay,
                    items: orderedItems,
                    settings: store.state.settings,
                    canvasSize: size
                )
                .frame(width: size.width, height: size.height, alignment: .topLeading)
                .allowsHitTesting(false)
                .zIndex(400)

                CanvasDropTargetOverlayView(model: dragOverlay)
                    .allowsHitTesting(false)
                    .zIndex(500)

                ForEach(orderedItems) { item in
                    let origin = item.position
                    let sourceOpacity = itemDragSession.sourceOpacity(for: item.id)
                    LauncherItemView(
                        item: item,
                        iconSize: iconSize,
                        labelSize: labelSize,
                        titleLineLimit: titleLineLimit,
                        isSelected: itemIsSelected(item),
                        iconRefreshToken: store.mainWindowShowCount
                    )
                    .frame(width: tileWidth, height: rowItemHeight(for: item), alignment: .top)
                    .offset(x: origin.x, y: origin.y)
                    .opacity(sourceOpacity)
                    .animation(sourceOpacity < 1 ? nil : AppStore.layoutAnimation, value: item.position)
                    // Pointer is owned by `WindowBackgroundDragView` (NSDraggingSession).
                    .allowsHitTesting(false)
                }

                CanvasMarqueeOverlayView(model: dragOverlay)
                    .allowsHitTesting(false)
                    .zIndex(1_000)

                if store.backgroundPicker != nil {
                    Color.black.opacity(0.001)
                        .frame(width: size.width, height: size.height)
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
                    overflowChevrons(canvasSize: size)
                        .zIndex(1_100)
                }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .coordinateSpace(name: Self.canvasCoordinateSpace)
            .padding(.top, Self.canvasTopInset)
            .onAppear {
                canvasSize = size
                consumePendingGridActionIfNeeded()
            }
            .onChange(of: size) { _, newSize in canvasSize = newSize }
            .onChange(of: store.pasteRequestID) { _, _ in
                handlePasteRequestIfNeeded()
            }
            .onChange(of: store.pendingGridAction) { _, action in
                guard action != nil else { return }
                consumePendingGridActionIfNeeded()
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
            store.setBlockingModal(.itemRename, active: id != nil)
        }
        .onChange(of: pendingDrop?.id) { _, id in
            store.setBlockingModal(.itemOpenChoice, active: id != nil)
            guard id != nil else { return }
            // Sheet on `LauncherWindow` (same display; no extra run-loop defer / runModal lag).
            presentOpenChoiceAlertIfNeeded()
        }
        .onChange(of: store.dismissViewModalsRequestID) { _, _ in
            // Hide / reload discards an unfinished batch or rename so neither resurrects unblocked.
            renameItemID = nil
            dismissOpenChoiceSheetIfNeeded()
            discardPendingDrop()
        }
        .onChange(of: store.isMainWindowVisible) { _, visible in
            if !visible {
                dragOverlay.resetExternalDrag()
            }
        }
        .onDisappear {
            store.setBlockingModal(.itemOpenChoice, active: false)
            store.setBlockingModal(.itemRename, active: false)
            dragOverlay.resetExternalDrag()
        }
    }

    private func consumePendingGridActionIfNeeded() {
        guard let action = store.consumePendingGridAction() else { return }
        switch action {
        case .paste:
            handlePasteRequestIfNeeded()
        case .add:
            let point = WindowBackgroundDragView.canvasPointUnderMouse()
                ?? CGPoint(x: tileWidth / 2, y: tileHeight / 2)
            pickAndAdd(at: point)
        }
    }

    private func handlePasteRequestIfNeeded() {
        guard store.pasteRequestID != handledPasteRequestID else { return }
        handledPasteRequestID = store.pasteRequestID
        pasteFromPasteboard()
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

    enum ClickIntent: Equatable {
        case open, reveal, toggleMembership
    }

    /// Mouse-up flags, not a later live read — ⌘ wins over Shift.
    static func clickIntent(for flags: NSEvent.ModifierFlags) -> ClickIntent {
        if flags.contains(.command) { return .reveal }
        if flags.contains(.shift) { return .toggleMembership }
        return .open
    }

    static func clickKeepsWindow(for flags: NSEvent.ModifierFlags) -> Bool {
        flags.contains(.option)
    }

    func handleClick(_ item: LauncherItem, modifierFlags: NSEvent.ModifierFlags) {
        let keep = Self.clickKeepsWindow(for: modifierFlags)
        switch Self.clickIntent(for: modifierFlags) {
        case .reveal:
            store.setCanvasSelection(item.id)
            LauncherOpen.reveal(item, store: store, policy: .explicit(keep))
        case .toggleMembership:
            store.toggleItemSelection(item.id)
        case .open:
            store.setCanvasSelection(item.id)
            LauncherOpen.open(item, store: store, policy: .explicit(keep))
        }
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
        var y = origin.y + rowItemHeight(for: item) + 6
        let maxX = max(margin, canvasSize.width - width - margin)
        let maxY = max(margin, canvasSize.height - height - margin)
        if y > maxY {
            y = origin.y - height - 6
        }
        x = min(max(margin, x), maxX)
        y = min(max(margin, y), maxY)
        return CGSize(width: x, height: y)
    }
}
