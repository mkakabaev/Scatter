import AppKit
import SwiftUI

/// Shared canvas / name-list / sidebar Recent item menus. Rename stays with the hosting view.
@MainActor
enum LauncherItemMenus {
    static func emptyCanvas(
        onAdd: @escaping (CGPoint) -> Void,
        onPaste: @escaping (CGPoint) -> Void
    ) -> [WindowBackgroundDragView.MenuItem] {
        [
            .init(title: "Add…") { point in onAdd(point) },
            .separator(),
            .init(
                title: "Paste",
                keyEquivalent: "v",
                isEnabled: { _ in PasteboardIngest.containsIngestiblePayload(on: .general) },
                action: { point in onPaste(point) }
            ),
        ]
    }

    static func itemMenu(
        for item: LauncherItem,
        store: AppStore,
        onRename: @escaping () -> Void
    ) -> [WindowBackgroundDragView.MenuItem] {
        if store.isMultiSelecting, store.selectedItemIDs.contains(item.id) {
            return selectionModeMenu(store.selectedItemIDs, store: store)
        }
        return normalMenu(item, store: store, onRename: onRename)
    }

    /// Sidebar Recent row. The item may live outside the open collection, so commands that need its
    /// tile or act on the open collection (Rename, Background, More, Move, Remove) are left to
    /// Show in Collection.
    static func recentMenu(for item: LauncherItem, store: AppStore) -> [WindowBackgroundDragView.MenuItem] {
        var items = openItems(for: item, store: store)
        items.append(.init(title: "Show in Collection") { _ in
            store.showInCollection(item.id)
        })
        items.append(quickLookItem(for: item, store: store))
        items.append(contentsOf: pasteboardGroup(for: item))
        items.append(contentsOf: openWithGroup(for: item, store: store))
        items.append(.separator())
        items.append(.init(title: "Remove from Recent") { _ in
            store.removeFromRecents(item.id)
        })
        return items
    }

    private static func selectionModeMenu(
        _ targets: Set<UUID>,
        store: AppStore
    ) -> [WindowBackgroundDragView.MenuItem] {
        let selectedID = store.selectedCollection?.id
        let moveChildren = store.sortedCollections.map { collection in
            WindowBackgroundDragView.MenuItem(
                title: collection.name,
                isEnabled: { _ in collection.id != selectedID },
                action: { _ in store.moveItems(targets, toCollection: collection.id) }
            )
        }
        return [
            .init(title: "Background…") { _ in
                store.openBackgroundPicker(for: targets)
            },
            .separator(),
            .submenu(title: "Move to Collection", children: moveChildren),
            .init(title: "Remove from Collection") { _ in store.removeItems(targets) },
        ]
    }

    private static func normalMenu(
        _ item: LauncherItem,
        store: AppStore,
        onRename: @escaping () -> Void
    ) -> [WindowBackgroundDragView.MenuItem] {
        var items = openItems(for: item, store: store)
        items.append(quickLookItem(for: item, store: store))
        items.append(contentsOf: pasteboardGroup(for: item))
        items.append(contentsOf: openWithGroup(for: item, store: store))
        items.append(.separator())
        items.append(.init(title: "Rename…") { _ in onRename() })
        items.append(.init(title: "Background…") { _ in
            store.openBackgroundPicker(for: [item.id])
        })
        items.append(.submenu(title: "More", children: [
            .init(
                title: timeZoneMenuTitle(store: store),
                isOn: item.applyTimeZone,
                action: { _ in store.setApplyTimeZone(for: item.id, enabled: !item.applyTimeZone) }
            ),
        ]))
        items.append(.separator())
        let selectedID = store.selectedCollection?.id
        items.append(.submenu(title: "Move to Collection", children: store.sortedCollections.map { collection in
            .init(
                title: collection.name,
                isEnabled: { _ in collection.id != selectedID },
                action: { _ in store.moveItem(item.id, toCollection: collection.id) }
            )
        }))
        items.append(.init(title: "Remove from Collection") { _ in
            store.removeItem(item.id)
        })
        return items
    }

    // MARK: - Shared groups

    /// Open, plus Reveal in Finder for anything on disk.
    private static func openItems(
        for item: LauncherItem,
        store: AppStore
    ) -> [WindowBackgroundDragView.MenuItem] {
        var items: [WindowBackgroundDragView.MenuItem] = [
            .init(title: openTitle(for: item)) { _ in
                LauncherOpen.open(item, store: store, policy: .alwaysDismiss)
            },
        ]
        if item.kind != .url {
            items.append(.init(title: "Reveal in Finder") { _ in
                LauncherOpen.reveal(item, store: store, policy: .alwaysDismiss)
            })
        }
        return items
    }

    private static func quickLookItem(
        for item: LauncherItem,
        store: AppStore
    ) -> WindowBackgroundDragView.MenuItem {
        .init(title: "Quick Look") { _ in
            store.showQuickLook(for: item)
        }
    }

    /// Leading separator included; empty when there is nothing to copy.
    private static func pasteboardGroup(for item: LauncherItem) -> [WindowBackgroundDragView.MenuItem] {
        guard item.kind == .url, let pageURL = ItemURLResolver.resolve(item), pageURL.isHTTP else { return [] }
        return [
            .separator(),
            .init(title: "Copy Link") { _ in
                if !PasteboardIngest.writeLink(url: pageURL, title: item.displayName) {
                    Feedback.somethingWentWrong()
                }
            },
        ]
    }

    /// Leading separator included; empty for apps.
    private static func openWithGroup(
        for item: LauncherItem,
        store: AppStore
    ) -> [WindowBackgroundDragView.MenuItem] {
        guard item.supportsOpenWith else { return [] }
        var items: [WindowBackgroundDragView.MenuItem] = [.separator()]
        if item.kind == .url {
            items.append(contentsOf: urlOpenWithItems(for: item, store: store))
        } else {
            items.append(contentsOf: fileOpenWithItems(for: item, store: store))
        }
        if item.hasOpenWith {
            items.append(.init(title: "Clear Open With") { _ in
                store.setOpenWith(for: item.id, bundleID: nil, bookmark: nil)
            })
        }
        return items
    }

    private static func timeZoneMenuTitle(store: AppStore) -> String {
        guard let identifier = store.state.settings.timeZoneIdentifier,
              TimeZone(identifier: identifier) != nil else {
            return "Time Zone"
        }
        let city = identifier.split(separator: "/").last.map {
            $0.replacingOccurrences(of: "_", with: " ")
        } ?? identifier
        return "Time Zone (\(city))"
    }
}
