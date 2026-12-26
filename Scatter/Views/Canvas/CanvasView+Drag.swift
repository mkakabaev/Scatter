import AppKit
import Observation
import SwiftUI

/// Isolated drag grid / drop target chrome state.
/// `@Observable` ensures only the tiny overlay views subscribe — `CanvasView.body` (and its tile
/// list / AppKit drop hosts) never re-evaluate as the pointer moves across cells.
@MainActor
@Observable
final class CanvasDragOverlayModel {
    private(set) var showsDragGrid = false
    /// Last non-empty drop targets — kept while fading out so they can animate.
    private(set) var animatedDropTargetFrames: [CGRect] = []
    private(set) var dropTargetVisible = false
    /// Empty-canvas selection box in canvas coordinates; `nil` when none.
    private(set) var marqueeRect: CGRect?

    /// `nil` = no item drag in the drag grid area; empty = drag grid without a drop target.
    @ObservationIgnored private var dropTargetFrames: [CGRect]?
    /// Finder/browser drags over this canvas. A depth covers the back drop view and the
    /// pass-through overlay both reporting enter/exit for one drag.
    @ObservationIgnored private var externalDropDepth = 0
    /// Latest requested targets (including coalesced `.eventTracking` updates).
    @ObservationIgnored private var desiredDropTargetFrames: [CGRect]?
    @ObservationIgnored private var hasScheduledDropTargetApply = false

    private static let dropTargetAnimation = Animation.easeInOut(duration: 0.15)

    /// Drag tracking runs in `.eventTracking` — coalesce onto the main actor so the drag grid
    /// paints mid-drag without spawning a Task or mutating state on unchanged pointer moves.
    func publishDropTargets(_ frames: [CGRect]?) {
        guard desiredDropTargetFrames != frames else { return }
        desiredDropTargetFrames = frames
        if RunLoop.current.currentMode == .eventTracking {
            guard !hasScheduledDropTargetApply else { return }
            hasScheduledDropTargetApply = true
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.hasScheduledDropTargetApply = false
                self.applyDropTargets(self.desiredDropTargetFrames)
            }
        } else {
            applyDropTargets(frames)
        }
    }

    func setMarqueeRect(_ rect: CGRect?) {
        guard marqueeRect != rect else { return }
        marqueeRect = rect
    }

    func noteExternalDrag(_ active: Bool) {
        let next = max(0, externalDropDepth + (active ? 1 : -1))
        guard externalDropDepth != next else { return }
        externalDropDepth = next
        syncShowsDragGrid()
    }

    func resetExternalDrag() {
        guard externalDropDepth != 0 else { return }
        externalDropDepth = 0
        syncShowsDragGrid()
    }

    private func applyDropTargets(_ frames: [CGRect]?) {
        if dropTargetFrames != frames {
            dropTargetFrames = frames
            syncShowsDragGrid()
        }
        if let frames, !frames.isEmpty {
            // Cell hops snap; only opacity is animated for appear / disappear.
            if animatedDropTargetFrames != frames {
                animatedDropTargetFrames = frames
            }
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

    private func syncShowsDragGrid() {
        let next = dropTargetFrames != nil || externalDropDepth > 0
        if showsDragGrid != next {
            showsDragGrid = next
        }
    }
}

/// Drag grid: canvas item drag once the grabbed icon center is in the drag grid area
/// (including the source cell), and during Finder/browser drags. Observes only `showsDragGrid`.
struct CanvasDragGridOverlayView: View {
    let model: CanvasDragOverlayModel
    let items: [LauncherItem]
    let settings: AppState.Settings
    let canvasSize: CGSize
    @Environment(\.surface) private var surface

    var body: some View {
        let visible = model.showsDragGrid
        let lineColor = surface.palette.hairline
        Canvas { context, _ in
            let lines = SnapToGrid.dragGridLines(items: items, settings: settings, canvasSize: canvasSize)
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
        .opacity(visible ? 1 : 0)
        .animation(.easeInOut(duration: 0.15), value: visible)
    }
}

/// Drop targets (dashed, one per dragged tile). Only this view updates when hopping between cells.
struct CanvasDropTargetOverlayView: View {
    let model: CanvasDragOverlayModel

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(model.animatedDropTargetFrames.enumerated()), id: \.offset) { _, frame in
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.accentColor.opacity(0.85), style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.accentColor.opacity(0.14))
                    )
                    .frame(width: frame.width, height: frame.height)
                    .offset(x: frame.minX, y: frame.minY)
            }
        }
        .opacity(model.dropTargetVisible ? 1 : 0)
    }
}

