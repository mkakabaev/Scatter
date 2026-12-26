import Foundation

/// Name-list arrow neighbor. Reading order of occupied cells; ↑/← previous, ↓/→ next.
enum NameListNavigation {
    static func ordered(_ items: [LauncherItem]) -> [LauncherItem] {
        CanvasArrowNavigation.readingOrderItems(items)
    }

    static func firstItem(in items: [LauncherItem]) -> LauncherItem? {
        ordered(items).first
    }

    static func neighbor(
        from current: LauncherItem,
        in items: [LauncherItem],
        direction: CanvasArrowNavigation.Direction
    ) -> LauncherItem? {
        let ordered = ordered(items)
        guard let index = ordered.firstIndex(where: { $0.id == current.id }) else { return nil }
        switch direction {
        case .up, .left:
            guard index > 0 else { return nil }
            return ordered[index - 1]
        case .down, .right:
            guard index + 1 < ordered.count else { return nil }
            return ordered[index + 1]
        }
    }
}
