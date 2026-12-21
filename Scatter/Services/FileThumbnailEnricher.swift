import Foundation

/// Queues image / video tile thumbnails after Finder ingest (same concurrency pattern as favicons).
@MainActor
final class FileThumbnailEnricher {
    private static let maxConcurrent = 4

    private var tasks: [UUID: Task<Void, Never>] = [:]
    private var runTokens: [UUID: UUID] = [:]
    private var pending: [UUID: PendingEnrichment] = [:]
    private var pendingOrder: [UUID] = []
    private var runningCount = 0

    private struct PendingEnrichment {
        var itemID: UUID
        var fileURL: URL
        var itemExists: (UUID) -> Bool
        var setIcon: (UUID, Data) -> Void
    }

    func enrich(
        itemID: UUID,
        fileURL: URL,
        itemExists: @escaping (UUID) -> Bool,
        setIcon: @escaping (UUID, Data) -> Void
    ) {
        cancel(itemID: itemID)
        let work = PendingEnrichment(
            itemID: itemID,
            fileURL: fileURL,
            itemExists: itemExists,
            setIcon: setIcon
        )
        if runningCount < Self.maxConcurrent {
            start(work)
        } else {
            pending[itemID] = work
            pendingOrder.append(itemID)
        }
    }

    func cancel(itemID: UUID) {
        tasks[itemID]?.cancel()
        if pending.removeValue(forKey: itemID) != nil {
            pendingOrder.removeAll { $0 == itemID }
        }
    }

    func cancel(itemIDs: Set<UUID>) {
        for id in itemIDs {
            cancel(itemID: id)
        }
    }

    /// - Returns: ids whose running or queued work was dropped (callers may restart them later).
    @discardableResult
    func cancelAll() -> Set<UUID> {
        let interrupted = Set(runTokens.keys).union(pending.keys)
        for task in tasks.values {
            task.cancel()
        }
        // Do not clear `tasks` / `runTokens` or zero `runningCount` — each Task's defer owns its slot.
        pending.removeAll()
        pendingOrder.removeAll()
        return interrupted
    }

    private func start(_ work: PendingEnrichment) {
        let itemID = work.itemID
        let token = UUID()
        runTokens[itemID] = token
        runningCount += 1
        tasks[itemID] = Task { @MainActor in
            defer {
                if runTokens[itemID] == token {
                    runTokens[itemID] = nil
                    tasks[itemID] = nil
                }
                runningCount = max(0, runningCount - 1)
                startNextPending()
            }
            let png = await FileThumbnailGenerator.pngThumbnail(for: work.fileURL)
            guard !Task.isCancelled, work.itemExists(itemID), let png else { return }
            work.setIcon(itemID, png)
        }
    }

    private func startNextPending() {
        while runningCount < Self.maxConcurrent, !pendingOrder.isEmpty {
            let nextID = pendingOrder.removeFirst()
            guard let work = pending.removeValue(forKey: nextID) else { continue }
            start(work)
        }
    }
}
