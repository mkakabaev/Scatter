import AppKit
import Observation

/// Chrome for an in-flight canvas item `NSDraggingSession`.
/// Kept off `AppStore` so Option / pointer updates do not invalidate every subscriber.
@MainActor
@Observable
final class ItemDragSessionController {
    /// All tiles participating in the session (1 = single-item drag).
    private(set) var draggingItemIDs: Set<UUID> = []
    /// Tile under the pointer at drag start (sidebar icon-center probe; multi-drag canvas landing anchor).
    private(set) var primaryItemID: UUID?
    /// Single-item only: true for move (leave a dim ghost); false while Option-copy so the source stays full.
    /// Multi-item drags always keep sources visible (semitransparent) — this stays false.
    private(set) var hidesSource = false
    /// Sidebar collection under an in-progress item drag (drop hover). Transient; not persisted.
    private(set) var hoverCollectionID: UUID?
    /// Sidebar collection row views (icon-center hit-testing); frames are read live per probe.
    @ObservationIgnored private var collectionRowViews: [UUID: WeakCollectionRow] = [:]
    /// Mouse position relative to the primary tile origin at drag start (flipped view coords).
    @ObservationIgnored private(set) var grabOffset: CGSize = .zero
    /// Primary item hit frame size at drag start (name-list icon center uses row height).
    @ObservationIgnored private(set) var primaryItemSize: CGSize = .zero
    /// Name-list drags probe the sidebar with the list icon, not the grid tile center.
    var usesNameListIconProbe = false
    /// Last cursor in canvas drop-view coords from `draggingSession:movedTo:` (sidebar drop must
    /// reuse this — `NSEvent.mouseLocation` at mouse-up can disagree with the highlight probe).
    @ObservationIgnored private(set) var lastCursorInCanvasView: CGPoint?
    /// Cursor of the last sidebar hover probe (`movedTo` and `draggingUpdated` both ask per move).
    @ObservationIgnored private var probedCursorInCanvasView: CGPoint?
    /// Canvas drop view for icon-center → screen conversion (looked up once per session).
    @ObservationIgnored private weak var canvasDropView: NSView?
    @ObservationIgnored private var cachedGeometry: (key: GeometryKey, geometry: SnapToGrid.DragGeometry)?

    /// Inputs a `SnapToGrid.DragGeometry` was built from; any change rebuilds it.
    struct GeometryKey: Equatable {
        var stateRevision: Int
        var collectionID: UUID?
        var canvasSize: CGSize
    }

    /// Shared dim for drag sources left on the canvas (single-move ghost + multi).
    private static let sourceGhostOpacity: Double = 0.4

    /// True while a canvas item drag session is live (sidebar drop overlay hit-tests only then).
    var isActive: Bool { !draggingItemIDs.isEmpty }

    private var isMulti: Bool { draggingItemIDs.count >= 2 }

    func begin(
        itemIDs: Set<UUID>,
        primaryID: UUID,
        hideSource: Bool,
        grabOffset: CGSize,
        primaryItemSize: CGSize = .zero,
        usesNameListIconProbe: Bool = false
    ) {
        draggingItemIDs = itemIDs
        primaryItemID = primaryID
        // Multi: never use the single-item ghost flag — originals stay put at reduced opacity.
        hidesSource = itemIDs.count >= 2 ? false : hideSource
        hoverCollectionID = nil
        self.grabOffset = grabOffset
        self.primaryItemSize = primaryItemSize
        self.usesNameListIconProbe = usesNameListIconProbe
        lastCursorInCanvasView = nil
        resetSessionCaches()
    }

    func setHidesSource(_ hide: Bool) {
        guard !isMulti else { return }
        if hidesSource != hide {
            hidesSource = hide
        }
    }

    func noteCursorInCanvasView(_ cursor: CGPoint) {
        lastCursorInCanvasView = cursor
    }

    /// True when the sidebar hover for `cursor` still needs probing; false when it was just probed
    /// (then `hoverCollectionID` already holds the answer).
    func beginHoverProbe(cursorInCanvasView cursor: CGPoint) -> Bool {
        guard probedCursorInCanvasView != cursor else { return false }
        probedCursorInCanvasView = cursor
        return true
    }

    /// Drag geometry for `key`, rebuilt only when the library, collection, or canvas size changed.
    func dragGeometry(
        for key: GeometryKey,
        make: () -> SnapToGrid.DragGeometry
    ) -> SnapToGrid.DragGeometry {
        if let cachedGeometry, cachedGeometry.key == key { return cachedGeometry.geometry }
        let geometry = make()
        cachedGeometry = (key, geometry)
        return geometry
    }

    func end() {
        draggingItemIDs = []
        primaryItemID = nil
        hidesSource = false
        hoverCollectionID = nil
        grabOffset = .zero
        primaryItemSize = .zero
        usesNameListIconProbe = false
        lastCursorInCanvasView = nil
        resetSessionCaches()
    }

    private func resetSessionCaches() {
        probedCursorInCanvasView = nil
        canvasDropView = nil
        cachedGeometry = nil
    }

    func registerCollectionRow(_ view: CollectionRowFrameNSView, for id: UUID) {
        collectionRowViews[id] = WeakCollectionRow(view: view)
    }

    /// Removes `id` only while it still points at `view` (a reused row may already re-register it).
    func unregisterCollectionRow(_ view: CollectionRowFrameNSView, for id: UUID) {
        guard collectionRowViews[id]?.view === view else { return }
        collectionRowViews.removeValue(forKey: id)
    }

