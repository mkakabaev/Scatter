import AppKit
import SwiftUI

extension CanvasView {
    var showsDragGrid: Bool {
        dropTargetFrame != nil || externalDropDepth > 0
    }

    var itemDragHandling: WindowBackgroundDragView.ItemDragHandling {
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
    func dragItemIDs(startingFrom pressedID: UUID) -> [UUID] {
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

    func noteExternalDrag(_ active: Bool) {
        externalDropDepth = max(0, externalDropDepth + (active ? 1 : -1))
    }

    /// Pale lattice of snap cells: single-item canvas drag once the icon is in the lattice
    /// (including the source cell), and during Finder/browser drags. Dashed target is separate.
    var dragGridOverlay: some View {
        let lineColor = store.state.settings.backgroundColor.nsColor.surfaceHairline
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
}
