import AppKit

extension WindowBackgroundDragView.Host {
    // MARK: - Dragging destination

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        clearAcceptCache()
        return draggingUpdated(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let itemIDs = cachedInternalItemIDs(for: sender)
        if !itemIDs.isEmpty {
            return updateInternalDrag(sender, itemIDs: itemIDs)
        }
        let operation: NSDragOperation = canAcceptExternal(sender) ? .copy : []
        // Snapshot restore is not tile ingest — keep the pale lattice off.
        let showLattice = operation == .copy && !isLibrarySnapshotDrag(sender)
        setExternalDragActive(showLattice)
        setInternalDragActive(false)
        return operation
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        clearAcceptCache()
        setExternalDragActive(false)
        if internalDragActive {
            setInternalDragActive(false)
            itemDragHandling?.onInternalDragExited()
        }
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        clearAcceptCache()
        setExternalDragActive(false)
        // Do not clear snap UI here — AppKit also sends `draggingEnded` to the source view
        // when the session finishes, which would wipe the target before `performDragOperation`.
        internalDragActive = false
    }

    override func concludeDragOperation(_ sender: NSDraggingInfo?) {
        clearAcceptCache()
        setExternalDragActive(false)
        setInternalDragActive(false)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let itemIDs = Set(ItemDragPasteboard.itemIDs(from: sender.draggingPasteboard))
        if !itemIDs.isEmpty {
            guard itemDragHandling != nil else { return false }
            let point = convert(sender.draggingLocation, from: nil)
            let isCopy = NSEvent.modifierFlags.contains(.option)
            return itemDragHandling?.onInternalDragUpdated(itemIDs, point, isCopy) ?? false
        }
        return canAcceptExternal(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer {
            clearAcceptCache()
            setExternalDragActive(false)
            setInternalDragActive(false)
        }
        let itemIDs = Set(ItemDragPasteboard.itemIDs(from: sender.draggingPasteboard))
        if !itemIDs.isEmpty {
            guard let handling = itemDragHandling else { return false }
            // Back canvas + pass-through overlay can both be asked; commit once.
            guard Self.claimDrop(changeCount: sender.draggingPasteboard.changeCount) else { return true }
            let point = convert(sender.draggingLocation, from: nil)
            let isCopy = NSEvent.modifierFlags.contains(.option)
            let ok = handling.onInternalDrop(itemIDs, point, isCopy)
            handling.onInternalDragExited()
            return ok
        }
        guard let onURLsDropped else { return false }
        // The pass-through overlay and the canvas view behind it can both be registered.
        // AppKit delivers the drop to one of them; ignore a second delivery of the same drag.
        guard Self.claimDrop(changeCount: sender.draggingPasteboard.changeCount) else { return true }
        let point = convert(sender.draggingLocation, from: nil)
        // File-promise drops (Screenshot UI) materialize into pasted-images; pure `read` stays
        // for drag-update caching only.
        let contents = PasteboardIngest.readMaterializingFilePromises(from: sender.draggingPasteboard)
        guard !contents.isEmpty else { return false }
        onURLsDropped(contents, point)
        return true
    }

    private func updateInternalDrag(_ sender: NSDraggingInfo, itemIDs: Set<UUID>) -> NSDragOperation {
        guard let handling = itemDragHandling else {
            setInternalDragActive(false)
            return []
        }
        setExternalDragActive(false)
        let point = convert(sender.draggingLocation, from: nil)
        let isCopy = NSEvent.modifierFlags.contains(.option)
        let accepted = handling.onInternalDragUpdated(itemIDs, point, isCopy)
        setInternalDragActive(accepted)
        guard accepted else { return [] }
        return isCopy ? .copy : .move
    }

    private func setExternalDragActive(_ active: Bool) {
        guard externalDragActive != active else { return }
        externalDragActive = active
        onExternalDragChanged?(active)
    }

    private func setInternalDragActive(_ active: Bool) {
        internalDragActive = active
    }

    /// One Finder/browser drop must ingest once even if two registered canvas views are asked.
    private static var lastDropPasteboardChangeCount: Int?
    private static var lastDropUptime: TimeInterval = 0

    private static func claimDrop(changeCount: Int) -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        if lastDropPasteboardChangeCount == changeCount, now - lastDropUptime < 0.4 {
            return false
        }
        lastDropPasteboardChangeCount = changeCount
        lastDropUptime = now
        return true
    }

    private func cachedInternalItemIDs(for sender: NSDraggingInfo) -> Set<UUID> {
        let changeCount = sender.draggingPasteboard.changeCount
        if internalItemIDsCacheChangeCount == changeCount {
            return internalItemIDsCacheResult
        }
        let ids = Set(ItemDragPasteboard.itemIDs(from: sender.draggingPasteboard))
        internalItemIDsCacheChangeCount = changeCount
        internalItemIDsCacheResult = ids
        return ids
    }

    private func canAcceptExternal(_ sender: NSDraggingInfo) -> Bool {
        guard onURLsDropped != nil else { return false }
        // Internal item drags must not fall through to Finder ingest.
        if !cachedInternalItemIDs(for: sender).isEmpty {
            return false
        }
        let changeCount = sender.draggingPasteboard.changeCount
        if acceptCacheChangeCount == changeCount {
            return acceptCacheResult
        }
        acceptCacheChangeCount = changeCount
        acceptCacheResult = PasteboardIngest.canAcceptDrop(on: sender.draggingPasteboard)
        return acceptCacheResult
    }

    /// Sole `.scatterlib` — accepted for restore, but not a placement drag.
    private func isLibrarySnapshotDrag(_ sender: NSDraggingInfo) -> Bool {
        let changeCount = sender.draggingPasteboard.changeCount
        if snapshotDragCacheChangeCount == changeCount {
            return snapshotDragCacheResult
        }
        snapshotDragCacheChangeCount = changeCount
        snapshotDragCacheResult = LibrarySnapshot.soleSnapshotURL(
            in: PasteboardIngest.read(from: sender.draggingPasteboard)
        ) != nil
        return snapshotDragCacheResult
    }

    private func clearAcceptCache() {
        acceptCacheChangeCount = nil
        acceptCacheResult = false
        internalItemIDsCacheChangeCount = nil
        internalItemIDsCacheResult = []
        snapshotDragCacheChangeCount = nil
        snapshotDragCacheResult = false
    }
}
