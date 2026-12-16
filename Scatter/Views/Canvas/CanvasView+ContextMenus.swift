import AppKit
import SwiftUI

extension CanvasView {
    var emptyCanvasContextMenuItems: [WindowBackgroundDragView.MenuItem] {
        let items = store.visibleItems
        let settings = store.state.settings
        let size = canvasSize
        return [
            .init(title: "Add…") { point in pickAndAdd(at: point) },
            .separator(),
            .init(
                title: "Paste",
                keyEquivalent: "v",
                isEnabled: { _ in PasteboardIngest.containsIngestiblePayload(on: .general) },
                action: { point in pasteFromPasteboard(at: point) }
            ),
            .separator(),
            .submenu(title: "Layout", children: [
                .init(
                    title: "Delete Row",
                    isEnabled: { point in
                        let cell = SnapToGrid.hitTestCell(
                            at: point,
                            items: items,
                            settings: settings,
                            canvasSize: size
                        )
                        // Enabled only for a fully empty row that delete would collapse.
                        return SnapToGrid.canDeleteEmptyRow(cell.row, items: items)
                    },
                    action: { point in
                        let cell = SnapToGrid.hitTestCell(
                            at: point,
                            items: store.visibleItems,
                            settings: store.state.settings,
                            canvasSize: canvasSize
                        )
                        store.deleteEmptyRow(cell.row)
                    }
                ),
                .init(
                    title: "Insert Column to the Left",
                    isEnabled: { point in
                        let cell = SnapToGrid.hitTestCell(
                            at: point,
                            items: items,
                            settings: settings,
                            canvasSize: size
                        )
                        return SnapToGrid.canInsertEmptyColumn(before: cell.column, items: items)
                    },
                    action: { point in
                        let cell = SnapToGrid.hitTestCell(
                            at: point,
                            items: store.visibleItems,
                            settings: store.state.settings,
                            canvasSize: canvasSize
                        )
                        store.insertEmptyColumn(before: cell.column)
                    }
                ),
                .init(
                    title: "Delete Column",
                    isEnabled: { point in
                        let cell = SnapToGrid.hitTestCell(
                            at: point,
                            items: items,
                            settings: settings,
                            canvasSize: size
                        )
                        // Enabled only for a fully empty column that delete would collapse.
                        return SnapToGrid.canDeleteEmptyColumn(cell.column, items: items)
                    },
                    action: { point in
                        let cell = SnapToGrid.hitTestCell(
                            at: point,
                            items: store.visibleItems,
                            settings: store.state.settings,
                            canvasSize: canvasSize
                        )
                        store.deleteEmptyColumn(cell.column)
                    }
                ),
            ]),
        ]
    }

    /// AppKit item menu (icons / bold work; SwiftUI `.contextMenu` maps to NSMenu and drops both).
    func itemAppKitContextMenu(_ item: LauncherItem) -> [WindowBackgroundDragView.MenuItem] {
        if store.isMultiSelecting, store.selectedItemIDs.contains(item.id) {
            return selectionModeAppKitContextMenu(store.selectedItemIDs)
        }
        return normalAppKitContextMenu(item)
    }

    private func selectionModeAppKitContextMenu(_ targets: Set<UUID>) -> [WindowBackgroundDragView.MenuItem] {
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

    private func normalAppKitContextMenu(_ item: LauncherItem) -> [WindowBackgroundDragView.MenuItem] {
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
        items.append(.init(title: "Quick Look") { _ in
            store.showQuickLook(for: item)
        })
        // Pasteboard commands stay in their own group (Copy Link, and later clipboard actions).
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
                items.append(contentsOf: urlOpenWithAppKitMenus(for: item))
            } else {
                items.append(contentsOf: fileOpenWithAppKitMenus(for: item))
            }
            if item.hasOpenWith {
                items.append(.init(title: "Clear Open With") { _ in
                    store.setOpenWith(for: item.id, bundleID: nil, bookmark: nil)
                })
            }
        }
        items.append(.separator())
        items.append(.init(title: "Rename…") { _ in
            renameText = item.displayName
            renameFieldID = UUID()
            renameItemID = item.id
        })
        items.append(.init(title: "Background…") { _ in
            store.openBackgroundPicker(for: [item.id])
        })
        var moreChildren: [WindowBackgroundDragView.MenuItem] = [
            .init(
                title: timeZoneMenuTitle,
                isOn: item.applyTimeZone,
                action: { _ in store.setApplyTimeZone(for: item.id, enabled: !item.applyTimeZone) }
            ),
        ]
        if !moreChildren.isEmpty {
            items.append(.submenu(title: "More", children: moreChildren))
        }
        items.append(.separator())
        let visible = store.visibleItems
        items.append(.submenu(title: "Layout", children: [
            .init(
                title: "Insert Row Above",
                isEnabled: { _ in SnapToGrid.canInsertEmptyRow(before: item.gridRow, items: visible) },
                action: { _ in store.insertEmptyRow(beforeItem: item.id) }
            ),
            .init(
                title: "Insert Column to the Left",
                isEnabled: { _ in
                    SnapToGrid.canInsertEmptyColumn(before: item.gridColumn, items: visible)
                },
                action: { _ in store.insertEmptyColumn(beforeItem: item.id) }
            ),
        ]))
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

