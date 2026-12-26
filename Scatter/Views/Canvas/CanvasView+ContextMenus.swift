import AppKit
import SwiftUI

extension CanvasView {
    var emptyCanvasContextMenuItems: [WindowBackgroundDragView.MenuItem] {
        LauncherItemMenus.emptyCanvas(
            onAdd: { point in pickAndAdd(at: point) },
            onPaste: { point in pasteFromPasteboard(at: point) }
        )
    }

    /// AppKit item menu (icons / bold work; SwiftUI `.contextMenu` maps to NSMenu and drops both).
    func itemAppKitContextMenu(_ item: LauncherItem) -> [WindowBackgroundDragView.MenuItem] {
        LauncherItemMenus.itemMenu(for: item, store: store) {
            renameText = item.displayName
            renameFieldID = UUID()
            renameItemID = item.id
        }
    }
}

/// Shared canvas / name-list item menus. Rename stays with the hosting view.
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
        var items: [WindowBackgroundDragView.MenuItem] = [
            .init(title: LauncherItemMenus.openTitle(for: item)) { _ in
                LauncherOpen.open(item, store: store, policy: .alwaysDismiss)
            },
        ]
        if item.kind != .url {
            items.append(.init(title: "Reveal in Finder") { _ in
                LauncherOpen.reveal(item, store: store, policy: .alwaysDismiss)
            })
        }
        items.append(.init(title: "Quick Look") { _ in
            store.showQuickLook(for: item)
        })
        var pasteboardItems: [WindowBackgroundDragView.MenuItem] = []
        if item.kind == .url, let pageURL = ItemURLResolver.resolve(item), pageURL.isHTTP {
            pasteboardItems.append(.init(title: "Copy Link") { _ in
                if !PasteboardIngest.writeLink(url: pageURL, title: item.displayName) {
                    Feedback.somethingWentWrong()
                }
            })
        }
        if !pasteboardItems.isEmpty {
            items.append(.separator())
            items.append(contentsOf: pasteboardItems)
        }
        if item.supportsOpenWith {
            items.append(.separator())
            if item.kind == .url {
                items.append(contentsOf: LauncherItemMenus.urlOpenWithAppKitMenus(for: item, store: store))
            } else {
                items.append(contentsOf: LauncherItemMenus.fileOpenWithAppKitMenus(for: item, store: store))
            }
            if item.hasOpenWith {
                items.append(.init(title: "Clear Open With") { _ in
                    store.setOpenWith(for: item.id, bundleID: nil, bookmark: nil)
                })
            }
        }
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
