import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var mainWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private var aboutWindow: NSWindow?
    /// Dedicated clear field editor for `SearchNSTextField` (avoids default glass chrome).
    private var searchFieldEditor: NSTextView?
    private var store: AppStore!
    /// True while the launcher is key/front. Cleared on resign only after the current
    /// run-loop turn so status-item clicks (which resign key before the action) still
    /// see “was front” and can hide instead of re-raising.
    private var mainWindowIsFrontmost = false
    /// Blocks `applicationDidBecomeActive` from raising the launcher while Settings / About activate.
    private var suppressMainWindowRaise = false
    /// Set while a show fits the saved size to the screen — that resize must not be persisted.
    private var isApplyingRestoredSize = false
    /// Launcher top-left per display, recorded on hide. In memory only — a relaunch centers again.
    private var launcherTopLeftByDisplay: [CGDirectDisplayID: NSPoint] = [:]

    func applicationDidFinishLaunching(_ notification: Notification) {
        // macOS 26+ injects SF Symbols onto standard menu actions (Settings → gear, Quit, …).
        // Opt out so Quick Access stays text-only; clearing `image` after the fact still flashes.
        UserDefaults.standard.set(false, forKey: "NSMenuEnableActionImages")

        store = AppStore()
        registerLoginItemIfRequested()
        HotkeyManager.toggleHandler = { [weak self] in
            self?.toggleOrRaiseMainWindow()
        }
        HotkeyManager.install()
        setupStatusItem()
        setupMainWindow()
        observeStore()
    }

    /// `scripts/install.sh` passes this so the installed app becomes a login item when it is not one yet.
    /// Cold launch without the flag does not touch `SMAppService`.
    private func registerLoginItemIfRequested() {
        guard CommandLine.arguments.contains("--register-login-item") else { return }
        guard LoginItemManager.registerIfNeeded() else { return }
        store.syncLaunchAtLoginFromSystem()
    }

    func applicationWillTerminate(_ notification: Notification) {
        store.flushPendingSave()
        WindowBackgroundDragView.flushAllDragTempsForTerminate()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        store.showMainWindow()
        presentMainWindowIfPending()
        return true
    }

    /// Menu-bar app: never open an untitled/placeholder window (the empty SwiftUI Settings stub).
    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool {
        false
    }

    /// ⌘, / Settings… — routed from `AppMain` so the SwiftUI Settings scene stays closed.
    func openSettingsFromMenu() {
        store.requestSettings()
    }

    /// Status-item / Commands About — AppKit window (same lifecycle as Settings).
    func openAboutFromMenu() {
        showAboutWindow()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        // Do not steal focus back while Launch Services is bringing up another app —
        // that bounce-then-deactivate cycle can quit some utilities (e.g. measurement tools).
        guard !store.isLaunchingExternalApp else { return }
        // Quick Look’s makeKey activates us; raising the launcher over the panel flashes/dismisses it.
        guard !QuickLookPreview.shared.isSessionActive else { return }
        raiseMainWindowIfVisible()
    }

    /// If the launcher is already on screen, make it key/front. No-op when hidden.
    /// Does not call `NSApp.activate` — main window is a nonactivating panel.
    /// Skips while Settings / About is up so activate-for-settings does not bury them under the panel.
    private func raiseMainWindowIfVisible() {
        guard !suppressMainWindowRaise else { return }
        guard !store.isLaunchingExternalApp else { return }
        guard !QuickLookPreview.shared.isSessionActive else { return }
        if isSettingsVisible || isAboutVisible { return }
        if ItemColorPanel.isPresenting { return }
        guard store.isMainWindowVisible, let window = mainWindow, window.isVisible else { return }
        bringMainWindowToFront()
    }

    /// Hidden → show on mouse screen as key (without activating the app).
    /// Visible and front → hide. Visible but inactive/buried → raise only (no re-center).
    /// Settings / About open → dismiss those and the launcher (no raise/flash).
    private func toggleOrRaiseMainWindow() {
        // Hotkey / status click while Quick Look is up: dismiss everything (panel + launcher).
        if QuickLookPreview.shared.isSessionActive {
            store.hideMainWindow()
            return
        }
        if isSettingsVisible || isAboutVisible {
            dismissSettingsAndAbout()
            store.hideMainWindow()
            return
        }
        if store.isMainWindowVisible, let window = mainWindow, window.isVisible {
            if mainWindowIsFrontmost || window.isKeyWindow {
                store.hideMainWindow()
            } else {
                bringMainWindowToFront()
            }
        } else {
            store.showMainWindow()
            presentMainWindowIfPending()
        }
    }

    /// The store says visible but the panel is off screen: a show while Settings / About was up
    /// skipped ordering it in. Present now — `showMainWindow()` alone is a no-op in that state.
    private func presentMainWindowIfPending() {
        guard store.isMainWindowVisible, let window = mainWindow, !window.isVisible else { return }
        presentMainWindow()
    }

    private var isSettingsVisible: Bool {
        settingsWindow?.isVisible == true
    }

    private var isAboutVisible: Bool {
        aboutWindow?.isVisible == true
    }

    private func dismissSettingsAndAbout() {
        if let about = aboutWindow, about.isVisible {
            about.close()
        }
        if let settings = settingsWindow, settings.isVisible {
            settings.close()
        }
    }

    /// Size, place on the display under the mouse, then make key and order front (nonactivating).
    private func presentMainWindow() {
        guard let window = mainWindow else { return }
        applyMainWindowShadow(transparent: Surface.usesTransparentChrome(for: store.state.settings.backgroundColor))
        applyRestoredContentSize(to: window)
        placeOnActiveScreen(window)
        bringMainWindowToFront()
    }

    /// Key + topmost without `NSApp.activate`, so the previous app keeps the menu bar.
    /// `moveToActiveSpace` on the panel migrates it to the current desktop Space when ordered front.
    /// No-op while Quick Look, Settings, or About is up — never bury those under the panel.
    /// Colors is not gated here: skipping `bringMainWindowToFront` while Colors is visible
    /// bricks show after Escape hid the launcher and left the picker up.
    private func bringMainWindowToFront() {
        // Never order the launcher over an open Quick Look panel (activate race → flash).
        guard !QuickLookPreview.shared.isSessionActive else { return }
        // Same contract as `raiseMainWindowIfVisible` — covers QL `onSessionEnd` and any other caller.
        if isSettingsVisible || isAboutVisible { return }
        guard let window = mainWindow else { return }
        window.collectionBehavior.insert(.moveToActiveSpace)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        mainWindowIsFrontmost = true
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = Self.statusItemImage()
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.target = self
        }
        statusItem = item
    }

    /// Same grid symbol for installed and dev; red (non-template) for Xcode/dev builds.
    private static func statusItemImage() -> NSImage? {
        guard let base = NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: AppIdentity.displayName) else {
            return nil
        }
        guard AppIdentity.isDevelopmentBuild else {
            base.isTemplate = true
            return base
        }
        let size = base.size
        let tinted = NSImage(size: size, flipped: false) { rect in
            base.draw(in: rect)
            NSColor.systemRed.set()
            rect.fill(using: .sourceAtop)
            return true
        }
        tinted.isTemplate = false
        return tinted
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            toggleOrRaiseMainWindow()
            return
        }
        if event.type == .rightMouseUp {
            showQuickAccessMenu()
        } else {
            toggleOrRaiseMainWindow()
        }
    }

    private func showQuickAccessMenu() {
        let menu = NSMenu()
        for collection in store.sortedCollections {
            let submenu = NSMenu()
            if collection.items.isEmpty {
                let empty = NSMenuItem(title: "Empty", action: nil, keyEquivalent: "")
                empty.isEnabled = false
                submenu.addItem(empty)
            } else {
                for item in collection.items.sorted(by: { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }) {
                    let mi = NSMenuItem(title: item.displayName, action: #selector(quickOpen(_:)), keyEquivalent: "")
                    mi.representedObject = item.id.uuidString
                    mi.target = self
                    submenu.addItem(mi)
                }
            }
            let parent = NSMenuItem(title: collection.name, action: nil, keyEquivalent: "")
            parent.submenu = submenu
            menu.addItem(parent)
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Show \(AppIdentity.displayName)", action: #selector(showWindow), keyEquivalent: "")
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        menu.addItem(withTitle: "About \(AppIdentity.displayName)", action: #selector(showAbout), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(
            withTitle: "Save Snapshot…",
            action: #selector(saveSnapshot(_:)),
            keyEquivalent: ""
        )
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit \(AppIdentity.displayName)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem?.menu = menu
        statusItem?.button?.performClick(nil)
        statusItem?.menu = nil
    }

    @objc private func saveSnapshot(_ sender: Any?) {
        // A failed flush would export the older layout on disk, not what is on screen.
        guard store.flushPendingSave() else {
            showSnapshotExportFailure(AppStore.saveFailureMessage)
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [LibrarySnapshot.contentType]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.nameFieldStringValue = LibrarySnapshot.defaultFileName()
        // Accessory app: without activating, the panel can open behind the frontmost app.
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        // Edits, favicons, or a debounced save may have landed while the panel was open.
        guard store.flushPendingSave() else {
            showSnapshotExportFailure(AppStore.saveFailureMessage)
            return
        }
        let support = AppIdentity.applicationSupportDirectory
        Task { @MainActor in
            // Zipping a large library would freeze the UI; export only reads the live files.
            let result = await Task.detached(priority: .userInitiated) {
                Result { try LibrarySnapshot.export(from: support, to: url) }
            }.value
            if case .failure(let error) = result {
                Feedback.report("snapshot export failed", error: error)
                showSnapshotExportFailure(error.localizedDescription)
            }
        }
    }

    private func showSnapshotExportFailure(_ message: String) {
        let alert = NSAlert()
        alert.messageText = "Couldn’t Save Snapshot"
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.addButton(withTitle: "OK")
        if let window = mainWindow, window.isVisible {
            alert.beginSheetModal(for: window)
        } else {
            NSApp.activate()
            alert.runModal()
        }
    }

    @objc private func quickOpen(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let id = UUID(uuidString: raw),
              let item = store.findItem(id) else { return }
        LauncherOpen.open(item, store: store, policy: .alwaysKeep)
    }

    @objc private func showWindow() {
        let alreadyVisible = store.isMainWindowVisible && (mainWindow?.isVisible ?? false)
        store.showMainWindow()
        // Bridge only runs on a visibility transition; an open launcher stays where it is.
        if alreadyVisible {
            bringMainWindowToFront()
        } else {
            presentMainWindowIfPending()
        }
    }

    @objc private func openSettings() {
        store.requestSettings()
    }

    @objc private func showAbout() {
        openAboutFromMenu()
    }

    private func setupMainWindow() {
        let root = MainWindowView()
            .environment(store)
        let hosting = NSHostingController(rootView: root)
        let window = LauncherWindow(
            contentRect: NSRect(x: 0, y: 0, width: store.state.settings.windowWidth, height: store.state.settings.windowHeight),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        window.title = AppIdentity.displayName
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.toolbar = nil
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        // Nonactivating: shown by hotkey / status item the app stays inactive, and AppKit
        // suppresses `.help` tooltips for inactive apps unless this is set.
        window.allowsToolTipsWhenApplicationIsInactive = true
        // Tracked moves live on `LauncherWindow`; AppKit background / title-bar drags stay off.
        window.isMovable = false
        window.isMovableByWindowBackground = false
        // Appear on the Space the user is currently viewing (not the Space where the panel last lived).
        window.collectionBehavior.insert(.moveToActiveSpace)
        // Clear AppKit chrome so SwiftUI can paint a translucent preference color once
        // (avoid double-compositing the same alpha on window + content).
        hosting.view.wantsLayer = true
        hosting.view.layer?.backgroundColor = NSColor.clear.cgColor
        hosting.view.focusRingType = .none
        window.contentViewController = hosting
        window.delegate = self
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = !Surface.usesTransparentChrome(for: store.state.settings.backgroundColor)
        // Close only — keep .resizable for edge resize, but hide minimize/zoom (agent app).
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window.standardWindowButton(.zoomButton)?.isHidden = true
        window.onCancel = { [weak self] in
            self?.store.handleMainWindowCancel()
        }
        applyRestoredContentSize(to: window)
        centerOnActiveScreen(window)
        // Create/attach the shared field editor while the panel is still hidden so the
        // first type-to-search focus does not flash frosted glass chrome.
        FieldEditorStyle.warm(in: window)
        mainWindow = window
        QuickLookPreview.shared.onSessionEnd = { [weak self] in
            guard let self else { return }
            self.store.clearQuickLookPreviewItem()
            guard self.store.isMainWindowVisible else { return }
            self.bringMainWindowToFront()
        }
    }

    /// Saved size, capped to the display under the mouse. The saved size itself is kept, so a
    /// larger display gets it back on the next show.
    private func applyRestoredContentSize(to window: NSWindow) {
        var size = NSSize(
            width: WindowMetrics.clampedWidth(store.state.settings.windowWidth),
            height: WindowMetrics.clampedHeight(store.state.settings.windowHeight)
        )
        if let screen = screenUnderMouse() {
            let fits = window.contentRect(forFrameRect: screen.visibleFrame).size
            size.width = min(size.width, fits.width)
            size.height = min(size.height, fits.height)
        }
        isApplyingRestoredSize = true
        window.setContentSize(size)
        isApplyingRestoredSize = false
    }

    /// Screen containing the mouse cursor (the display the user is working on).
    private func screenUnderMouse() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        // `mouseLocation.y == frame.maxY` on a screen's top pixel row (menu bar / status item click),
        // which the half-open rect test misses. Exact match first so stacked displays keep the lower edge.
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
            ?? NSScreen.screens.first { $0.frame.insetBy(dx: 0, dy: -1).contains(mouse) }
            ?? NSScreen.main
            ?? NSScreen.screens.first
    }

    private func centerOnActiveScreen(_ window: NSWindow) {
        guard let screen = screenUnderMouse() else {
            window.center()
            return
        }
        let visible = screen.visibleFrame
        let frame = window.frame
        let x = visible.midX - frame.width / 2
        let y = visible.midY - frame.height / 2
        window.setFrameOrigin(NSPoint(x: x, y: y))
    }

    /// Launcher: back where it was last hidden on the display under the mouse, pulled fully inside
    /// that display’s visible frame; centered on a display it was never hidden on.
    private func placeOnActiveScreen(_ window: NSWindow) {
        guard let screen = screenUnderMouse(),
              let id = Self.displayID(of: screen),
              let topLeft = launcherTopLeftByDisplay[id] else {
            centerOnActiveScreen(window)
            return
        }
        let visible = screen.visibleFrame
        let size = window.frame.size
        let x = min(max(topLeft.x, visible.minX), visible.maxX - size.width)
        let y = min(max(topLeft.y - size.height, visible.minY), visible.maxY - size.height)
        window.setFrameOrigin(NSPoint(x: x, y: y))
    }

    /// Top-left anchor so a different saved size or display cap still opens from the same corner.
    private func rememberLauncherPosition(_ window: NSWindow) {
        guard window.isVisible, let screen = window.screen, let id = Self.displayID(of: screen) else { return }
        launcherTopLeftByDisplay[id] = NSPoint(x: window.frame.minX, y: window.frame.maxY)
    }

    private static func displayID(of screen: NSScreen) -> CGDirectDisplayID? {
        screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }

    private func showSettingsWindow() {
        if settingsWindow == nil {
            let root = SettingsView()
                .environment(store)
            let hosting = NSHostingController(rootView: root)
            // Placeholder; `presentAuxiliaryWindow` resizes to SwiftUI fitting size.
            let window = SettingsWindow(
                contentRect: NSRect(x: 0, y: 0, width: 500, height: 700),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.title = "Settings"
            window.contentViewController = hosting
            window.isReleasedWhenClosed = false
            window.delegate = self
            settingsWindow = window
        }
        guard let window = settingsWindow else { return }
        // The window is reused, so SwiftUI `onAppear` would sync only on the first open.
        store.syncLaunchAtLoginFromSystem()
        presentAuxiliaryWindow(window, maxContentHeight: SettingsView.maxContentHeight)
    }

    private func showAboutWindow() {
        if aboutWindow == nil {
            let hosting = NSHostingController(rootView: AboutView())
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 320, height: 220),
                styleMask: [.titled, .closable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isMovableByWindowBackground = true
            window.contentViewController = hosting
            window.isReleasedWhenClosed = false
            window.delegate = self
            aboutWindow = window
        }
        guard let window = aboutWindow else { return }
        presentAuxiliaryWindow(window)
    }

    /// Settings / About: activating window above the launcher. Stay `.accessory` (no Dock icon).
    /// Sizes to SwiftUI `fittingSize`, capped by `maxContentHeight` and the visible screen.
    private func presentAuxiliaryWindow(_ window: NSWindow, maxContentHeight: CGFloat? = nil) {
        window.layoutIfNeeded()
        if let content = window.contentViewController?.view {
            var fitting = content.fittingSize
            if fitting.width > 0, fitting.height > 0 {
                var heightCap = maxContentHeight ?? .greatestFiniteMagnitude
                if let screen = screenUnderMouse() {
                    heightCap = min(heightCap, screen.visibleFrame.height - 40)
                }
                fitting.height = min(fitting.height, heightCap)
                window.setContentSize(fitting)
            }
        }
        centerOnActiveScreen(window)
        // Sit above the nonactivating main panel (same level is not enough after orderFrontRegardless).
        if let main = mainWindow {
            window.level = max(main.level + 1, window.level)
        }
        window.collectionBehavior.insert(.moveToActiveSpace)
        suppressMainWindowRaise = true
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        if let main = mainWindow, main.isVisible {
            window.order(.above, relativeTo: main.windowNumber)
        }
        // `order(.above, main)` alone can park us under the other aux window.
        for sibling in [settingsWindow, aboutWindow] {
            guard let sibling, sibling !== window, sibling.isVisible else { continue }
            window.order(.above, relativeTo: sibling.windowNumber)
        }
        DispatchQueue.main.async { [weak self] in
            self?.suppressMainWindowRaise = false
        }
    }

    private func observeMainWindowShadow() {
        let transparent = withObservationTracking {
            Surface.usesTransparentChrome(for: store.state.settings.backgroundColor)
        } onChange: { [weak self] in
            // Observation fires before the new value is stored.
            DispatchQueue.main.async {
                self?.observeMainWindowShadow()
            }
        }
        applyMainWindowShadow(transparent: transparent)
    }

    private func applyMainWindowShadow(transparent: Bool) {
        guard let window = mainWindow else { return }
        let hasShadow = !transparent
        guard window.hasShadow != hasShadow else { return }
        window.hasShadow = hasShadow
        window.invalidateShadow()
    }

    private func observeStore() {
        observeMainWindowShadow()

        store.onMainWindowVisibilityChanged = { [weak self] visible in
            guard let self else { return }
            if visible {
                self.mainWindow?.backgroundColor = .clear
                self.presentMainWindow()
            } else if let window = self.mainWindow {
                self.rememberLauncherPosition(window)
                window.orderOut(nil)
            }
        }

        store.onRequestSettings = { [weak self] in
            self?.showSettingsWindow()
        }

        store.onLibraryRestored = { [weak self] in
            guard let self, let window = self.mainWindow else { return }
            self.applyRestoredContentSize(to: window)
        }

        // Launch loadProblem sets `isMainWindowVisible` during `AppStore.init` before callbacks are wired.
        if store.isMainWindowVisible {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.store.isMainWindowVisible else { return }
                self.mainWindow?.backgroundColor = .clear
                self.presentMainWindow()
            }
        }
    }
}

extension AppDelegate: NSWindowDelegate {
    func windowWillReturnFieldEditor(_ sender: NSWindow, to client: Any?) -> Any? {
        guard sender === mainWindow, client is SearchNSTextField else { return nil }
        if searchFieldEditor == nil {
            let editor = NSTextView(frame: .zero)
            FieldEditorStyle.apply(editor)
            searchFieldEditor = editor
        } else if let editor = searchFieldEditor {
            FieldEditorStyle.apply(editor)
        }
        return searchFieldEditor
    }

    func windowWillClose(_ notification: Notification) {
        let window = notification.object as? NSWindow
        if window === mainWindow {
            store.hideMainWindow()
        } else if window === settingsWindow || window === aboutWindow {
            // Next turn: the closing window still reports visible here, and a hotkey dismiss
            // hides the store right after closing it.
            DispatchQueue.main.async { [weak self] in
                self?.presentMainWindowIfPending()
            }
        }
        // Settings / About stay allocated (`isReleasedWhenClosed = false`); next request re-fronts.
    }

    func windowDidBecomeKey(_ notification: Notification) {
        guard notification.object as? NSWindow === mainWindow else { return }
        mainWindowIsFrontmost = true
    }

    func windowDidResignKey(_ notification: Notification) {
        guard notification.object as? NSWindow === mainWindow else { return }
        // Search stays up while the launcher is visible (`hidesOnDeactivate = false`).
        // Defer clearing frontmost so a status-item click (resign then action in the
        // same turn) still toggles closed when the panel was already front.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if self.mainWindow?.isKeyWindow != true {
                self.mainWindowIsFrontmost = false
            }
        }
    }

    func windowDidResize(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === mainWindow else { return }
        // Every settings write invalidates all `store.state` readers; persist once when the drag ends.
        guard !window.inLiveResize, !isApplyingRestoredSize else { return }
        persistMainWindowSize(window)
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === mainWindow else { return }
        persistMainWindowSize(window)
    }

    private func persistMainWindowSize(_ window: NSWindow) {
        let content = window.contentLayoutRect
        let width = WindowMetrics.clampedWidth(max(window.contentView?.bounds.width ?? content.width, content.width))
        let height = WindowMetrics.clampedHeight(max(window.contentView?.bounds.height ?? content.height, content.height))
        let settings = store.state.settings
        guard settings.windowWidth != width || settings.windowHeight != height else { return }
        store.updateSettings {
            $0.windowWidth = width
            $0.windowHeight = height
        }
    }
}

/// Escape closes the shared Colors panel (opened from a Settings well) first, then Settings.
private final class SettingsWindow: NSWindow {
    override func cancelOperation(_ sender: Any?) {
        if NSColorPanel.shared.isVisible {
            NSColorPanel.shared.close()
        } else {
            performClose(sender)
        }
    }
}
