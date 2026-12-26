import AppKit
import SwiftUI

struct NameListView: View {
    @Environment(AppStore.self) var store
    @Environment(ItemDragSessionController.self) var itemDragSession
    @State var dragOverlay = CanvasDragOverlayModel()
    @State var renameItemID: UUID?
    @State var renameText = ""
    @State var renameFieldID = UUID()
    @State var canvasSize: CGSize = .zero
    @State var pendingDrop: CanvasPendingDrop?
    @State var rowFrames: [UUID: CGRect] = [:]

    private static let listCoordinateSpace = "nameList"

    var labelSize: CGFloat { store.state.settings.labelSize }

    private var orderedItems: [LauncherItem] {
        store.visibleItemsInReadingOrder
    }

    var body: some View {
        GeometryReader { geo in
            let size = CGSize(width: geo.size.width, height: max(0, geo.size.height - NameListMetrics.listTopInset))
            ScrollViewReader { scroller in
                ScrollView {
                    ZStack(alignment: .topLeading) {
                        WindowBackgroundDragView(
                            onClick: {
                                store.clearCanvasSelection()
                            },
                            contextMenuItems: listContextMenusBlocked ? [] : emptyListContextMenuItems,
                            onContextMenuOpen: {
                                store.clearSelectionForEmptyContextMenu()
                            },
                            onURLsDropped: { contents, point in
                                handleNameListDrop(contents, at: point)
                            },
                            itemFrames: orderedItems.compactMap { item in
                                guard let frame = rowFrames[item.id] else { return nil }
                                return .init(
                                    id: item.id,
                                    frame: frame
                                )
                            },
                            itemToolTip: { _ in "" },
                            itemContextMenuItems: { itemID in
                                guard !listContextMenusBlocked,
                                      let item = orderedItems.first(where: { $0.id == itemID }) else { return [] }
                                return LauncherItemMenus.itemMenu(for: item, store: store) {
                                    renameText = item.displayName
                                    renameFieldID = UUID()
                                    renameItemID = item.id
                                }
                            },
                            itemContextMenuBlockedRects: contextMenuBlockedRects,
                            itemDragHandling: itemDragHandling,
                            marqueeHandling: marqueeHandling
                        )
                        .frame(maxWidth: .infinity, minHeight: size.height, alignment: .topLeading)

                        VStack(alignment: .leading, spacing: NameListMetrics.rowSpacing) {
                            ForEach(orderedItems) { item in
                                NameListRowView(
                                    item: item,
                                    labelSize: labelSize,
                                    isSelected: store.selectedItemIDs.contains(item.id),
                                    iconRefreshToken: store.mainWindowShowCount
                                )
                                .opacity(itemDragSession.sourceOpacity(for: item.id))
                                .id(item.id)
                                .background {
                                    GeometryReader { rowGeo in
                                        Color.clear.preference(
                                            key: NameListRowFramesKey.self,
                                            value: [item.id: rowGeo.frame(in: .named(Self.listCoordinateSpace))]
                                        )
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, NameListMetrics.listHorizontalInset)
                        .padding(.vertical, 4)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .allowsHitTesting(false)

                        CanvasMarqueeOverlayView(model: dragOverlay)
                            .allowsHitTesting(false)

                        if store.backgroundPicker != nil {
                            Color.black.opacity(0.001)
                                .frame(maxWidth: .infinity, minHeight: size.height)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    store.backgroundPicker = nil
                                }
                        }

                        if let session = store.backgroundPicker,
                           let anchorID = backgroundPickerAnchorID(for: session.itemIDs),
                           let frame = rowFrames[anchorID] {
                            ItemBackgroundPicker(
                                selectedColor: sharedBackgroundColor(for: session.itemIDs),
                                onChange: { color in
                                    store.setItemsBackground(session.itemIDs, color: color)
                                },
                                onPickPreset: {
                                    store.backgroundPicker = nil
                                }
                            )
                            .offset(pickerOffset(for: frame, canvasSize: size))
                        }
                    }
                    .coordinateSpace(name: Self.listCoordinateSpace)
                    .frame(maxWidth: .infinity, minHeight: size.height, alignment: .topLeading)
                    .onPreferenceChange(NameListRowFramesKey.self) { rowFrames = $0 }
                }
                .onChange(of: store.selectedItemID) { _, id in
                    guard let id else { return }
                    scroller.scrollTo(id, anchor: .center)
                }
                .onChange(of: store.selectedCollection?.id) { _, _ in
                    if let id = store.selectedItemID ?? orderedItems.first?.id {
                        scroller.scrollTo(id, anchor: .top)
                    }
                }
            }
            .background {
                NameListViewportReporter { frame in
                    store.nameListScreenFrame = frame
                }
            }
            .padding(.top, NameListMetrics.listTopInset)
            .onAppear { canvasSize = size }
            .onChange(of: size) { _, newSize in canvasSize = newSize }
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
            presentOpenChoiceAlertIfNeeded()
        }
        .onChange(of: store.dismissViewModalsRequestID) { _, _ in
            renameItemID = nil
            dismissOpenChoiceSheetIfNeeded()
            discardPendingDrop()
        }
        .onDisappear {
            store.setBlockingModal(.itemOpenChoice, active: false)
            store.setBlockingModal(.itemRename, active: false)
            store.nameListScreenFrame = nil
            dragOverlay.resetExternalDrag()
        }
    }

    private var listContextMenusBlocked: Bool {
        store.isSearching || store.isPresentingBlockingUI
    }

    private var emptyListContextMenuItems: [WindowBackgroundDragView.MenuItem] {
        LauncherItemMenus.emptyCanvas(
            onAdd: { _ in store.requestGridAction(.add) },
            onPaste: { _ in store.requestGridAction(.paste) }
        )
    }

    private func backgroundPickerAnchorID(for ids: Set<UUID>) -> UUID? {
        orderedItems.last(where: { ids.contains($0.id) })?.id
    }

    private func sharedBackgroundColor(for ids: Set<UUID>) -> HexColor? {
        let colors = store.visibleItems.filter { ids.contains($0.id) }.map(\.backgroundColor)
        guard let first = colors.first else { return nil }
        return colors.allSatisfy { $0 == first } ? first : nil
    }

    private var contextMenuBlockedRects: [CGRect] {
        guard let session = store.backgroundPicker,
              let anchorID = backgroundPickerAnchorID(for: session.itemIDs),
              let frame = rowFrames[anchorID] else {
            return []
        }
        let offset = pickerOffset(for: frame, canvasSize: canvasSize)
        return [
            CGRect(
                x: offset.width,
                y: offset.height,
                width: ItemBackgroundPicker.width,
                height: ItemBackgroundPicker.height
            ),
        ]
    }

    private func pickerOffset(for frame: CGRect, canvasSize: CGSize) -> CGSize {
        let shadowBleed: CGFloat = 20
        let margin: CGFloat = 8 + shadowBleed
        let width = ItemBackgroundPicker.width
        let height = ItemBackgroundPicker.height
        var x = frame.midX - width / 2
        var y = frame.maxY + 6
        let maxX = max(margin, canvasSize.width - width - margin)
        let maxY = max(margin, canvasSize.height - height - margin)
        if y > maxY {
            y = frame.minY - height - 6
        }
        x = min(max(margin, x), maxX)
        y = min(max(margin, y), maxY)
        return CGSize(width: x, height: y)
    }

    private struct NameListRowFramesKey: PreferenceKey {
        static let defaultValue: [UUID: CGRect] = [:]
        static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
            value.merge(nextValue(), uniquingKeysWith: { $1 })
        }
    }
}
