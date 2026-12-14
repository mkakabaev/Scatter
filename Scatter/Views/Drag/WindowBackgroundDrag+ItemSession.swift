import AppKit

extension WindowBackgroundDragNSView {
    // MARK: - NSDraggingSource

    func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        if context == .withinApplication {
            return [.move, .copy]
        }
        // Outside: never `.move`. Apps / unresolved → Trash-only; others also `.copy`.
        return activeItemDragAllowsExternalCopy ? [.copy, .delete] : [.delete]
    }

    func draggingSession(_ session: NSDraggingSession, movedTo screenPoint: NSPoint) {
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
        let deletedID = (operation == .delete) ? activeItemDragID : nil
        activeItemDragID = nil
        activeItemDragAllowsExternalCopy = false
        if let cleanup = activeDragEndCleanup {
            activeDragEndCleanup = nil
            pendingDragTempCleanups.append(cleanup)
            schedulePendingDragTempSafetyCleanup()
        }
        if let deletedID {
            Feedback.draggedToTrash()
            itemDragHandling?.onExternalDelete(deletedID)
        }
        itemDragHandling?.onSessionEnded()
    }

    /// Drop temps from prior sessions before creating new ones.
    func flushPendingDragTempCleanups() {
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

    /// Walk every launcher window’s canvas drop view and delete deferred paste/webloc temps.
    static func flushAllDragTempsForTerminate() {
        for window in NSApp.windows {
            canvasDropTarget(in: window.contentView)?.flushDragTempsForTerminate()
        }
    }

    func schedulePendingDragTempSafetyCleanup() {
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
        /// Past threshold while multi-selecting: mouseUp is a no-op (not a click/open).
        var suppressedMultiDrag = false

        window.trackEvents(
            matching: [.leftMouseDragged, .leftMouseUp],
            timeout: NSEvent.foreverDuration,
            mode: .eventTracking
        ) { tracked, stop in
            guard let tracked else { return }
            if tracked.type == .leftMouseUp {
                if !beganSession, !suppressedMultiDrag {
                    DispatchQueue.main.async { handling.onItemClick(itemID) }
                }
                stop.pointee = true
                return
            }
            if beganSession || suppressedMultiDrag { return }
            let dx = tracked.locationInWindow.x - start.x
            let dy = tracked.locationInWindow.y - start.y
            guard hypot(dx, dy) >= self.dragThreshold else { return }
            // Multi-select: no reposition drag — ignore the press once it becomes a drag.
            if handling.isMultiSelecting() {
                suppressedMultiDrag = true
                return
            }
            beganSession = true
            self.beginItemDraggingSession(itemID: itemID, event: event, handling: handling)
            stop.pointee = true
        }
    }

    func beginItemDraggingSession(
        itemID: UUID,
        event: NSEvent,
        handling: WindowBackgroundDragView.ItemDragHandling
    ) {
        guard let frame = itemFrames.first(where: { $0.id == itemID })?.frame else { return }
        let mouse = convert(event.locationInWindow, from: nil)
        let grabOffset = CGSize(width: mouse.x - frame.minX, height: mouse.y - frame.minY)
        let hideSource = !NSEvent.modifierFlags.contains(.option)
        handling.onSessionBegan(itemID, hideSource, grabOffset)

        flushPendingDragTempCleanups()
        let writer = handling.makeDragWriter(itemID)
        activeItemDragID = itemID
        activeItemDragAllowsExternalCopy = writer.allowsExternalCopy
        activeDragEndCleanup = writer.cleanupAfterDrag

        let draggingItem = NSDraggingItem(pasteboardWriter: writer.pasteboardWriter)
        draggingItem.draggingFrame = frame
        let image = handling.dragImage(itemID)
        // Custom key (not `.icon`): Finder’s `updateDraggingItemsForDrag` replaces
        // the standard icon component with the file’s Finder glyph on Desktop hover.
        draggingItem.imageComponentsProvider = {
            guard let image else { return [] }
            let component = NSDraggingImageComponent(key: Self.itemDragImageComponentKey)
            component.contents = image
            component.frame = CGRect(origin: .zero, size: frame.size)
            return [component]
        }
        beginDraggingSession(with: [draggingItem], event: event, source: self)
    }
}
