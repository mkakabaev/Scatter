import SwiftUI
import AppKit

struct CanvasView: View {
    @EnvironmentObject var store: AppStore
    /// Isolated from `AppStore` so drag session chrome does not redraw every subscriber.
    @EnvironmentObject var itemDragSession: ItemDragSessionController
    @State var dropTargetFrame: CGRect?
    /// Last non-null landing cell — kept while fading out so the dashed chrome can animate.
    @State var animatedDropTargetFrame: CGRect?
    @State var dropTargetVisible = false
    /// Finder/browser drags over this canvas. A depth covers the back drop view and the
    /// pass-through overlay both reporting enter/exit for one drag.
    @State var externalDropDepth = 0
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

    var iconSize: CGFloat { store.state.settings.iconSize }
    var labelSize: CGFloat { store.state.settings.labelSize }
    var titleLineLimit: Int { store.state.settings.titleLineLimit }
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
                        canvasSurface: store.state.settings.backgroundColor.nsColor,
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

    func handleClick(_ item: LauncherItem) {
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
}