    private var timeZoneMenuTitle: String {
        guard let identifier = store.state.settings.timeZoneIdentifier,
              TimeZone(identifier: identifier) != nil else {
            return "Time Zone"
        }
        let city = identifier.split(separator: "/").last.map {
            $0.replacingOccurrences(of: "_", with: " ")
        } ?? identifier
        return "Time Zone (\(city))"
    }

    private func openTitle(for item: LauncherItem) -> String {
        guard item.supportsOpenWith, item.hasOpenWith else { return "Open" }
        if let name = OpenWithResolver.resolve(for: item)?.displayName {
            return "Open in \(name)"
        }
        // Open With is set but missing on disk — keep “Open in …” so the label matches failure behavior.
        if let bookmark = item.openWithBookmarkData,
           let url = MinimalBookmark.resolve(bookmark)?.url {
            return "Open in \(FileDisplayName.of(url))"
        }
        return "Open in Missing App"
    }

    /// URL Open With / Always Open in — Finder-like default row + other browsers + Other….
    private func urlOpenWithAppKitMenus(for item: LauncherItem) -> [WindowBackgroundDragView.MenuItem] {
        let selected = OpenWithResolver.resolve(for: item)?.url.standardizedFileURL
        return [
            .submenu(title: "Open With", children: urlOpenWithChoices(for: item, selected: selected)),
            .submenu(title: "Always Open in", children: urlAlwaysOpenInChoices(for: item, selected: selected)),
        ]
    }

    /// `"Browser (default)"` + other browsers + Other… (one-shot; does not set Open With).
    private func urlOpenWithChoices(
        for item: LauncherItem,
        selected: URL?
    ) -> [WindowBackgroundDragView.MenuItem] {
        let browsers = BrowserLocator.installedBrowsers
        if browsers.isEmpty {
            return [
                .init(title: "No Browsers Found", isEnabled: { _ in false }, action: { _ in }),
                .separator(),
                .init(title: "Other…") { _ in pickOpenWith(for: item, forceAlways: nil) },
            ]
        }
        var rows: [WindowBackgroundDragView.MenuItem] = []
        if let defaultBrowser = browsers.first(where: \.isDefault) {
            rows.append(.init(
                title: "\(defaultBrowser.displayName) (default)",
                image: IconProvider.icon(forApplicationAt: defaultBrowser.url),
                isBold: selected == defaultBrowser.url,
                action: { _ in open(item, withApplicationAt: defaultBrowser.url, always: false) }
            ))
            rows.append(.separator())
        }
        let others = browsers.filter { !$0.isDefault }
        for browser in others {
            rows.append(.init(
                title: browser.displayName,
                image: IconProvider.icon(forApplicationAt: browser.url),
                isBold: selected == browser.url,
                action: { _ in open(item, withApplicationAt: browser.url, always: false) }
            ))
        }
        if !others.isEmpty {
            rows.append(.separator())
        }
        rows.append(.init(title: "Other…") { _ in pickOpenWith(for: item, forceAlways: nil) })
        return rows
    }

