import AppKit
import SwiftUI

extension NameListView {
    var marqueeHandling: WindowBackgroundDragView.MarqueeHandling {
        WindowBackgroundDragView.MarqueeHandling(
            selection: { store.selectedItemIDs },
            setSelection: { store.replaceCanvasSelection($0) },
            showBox: { dragOverlay.setMarqueeRect($0) }
        )
    }

    var itemDragHandling: WindowBackgroundDragView.ItemDragHandling {
        WindowBackgroundDragView.ItemDragHandling(
            dragItemIDs: { pressedID in
                dragItemIDs(startingFrom: pressedID)
            },
            onItemClick: { itemID, flags, clickCount in
                guard let item = store.visibleItems.first(where: { $0.id == itemID }) else { return }
                handleNameListClick(item, modifierFlags: flags, clickCount: clickCount)
            },
            allowsItemPointer: { !store.isPresentingBlockingUI },
            dragImage: { itemID in
                guard let item = store.findItem(itemID) else { return nil }
                return ItemDragImage.nameListSnapshot(
                    item: item,
                    labelSize: labelSize,
                    canvasBackground: store.state.settings.backgroundColor,
                    size: rowFrames[itemID]?.size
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
                    grabOffset: grabOffset,
                    primaryItemSize: rowFrames[primaryID]?.size ?? .zero,
                    usesNameListIconProbe: true
                )
            },
            onHideSourceChanged: { hide in
                itemDragSession.setHidesSource(hide)
            },
            onSessionEnded: {
                itemDragSession.end()
            },
            onExternalDelete: { itemIDs in
                store.removeItems(itemIDs)
            },
            onInternalDragUpdated: { _, cursorInView, _ in
                syncItemDragSidebarHover(cursorInView: cursorInView) != nil
            },
            onInternalDragExited: {},
            onInternalDrop: { itemIDs, cursorInView, isCopy in
                guard !store.isPresentingBlockingUI else {
                    Feedback.somethingWentWrong()
                    return false
                }
                if let dest = sidebarDropDestination(cursorInView: cursorInView) {
                    if isCopy {
                        return store.copyItems(itemIDs, toCollection: dest)
                    }
                    store.moveItems(itemIDs, toCollection: dest)
                    return store.selectedCollection?.id == dest
                }
                // Rearrange / Option-clone on the same collection needs the grid.
                store.setCanvasViewMode(.grid)
                Feedback.somethingWentWrong()
                return false
            },
            onDragMovedInView: { cursorInView in
                syncItemDragSidebarHover(cursorInView: cursorInView)
            },
            onSidebarHoverCommit: { itemIDs, isCopy in
                guard !store.isPresentingBlockingUI else {
                    Feedback.somethingWentWrong()
                    return false
                }
                guard let dest = itemDragSession.hoverCollectionID else { return false }
                if isCopy {
                    return store.copyItems(itemIDs, toCollection: dest)
                }
                store.moveItems(itemIDs, toCollection: dest)
                return store.selectedCollection?.id == dest
            }
        )
    }

    func dragItemIDs(startingFrom pressedID: UUID) -> [UUID] {
        let selected = store.selectedItemIDs
        guard selected.contains(pressedID), selected.count >= 2 else { return [pressedID] }
        let ordered = store.visibleItemsInReadingOrder.filter { selected.contains($0.id) }.map(\.id)
        return [pressedID] + ordered.filter { $0 != pressedID }
    }

    func handleNameListClick(_ item: LauncherItem, modifierFlags: NSEvent.ModifierFlags, clickCount: Int) {
        suppressSelectionScroll = true
        Task { @MainActor in
            suppressSelectionScroll = false
        }
        let keep = CanvasView.clickKeepsWindow(for: modifierFlags)
        switch CanvasView.clickIntent(for: modifierFlags) {
        case .reveal:
            store.setCanvasSelection(item.id)
            LauncherOpen.reveal(item, store: store, policy: .explicit(keep))
        case .toggleMembership:
            store.toggleItemSelection(item.id)
        case .open:
            store.setCanvasSelection(item.id)
            guard clickCount >= 2 else { return }
            LauncherOpen.open(item, store: store, policy: .explicit(keep))
        }
    }

    @discardableResult
    private func syncItemDragSidebarHover(cursorInView: CGPoint) -> UUID? {
        itemDragSession.noteCursorInCanvasView(cursorInView)
        guard itemDragSession.beginHoverProbe(cursorInCanvasView: cursorInView) else {
            return itemDragSession.hoverCollectionID
        }
        guard itemDragSession.isActive,
              let icon = itemDragSession.iconCenterScreenPoint(
                cursorInCanvasView: cursorInView,
                settings: store.state.settings
              ),
              let dest = itemDragSession.sidebarTarget(
                atScreenPoint: icon,
                orderedCollectionIDs: store.sortedCollections.map(\.id),
                excluding: store.selectedCollection?.id
              )
        else {
            itemDragSession.clearHoverCollection()
            return nil
        }
        _ = itemDragSession.setHoverCollection(dest)
        return dest
    }

    private func sidebarDropDestination(cursorInView: CGPoint) -> UUID? {
        if let highlighted = itemDragSession.hoverCollectionID {
            return highlighted
        }
        guard let icon = itemDragSession.iconCenterScreenPoint(
            cursorInCanvasView: cursorInView,
            settings: store.state.settings
        ) else { return nil }
        return itemDragSession.sidebarTarget(
            atScreenPoint: icon,
            orderedCollectionIDs: store.sortedCollections.map(\.id),
            excluding: store.selectedCollection?.id
        )
    }
}
