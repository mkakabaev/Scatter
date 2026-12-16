import AppKit
import SwiftUI

extension CanvasView {
    func openTitle(for item: LauncherItem) -> String {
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
    func urlOpenWithAppKitMenus(for item: LauncherItem) -> [WindowBackgroundDragView.MenuItem] {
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
    func fileOpenWithAppKitMenus(for item: LauncherItem) -> [WindowBackgroundDragView.MenuItem] {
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