    /// Cross-collection sidebar destination under `point` in AppKit screen coordinates (never `openCollectionID`).
    /// Vertical gaps between rows are assigned to the nearer neighbor so drop-hover doesn’t flicker.
    /// Empty chrome above/below the list stays a miss.
    func sidebarTarget(
        atScreenPoint point: CGPoint,
        orderedCollectionIDs: [UUID],
        excluding openCollectionID: UUID?
    ) -> UUID? {
        guard let id = collectionID(atScreenPoint: point, orderedCollectionIDs: orderedCollectionIDs),
              id != openCollectionID
        else { return nil }
        return id
    }

    private func collectionID(atScreenPoint point: CGPoint, orderedCollectionIDs: [UUID]) -> UUID? {
        let frames: [(id: UUID, frame: CGRect)] = orderedCollectionIDs.compactMap { id in
            guard let view = collectionRowViews[id]?.view,
                  view.collectionID == id,
                  let frame = view.screenFrame
            else { return nil }
            return (id, frame)
        }
        return Self.collectionID(atScreenPoint: point, rowFrames: frames)
    }

    /// Row hit for `point` given visible row screen frames in list order (top first).
    static func collectionID(atScreenPoint point: CGPoint, rowFrames frames: [(id: UUID, frame: CGRect)]) -> UUID? {
        guard !frames.isEmpty else { return nil }

        for entry in frames where entry.frame.contains(point) {
            return entry.id
        }

        guard let minX = frames.map(\.frame.minX).min(),
              let maxX = frames.map(\.frame.maxX).max(),
              point.x >= minX, point.x <= maxX
        else { return nil }

        // AppKit screen Y grows upward — “above” a row is larger Y.
        for index in frames.indices {
            let frame = frames[index].frame
            let top = index == 0
                ? frame.maxY
                : (frames[index - 1].frame.minY + frame.maxY) / 2
            let bottom = index == frames.count - 1
                ? frame.minY
                : (frame.minY + frames[index + 1].frame.maxY) / 2
            if point.y <= top, point.y >= bottom {
                return frames[index].id
            }
        }
        return nil
    }

    /// Updates the hovered sidebar collection. Returns `true` when the value changed.
    @discardableResult
    func setHoverCollection(_ id: UUID?) -> Bool {
        guard hoverCollectionID != id else { return false }
        hoverCollectionID = id
        return true
    }

    func clearHoverCollection() {
        guard hoverCollectionID != nil else { return }
        hoverCollectionID = nil
    }

    func pruneHoverCollection(validIDs: Set<UUID>) {
        guard let id = hoverCollectionID, !validIDs.contains(id) else { return }
        hoverCollectionID = nil
    }

    /// Opacity for a canvas tile while this session is active (`1` when not a drag source).
    func sourceOpacity(for itemID: UUID) -> Double {
        guard draggingItemIDs.contains(itemID) else { return 1 }
        if isMulti { return Self.sourceGhostOpacity }
        return hidesSource ? Self.sourceGhostOpacity : 1
    }

    /// Primary tile top-left in canvas drop-view coordinates (unclamped — may be negative over the sidebar).
    func tileOrigin(forCursorInCanvasView cursor: CGPoint) -> CGPoint {
        CGPoint(x: cursor.x - grabOffset.width, y: cursor.y - grabOffset.height)
    }

    /// Dragged item icon center in AppKit screen coordinates (same space as collection row frames).
    /// Uses the primary (grabbed) tile so multi-drags keep a stable sidebar probe.
    func iconCenterScreenPoint(
        cursorInCanvasView: CGPoint,
        settings: AppState.Settings
    ) -> CGPoint? {
        guard isActive else { return nil }
        let origin = tileOrigin(forCursorInCanvasView: cursorInCanvasView)
        let iconLocal = usesNameListIconProbe
            ? NameListMetrics.iconCenter(
                forRowOrigin: origin,
                rowHeight: primaryItemSize.height,
                labelSize: CGFloat(settings.labelSize)
            )
            : SnapToGrid.iconCenter(forTileOrigin: origin, settings: settings)
        return convertCanvasPointToScreen(iconLocal)
    }

    private func convertCanvasPointToScreen(_ point: CGPoint) -> CGPoint? {
        if canvasDropView?.window?.isVisible != true {
            canvasDropView = LauncherWindow.visible.flatMap {
                WindowBackgroundDragView.Host.canvasDropTarget(in: $0.contentView)
            }
        }
        guard let view = canvasDropView, let window = view.window else { return nil }
        return window.convertPoint(toScreen: view.convert(point, to: nil))
    }

    /// Icon center using the last drag-move cursor (same probe as sidebar highlight).
    /// Falls back to `cursorScreenPoint` / mouse only when no move has been recorded yet.
    func iconCenterScreenPoint(
        settings: AppState.Settings,
        cursorScreenPoint: CGPoint? = nil
    ) -> CGPoint? {
        if let lastCursorInCanvasView {
            return iconCenterScreenPoint(cursorInCanvasView: lastCursorInCanvasView, settings: settings)
        }
        let screen = cursorScreenPoint ?? NSEvent.mouseLocation
        guard let cursorInView = WindowBackgroundDragView.convertScreenPointToCanvas(screen) else {
            return nil
        }
        return iconCenterScreenPoint(cursorInCanvasView: cursorInView, settings: settings)
    }
}

private struct WeakCollectionRow {
    weak var view: CollectionRowFrameNSView?
}