    /// Same layout as Open With: `"Browser (default)"` + others + Other… (sets Open With).
    private func urlAlwaysOpenInChoices(
        for item: LauncherItem,
        selected: URL?
    ) -> [WindowBackgroundDragView.MenuItem] {
        let browsers = BrowserLocator.installedBrowsers
        if browsers.isEmpty {
            return [
                .init(title: "No Browsers Found", isEnabled: { _ in false }, action: { _ in }),
                .separator(),
                .init(title: "Other…") { _ in pickOpenWith(for: item, forceAlways: true) },
            ]
        }
        var rows: [WindowBackgroundDragView.MenuItem] = []
        if let defaultBrowser = browsers.first(where: \.isDefault) {
            rows.append(.init(
                title: "\(defaultBrowser.displayName) (default)",
                image: IconProvider.icon(forApplicationAt: defaultBrowser.url),
                isBold: selected == defaultBrowser.url,
                action: { _ in open(item, withApplicationAt: defaultBrowser.url, always: true) }
            ))
            rows.append(.separator())
        }
        let others = browsers.filter { !$0.isDefault }
        for browser in others {
            rows.append(.init(
                title: browser.displayName,
                image: IconProvider.icon(forApplicationAt: browser.url),
                isBold: selected == browser.url,
                action: { _ in open(item, withApplicationAt: browser.url, always: true) }
            ))
        }
        if !others.isEmpty {
            rows.append(.separator())
        }
        rows.append(.init(title: "Other…") { _ in pickOpenWith(for: item, forceAlways: true) })
        return rows
    }

    /// File/folder Open With only — Always Open in is via Other… panel checkbox.
    private func fileOpenWithAppKitMenus(for item: LauncherItem) -> [WindowBackgroundDragView.MenuItem] {
        let selected = OpenWithResolver.resolve(for: item)?.url.standardizedFileURL
        return [
            .submenu(title: "Open With", children: fileOpenWithChoices(for: item, selected: selected)),
        ]
    }

    /// `"App (default)"` + separators + other Code OSS forks + Other… (one-shot; does not set Open With).
    private func fileOpenWithChoices(
        for item: LauncherItem,
        selected: URL?
    ) -> [WindowBackgroundDragView.MenuItem] {
        var rows: [WindowBackgroundDragView.MenuItem] = []
        let editors = CodeWorkspaceAppLocator.installedApplications
        let systemDefault = systemDefaultApplication(for: item)

        if let systemDefault {
            rows.append(.init(
                title: "\(systemDefault.displayName) (default)",
                image: IconProvider.icon(forApplicationAt: systemDefault.url),
                isBold: selected == systemDefault.url,
                action: { _ in open(item, withApplicationAt: systemDefault.url, always: false) }
            ))
            rows.append(.separator())
        }

        let otherEditors = editors.filter { editor in
            guard let systemDefault else { return true }
            if let bid = editor.bundleIdentifier, bid == systemDefault.bundleIdentifier {
                return false
            }
            return editor.url != systemDefault.url
        }
        for editor in otherEditors {
            rows.append(.init(
                title: editor.displayName,
                image: IconProvider.icon(forApplicationAt: editor.url),
                isBold: selected == editor.url,
                action: { _ in open(item, withApplicationAt: editor.url, always: false) }
            ))
        }
        if !otherEditors.isEmpty {
            rows.append(.separator())
        }
        rows.append(.init(title: "Other…") { _ in pickOpenWith(for: item, forceAlways: nil) })
        return rows
    }

    private struct SystemDefaultApp {
        var url: URL
        var displayName: String
        var bundleIdentifier: String?
    }

    /// Launch Services default for this file/folder (Finder-style “(default)” row).
    private func systemDefaultApplication(for item: LauncherItem) -> SystemDefaultApp? {
        guard let target = ItemURLResolver.resolve(item) else { return nil }
        guard let url = NSWorkspace.shared.urlForApplication(toOpen: target)?.standardizedFileURL else {
            return nil
        }
        return SystemDefaultApp(
            url: url,
            displayName: FileDisplayName.of(url),
            bundleIdentifier: Bundle(url: url)?.bundleIdentifier
        )
    }

    /// `forceAlways`: `true` forces Always; `nil` uses the panel checkbox.
    private func pickOpenWith(for item: LauncherItem, forceAlways: Bool?) {
        guard let result = OpenWithPanel.run() else { return }
        open(item, withApplicationAt: result.applicationURL, always: forceAlways ?? result.alwaysOpenIn)
    }

    private func open(_ item: LauncherItem, withApplicationAt appURL: URL, always: Bool) {
        if always, item.supportsOpenWith {
            store.setOpenWith(
                for: item.id,
                bundleID: Bundle(url: appURL)?.bundleIdentifier,
                bookmark: MinimalBookmark.data(for: appURL)
            )
        }
        LauncherOpen.open(item, store: store, policy: .alwaysDismiss, applicationURL: appURL)
    }
}
