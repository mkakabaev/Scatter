import AppKit

extension WindowBackgroundDragView.Host {
    // MARK: - NSDraggingSource

    func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        if context == .withinApplication {
            return [.move, .copy]
        }
        // AppKit asks for the outside mask at `beginDraggingSession`, while the cursor is
        // still inside Scatter. Stamp only after the drag has actually left the launcher.
        stampWeblocIconsIfDragLeftApp()
        // Outside: never `.move`. Apps / unresolved → Trash-only; others also `.copy`.
        return activeItemDragAllowsExternalCopy ? [.copy, .delete] : [.delete]
    }

    func draggingSession(_ session: NSDraggingSession, movedTo screenPoint: NSPoint) {
        // Finder may inspect the webloc before a later outside-mask query. Stamp as soon as
        // the cursor leaves the launcher window; do not wait for drop / `endedAt`.
        stampWeblocIconsIfDragLeftApp(screenPoint: screenPoint)
        let hideSource = !NSEvent.modifierFlags.contains(.option)
        itemDragHandling?.onHideSourceChanged(hideSource)
        guard let window, let handling = itemDragHandling else { return }
        let windowPoint = window.convertPoint(fromScreen: screenPoint)
        let cursorInView = convert(windowPoint, from: nil)
        handling.onDragMovedInView(cursorInView)
    }

    func draggingSession(
        _ session: NSDraggingSession,
        endedAt screenPoint: NSPoint,
        operation: NSDragOperation
    ) {
        let draggedIDs = activeItemDragIDs
        let deletedIDs = (operation == .delete) ? draggedIDs : []
        activeItemDragIDs = []
        activeItemDragAllowsExternalCopy = false
        activeWeblocIconStamps = []
        activeWeblocIconPreparations = []
        didStampWeblocIconsForSession = false
        if let cleanup = activeDragEndCleanup {
            activeDragEndCleanup = nil
            pendingDragTempCleanups.append(cleanup)
            schedulePendingDragTempSafetyCleanup()
        }
        if !deletedIDs.isEmpty {
            Feedback.draggedToTrash()
            itemDragHandling?.onExternalDelete(deletedIDs)
        } else if operation.isEmpty, !draggedIDs.isEmpty, !Self.sessionEndedByCancel() {
            // No AppKit destination (cursor in a gap / outside row bounds) while icon-center
            // highlight may still be valid — especially with a bottom-edge grab.
            let isCopy = NSEvent.modifierFlags.contains(.option)
            _ = itemDragHandling?.onSidebarHoverCommit?(draggedIDs, isCopy)
        }
        itemDragHandling?.onSessionEnded()
    }

    /// Apply URL webloc favicons once per session, before Finder copies the temp files.
    private func stampWeblocIconsIfNeeded() {
        guard !didStampWeblocIconsForSession else { return }
        didStampWeblocIconsForSession = true
        activeWeblocIconStamps.forEach { $0() }
    }

    /// True when `screenPoint` (or the current mouse) is outside the launcher window.
    private func dragHasLeftLauncher(screenPoint: NSPoint? = nil) -> Bool {
        guard let window else { return false }
        let point = screenPoint ?? NSEvent.mouseLocation
        return !window.frame.contains(point)
    }

    private func stampWeblocIconsIfDragLeftApp(screenPoint: NSPoint? = nil) {
        guard dragHasLeftLauncher(screenPoint: screenPoint) else { return }
        stampWeblocIconsIfNeeded()
    }

    /// Escape also ends the session with no operation, but inside AppKit's drag loop — local key
    /// monitors never see it. A real drop ends on mouse-up; a cancel ends on the key with the button held.
    /// Only sound while the session ends without a slide-back animation (`beginItemDraggingSession`).
    private static func sessionEndedByCancel() -> Bool {
        if NSApp.currentEvent?.type == .keyDown { return true }
        return NSEvent.pressedMouseButtons & 1 != 0
    }

    /// Drop temps from prior sessions before creating new ones.
    private func flushPendingDragTempCleanups() {
        pendingDragTempSafetyWorkItem?.cancel()
        pendingDragTempSafetyWorkItem = nil
        let pending = pendingDragTempCleanups
        pendingDragTempCleanups = []
        pending.forEach { $0() }
    }

    /// Quit path: also fold in the in-flight session cleanup (drag may not have ended).
    func flushDragTempsForTerminate() {
        if let cleanup = activeDragEndCleanup {
            activeDragEndCleanup = nil
            pendingDragTempCleanups.append(cleanup)
        }
        flushPendingDragTempCleanups()
    }

    private func schedulePendingDragTempSafetyCleanup() {
        pendingDragTempSafetyWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.flushPendingDragTempCleanups()
        }
        pendingDragTempSafetyWorkItem = work
        DispatchQueue.main.asyncAfter(
            deadline: .now() + Self.dragTempSafetyCleanupDelay,
            execute: work
        )
    }

    func trackItemPointer(
        event: NSEvent,
        itemID: UUID,
        handling: WindowBackgroundDragView.ItemDragHandling
    ) {
        guard let window else { return }
        let start = event.locationInWindow
        var beganSession = false

        window.trackEvents(
            matching: [.leftMouseDragged, .leftMouseUp],
            timeout: NSEvent.foreverDuration,
            mode: .eventTracking
        ) { tracked, stop in
            guard let tracked else { return }
            if tracked.type == .leftMouseUp {
                if !beganSession {
                    let flags = tracked.modifierFlags
                    let clickCount = tracked.clickCount
                    DispatchQueue.main.async { handling.onItemClick(itemID, flags, clickCount) }
                }
                stop.pointee = true
                return
            }
            if beganSession { return }
            let dx = tracked.locationInWindow.x - start.x
            let dy = tracked.locationInWindow.y - start.y
            guard hypot(dx, dy) >= self.dragThreshold else { return }
            beganSession = true
            self.beginItemDraggingSession(itemID: itemID, event: event, handling: handling)
            stop.pointee = true
        }
    }

    /// Snapshot point size when it is usable; otherwise the hit-frame size.
    nonisolated private static func dragPreviewSize(image: NSImage?, fallback: CGSize) -> CGSize {
        guard let image else { return fallback }
        let size = image.size
        guard size.width > 0, size.height > 0 else { return fallback }
        return size
    }

    /// Built outside the main actor: AppKit may call the provider from the same concurrent queue it
    /// uses to lay out many dragging items, where a main-actor closure would trap.
    nonisolated private static func imageComponentsProvider(
        image: NSImage?,
        size: CGSize
    ) -> () -> [NSDraggingImageComponent] {
        {
            guard let image else { return [] }
            let component = NSDraggingImageComponent(key: .icon)
            component.contents = image
            component.frame = CGRect(origin: .zero, size: size)
            return [component]
        }
    }

    private func beginItemDraggingSession(
        itemID: UUID,
        event: NSEvent,
        handling: WindowBackgroundDragView.ItemDragHandling
    ) {
        guard let primaryFrame = itemFrames.first(where: { $0.id == itemID })?.frame else { return }
        var ids = handling.dragItemIDs(itemID)
        if ids.isEmpty { ids = [itemID] }
        if !ids.contains(itemID) { ids.insert(itemID, at: 0) }

        let mouse = convert(event.locationInWindow, from: nil)
        let grabOffset = CGSize(width: mouse.x - primaryFrame.minX, height: mouse.y - primaryFrame.minY)
        // Multi keeps sources dim; single leaves a dim ghost unless Option (full opacity).
        let hideSource = ids.count < 2 && !NSEvent.modifierFlags.contains(.option)
        handling.onSessionBegan(Set(ids), itemID, hideSource, grabOffset)

        flushPendingDragTempCleanups()

        var draggingItems: [NSDraggingItem] = []
        var cleanups: [() -> Void] = []
        var stamps: [() -> Void] = []
        var preparations: [() -> Void] = []
        var allowsExternalCopy = false

        for id in ids {
            guard let frame = itemFrames.first(where: { $0.id == id })?.frame else { continue }
            let writer = handling.makeDragWriter(id)
            if writer.allowsExternalCopy { allowsExternalCopy = true }
            if let cleanup = writer.cleanupAfterDrag {
                cleanups.append(cleanup)
            }
            if let stamp = writer.stampWeblocIcon {
                stamps.append(stamp)
            }
            if let prepare = writer.beginWeblocIconPreparation {
                preparations.append(prepare)
            }
            let draggingItem = NSDraggingItem(pasteboardWriter: writer.pasteboardWriter)
            let image = handling.dragImage(id)
            // Hit frames are the row item rect (tallest sibling). Preview uses the snapshot’s
            // painted size so a short title keeps its proportions.
            let previewSize = Self.dragPreviewSize(image: image, fallback: frame.size)
            draggingItem.draggingFrame = CGRect(origin: frame.origin, size: previewSize)
            draggingItem.imageComponentsProvider = Self.imageComponentsProvider(
                image: image,
                size: previewSize
            )
            draggingItems.append(draggingItem)
        }

        guard !draggingItems.isEmpty else {
            handling.onSessionEnded()
            return
        }

        activeItemDragIDs = Set(ids)
        activeItemDragAllowsExternalCopy = allowsExternalCopy
        activeWeblocIconStamps = stamps
        activeWeblocIconPreparations = preparations
        didStampWeblocIconsForSession = false
        activeDragEndCleanup = cleanups.isEmpty ? nil : {
            cleanups.forEach { $0() }
        }

        let session = beginDraggingSession(with: draggingItems, event: event, source: self)
        // `endedAt` must run at the mouse-up / Escape itself (`sessionEndedByCancel`): after a
        // slide-back the button may already be up on a cancel, which would commit the hover.
        session.animatesToStartingPositionsOnCancelOrFail = false
        // Prep after the session is up so drag lift does not wait on icns packing.
        activeWeblocIconPreparations.forEach { $0() }
    }
}