/// Empty-canvas selection box. Only this view updates as the pointer moves.
struct CanvasMarqueeOverlayView: View {
    let model: CanvasDragOverlayModel

    var body: some View {
        if let rect = model.marqueeRect {
            Rectangle()
                .fill(Color.accentColor.opacity(0.14))
                .overlay(Rectangle().strokeBorder(Color.accentColor.opacity(0.85), lineWidth: 1))
                .frame(width: rect.width, height: rect.height)
                .offset(x: rect.minX, y: rect.minY)
        }
    }
}

extension CanvasView {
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
            onItemClick: { itemID, flags in
                guard let item = store.visibleItems.first(where: { $0.id == itemID }) else { return }
                handleClick(item, modifierFlags: flags)
            },
            allowsItemPointer: { !store.isPresentingBlockingUI },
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
                publishDropTargets(nil)
                itemDragSession.end()
            },
            onExternalDelete: { itemIDs in
                store.removeItems(itemIDs)
            },
            onInternalDragUpdated: { itemIDs, cursorInView, _ in
                updateInternalCanvasDrag(itemIDs: itemIDs, cursorInView: cursorInView)
            },
            onInternalDragExited: {
                publishDropTargets(nil)
            },
            onInternalDrop: { itemIDs, cursorInView, isCopy in
                guard !store.isPresentingBlockingUI else {
                    Feedback.somethingWentWrong()
                    return false
                }
                return commitInternalCanvasDrop(itemIDs: itemIDs, cursorInView: cursorInView, isCopy: isCopy)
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
        if itemDragSession.setHoverCollection(dest) {
            // Crossing into another collection clears canvas selection (same as a collection switch).
            store.clearCanvasSelection()
        }
        return dest
    }

    /// Prefer the highlighted collection (matches what the user sees) over a fresh probe.
    private func sidebarDropDestination(
        cursorInView: CGPoint? = nil,
        cursorScreenPoint: CGPoint? = nil
    ) -> UUID? {
        if let highlighted = itemDragSession.hoverCollectionID {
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
        return itemDragSession.sidebarTarget(
            atScreenPoint: icon,
            orderedCollectionIDs: store.sortedCollections.map(\.id),
            excluding: store.selectedCollection?.id
        )
    }

    /// Snap UI when the grabbed icon center is in the drag grid area (and not over another collection).
    /// Multi-item drags show one drop target per dragged tile (`SnapToGrid.groupDropTargetFrames`).
    private func updateInternalCanvasDrag(itemIDs: Set<UUID>, cursorInView: CGPoint) -> Bool {
        if syncItemDragSidebarHover(cursorInView: cursorInView) != nil {
            publishDropTargets(nil)
            return true
        }
        guard let primaryID = dragPrimaryID(in: itemIDs) else {
            publishDropTargets(nil)
            return false
        }
        let proposed = tileOrigin(forCursor: cursorInView)
        guard let collection = store.selectedCollection else {
            publishDropTargets(nil)
            return false
        }
        let geometry = dragGeometry(for: collection)
        guard isIconCenterInDragGridArea(forTileOrigin: proposed, geometry: geometry) else {
            publishDropTargets(nil)
            return false
        }
        // Empty when the landing is the tiles’ own cells — still publish so the drag grid
        // shows after a small drag shift; drop targets only draw for real frames.
        let frames: [CGRect]
        if itemIDs.count >= 2 {
            frames = SnapToGrid.groupDropTargetFrames(
                primaryID: primaryID,
                itemIDs: itemIDs,
                proposed: proposed,
                items: collection.items,
                settings: store.state.settings,
                canvasSize: canvasSize,
                geometry: geometry
            )
        } else {
            let frame = SnapToGrid.dropTargetFrame(
                itemID: primaryID,
                proposed: proposed,
                items: collection.items,
                settings: store.state.settings,
                canvasSize: canvasSize,
                geometry: geometry
            )
            frames = frame == .null ? [] : [frame]
        }
        publishDropTargets(frames)
        return !frames.isEmpty
    }

    private func commitInternalCanvasDrop(itemIDs: Set<UUID>, cursorInView: CGPoint, isCopy: Bool) -> Bool {
        let proposed = tileOrigin(forCursor: cursorInView)
        if let dest = sidebarDropDestination(cursorInView: cursorInView) {
            let committed: Bool
            if isCopy {
                committed = store.copyItems(itemIDs, toCollection: dest)
            } else {
                store.moveItems(itemIDs, toCollection: dest)
                committed = store.selectedCollection?.id == dest
            }
            publishDropTargets(nil)
            return committed
        }
        guard let primaryID = dragPrimaryID(in: itemIDs) else { return false }
        guard let collection = store.selectedCollection else { return false }
        let geometry = dragGeometry(for: collection)
        guard isIconCenterInDragGridArea(forTileOrigin: proposed, geometry: geometry) else { return false }
        let committed = itemIDs.count >= 2
            ? commitGroupCanvasDrop(itemIDs, primaryID: primaryID, proposed: proposed, isCopy: isCopy)
            : commitSingleCanvasDrop(primaryID, proposed: proposed, collection: collection, geometry: geometry, isCopy: isCopy)
        publishDropTargets(nil)
        guard committed else { return false }
        // Insert may shift tiles past the canvas; grow so they stay visible. Do not shrink.
        expandWindowToFitContent()
        return true
    }

    private func commitSingleCanvasDrop(
        _ itemID: UUID,
        proposed: CGPoint,
        collection: AppState.Collection,
        geometry: SnapToGrid.DragGeometry,
        isCopy: Bool
    ) -> Bool {
        // Same cell as the source (or unresolvable): do not move/copy — leave in place.
        let frame = SnapToGrid.dropTargetFrame(
            itemID: itemID,
            proposed: proposed,
            items: collection.items,
            settings: store.state.settings,
            canvasSize: canvasSize,
            geometry: geometry
        )
        guard frame != .null else { return false }
        if isCopy {
            return store.copyItem(itemID, toPoint: proposed, canvasSize: canvasSize)
        }
        store.finalizeItemPlacement(itemID, at: proposed, canvasSize: canvasSize)
        return true
    }

    /// No-op landings (every tile on its own cell) are rejected inside the store calls.
    private func commitGroupCanvasDrop(_ itemIDs: Set<UUID>, primaryID: UUID, proposed: CGPoint, isCopy: Bool) -> Bool {
        if isCopy {
            return store.copyItems(itemIDs, primaryID: primaryID, toPoint: proposed, canvasSize: canvasSize)
        }
        return store.finalizeItemsPlacement(itemIDs, primaryID: primaryID, at: proposed, canvasSize: canvasSize)
    }

    /// Grabbed tile of the live session (sole id for a single-item drag).
    private func dragPrimaryID(in itemIDs: Set<UUID>) -> UUID? {
        if itemIDs.count == 1 { return itemIDs.first }
        guard let primary = itemDragSession.primaryItemID, itemIDs.contains(primary) else { return nil }
        return primary
    }

    private func publishDropTargets(_ frames: [CGRect]?) {
        dragOverlay.publishDropTargets(frames)
    }

    func noteExternalDrag(_ active: Bool) {
        dragOverlay.noteExternalDrag(active)
    }

    /// Items don't change mid-drag; rebuilt only when the library or canvas size does.
    private func dragGeometry(for collection: AppState.Collection) -> SnapToGrid.DragGeometry {
        let key = ItemDragSessionController.GeometryKey(
            stateRevision: store.stateRevision,
            collectionID: collection.id,
            canvasSize: canvasSize
        )
        return itemDragSession.dragGeometry(for: key) {
            SnapToGrid.DragGeometry(items: collection.items, settings: store.state.settings, canvasSize: canvasSize)
        }
    }

    private func isIconCenterInDragGridArea(forTileOrigin topLeft: CGPoint, geometry: SnapToGrid.DragGeometry) -> Bool {
        guard geometry.dragGridArea != .null else { return false }
        return geometry.dragGridArea.contains(SnapToGrid.iconCenter(forTileOrigin: topLeft, settings: store.state.settings))
    }
}
