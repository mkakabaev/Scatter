import AppKit
import SwiftUI

extension MainWindowView {
    /// Same gates as ⌘↑ / ⌘↓: launcher is key, not searching, and no alert / palette / text field owns the window.
    func canSwitchCollectionByWheel(_ event: NSEvent) -> Bool {
        guard store.isMainWindowVisible else { return false }
        guard LauncherWindow.isKey else { return false }
        guard event.window is LauncherWindow else { return false }
        if store.isPresentingBlockingUI { return false }
        if store.isSearching { return false }
        if Self.isEditingText() { return false }
        if store.backgroundPicker != nil { return false }
        return true
    }

    func handleKey(_ event: NSEvent) -> NSEvent? {
        // Space keyUp must run even when QL is key (long-press dismiss / short-press sticky).
        if event.type == .keyUp {
            return handleKeyUp(event)
        }

        // Sticky QL makes the panel key — Space must still close via AppStore (SPEC), not QL alone.
        // A Rename field or alert keeps its Space.
        if event.type == .keyDown,
           Self.isPlainSpace(event),
           !event.isARepeat,
           QuickLookPreview.shared.isSticky,
           !store.isPresentingBlockingUI,
           !Self.isEditingText() {
            store.handleSpacePreviewKeyDown()
            return nil
        }

        guard store.isMainWindowVisible else { return event }
        // Colors can be key while the well still forwards cancel to the launcher.
        // Swallow Escape here so we close the picker and never hide the window — only for the
        // launcher's own Colors session, with the launcher or Colors key and no alert up
        // (Settings wells and alerts keep their Escape).
        if event.type == .keyDown,
           event.keyCode == KeyCode.escape.rawValue,
           ItemColorPanel.isLauncherSession,
           LauncherWindow.isKey || ItemColorPanel.ownsKeyWindow,
           !store.isPresentingBlockingUI {
            store.handleMainWindowCancel()
            return nil
        }
        // Local monitors see app-wide keyDowns — only handle keys when the launcher is key
        // (Settings / other windows must keep typing, Escape, ⌘V, etc.).
        guard LauncherWindow.isKey else { return event }

        // Blocking alerts / Finder-drop Open With choice / item or collection Rename — do not paste, search, or Escape-hide under them.
        if store.isPresentingBlockingUI {
            return event
        }

        // While searching, let the TextField handle normal typing; only intercept navigation / escape / return.
        // (Must run before the text-editing bypass — search field is an NSTextField.)
        if store.isSearching {
            return handleSearchKey(event)
        }

        // Alerts (Rename / New Collection) and other text fields must keep arrows, Return, Escape, typing.
        if Self.isEditingText() {
            return event
        }

        // ⌘V — paste Finder paths / http(s) from the clipboard onto the canvas.
        // Runs before the background-picker swallow so paste still works with the palette open.
        if Self.isCommandOnly(event),
           let chars = event.charactersIgnoringModifiers,
           chars.lowercased() == "v" {
            store.requestPaste()
            return nil
        }

        if store.backgroundPicker != nil {
            if event.keyCode == KeyCode.escape.rawValue { // close the palette, keep the window
                store.handleMainWindowCancel()
                return nil
            }
            if event.modifierFlags.contains(.command) {
                return event
            }
            return nil
        }

        if store.isMultiSelecting {
            if event.keyCode == KeyCode.escape.rawValue { // clear multi-select, keep the window
                store.handleMainWindowCancel()
                return nil
            }
            // No open / Space while multi-selecting (Delete is never batch-remove).
            // Type-to-search still starts a session; the multi-selection stays under the overlay.
            if handleTypeToSearch(event) {
                return nil
            }
            if event.modifierFlags.contains(.command) {
                if event.keyCode == KeyCode.upArrow.rawValue {
                    store.selectAdjacentCollection(delta: -1)
                    return nil
                }
                if event.keyCode == KeyCode.downArrow.rawValue {
                    store.selectAdjacentCollection(delta: 1)
                    return nil
                }
                if let chars = event.charactersIgnoringModifiers {
                    if chars == "," {
                        store.requestSettings()
                        return nil
                    }
                    if let number = Int(chars), (1...9).contains(number) {
                        store.selectCollection(index: number - 1)
                        return nil
                    }
                }
            }
            switch KeyCode(rawValue: event.keyCode) {
            case .leftArrow, .rightArrow, .downArrow, .upArrow: // collapse to top-left selected; next arrow navigates
                collapseMultiSelectionToTopLeft()
            default:
                break
            }
            return nil
        }

        if event.modifierFlags.contains(.command) {
            if event.keyCode == KeyCode.upArrow.rawValue {
                store.selectAdjacentCollection(delta: -1)
                return nil
            }
            if event.keyCode == KeyCode.downArrow.rawValue {
                store.selectAdjacentCollection(delta: 1)
                return nil
            }
            if let chars = event.charactersIgnoringModifiers {
                if chars == "," {
                    store.requestSettings()
                    return nil
                }
                if let number = Int(chars), (1...9).contains(number) {
                    store.selectCollection(index: number - 1)
                    return nil
                }
            }
        }

        switch KeyCode(rawValue: event.keyCode) {
        case .escape:
            store.handleMainWindowCancel()
            return nil
        case .return, .keypadEnter: // ⌘ reveals (same as ⌘-click); plain opens and always hides
            guard let item = store.ensureCanvasSelection(fallbackItemID: {
                WindowBackgroundDragView.itemIDUnderMouse()
            }) else {
                Feedback.somethingWentWrong()
                return nil
            }
            if event.modifierFlags.contains(.command) {
                LauncherOpen.reveal(item, store: store, policy: .respectOption)
            } else {
                // Plain Return always dismisses (Option does not keep the window).
                LauncherOpen.open(item, store: store, policy: .alwaysDismiss)
            }
            return nil
        case .space: // Quick Look (arm on down; keyUp commits or dismisses)
            if Self.isPlainSpace(event) {
                if !event.isARepeat {
                    store.handleSpacePreviewKeyDown(fallbackItemID: {
                        WindowBackgroundDragView.itemIDUnderMouse()
                    })
                }
                return nil
            }
            return event
        case .leftArrow, .rightArrow, .downArrow, .upArrow: // canvas neighbor selection
            moveCanvasSelection(keyCode: event.keyCode)
            return nil
        case .delete: // start/continue search via backspace only if already searching
            return event
        case nil:
            break
        }

        if handleTypeToSearch(event) {
            return nil
        }
        return event
    }

    /// Type-to-search: first character opens the global search overlay (Space is Quick Look only).
    private func handleTypeToSearch(_ event: NSEvent) -> Bool {
        guard let chars = event.charactersIgnoringModifiers, chars.count == 1,
              let ch = chars.first,
              !event.modifierFlags.contains(.command),
              !event.modifierFlags.contains(.option),
              !event.modifierFlags.contains(.control) else { return false }
        guard ch.isLetter || ch.isNumber || ch == "." || ch == "-" || ch == "_" else { return false }
        store.appendTypedCharacter(ch)
        return true
    }

    /// Finish a Space preview hold. Does not require the launcher to be key — QL steals key on show.
    private func handleKeyUp(_ event: NSEvent) -> NSEvent? {
        guard Self.isPlainSpace(event) else { return event }
        guard QuickLookPreview.shared.isAwaitingSpaceKeyUp else { return event }
        store.handleSpacePreviewKeyUp()
        return nil
    }

    private static func isPlainSpace(_ event: NSEvent) -> Bool {
        guard event.keyCode == KeyCode.space.rawValue else { return false }
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            .subtracting([.capsLock, .numericPad, .function, .shift])
        return mods.isEmpty
    }

    private func handleSearchKey(_ event: NSEvent) -> NSEvent? {
        switch KeyCode(rawValue: event.keyCode) {
        case .escape: // close overlay only; window stays
            store.clearSearch()
            return nil
        case .return, .keypadEnter: // open selected hit (TextField onSubmit also handles this)
            if let id = store.searchSession?.selectedItemID,
               let hit = store.searchResults.first(where: { $0.item.id == id }) {
                let keepOpen = event.modifierFlags.contains(.option)
                if event.modifierFlags.contains(.command) {
                    LauncherOpen.reveal(hit.item, store: store, policy: .respectOption)
                } else {
                    LauncherOpen.open(hit.item, store: store, policy: .respectOption)
                }
                if !keepOpen { store.clearSearch() }
                return nil
            }
            return event
        case .downArrow:
            store.selectAdjacentSearchResult(delta: 1)
            return nil
        case .upArrow:
            store.selectAdjacentSearchResult(delta: -1)
            return nil
        case .delete: // let TextField handle when focused; also sync via Binding
            return event
        default:
            if event.modifierFlags.contains(.command),
               event.charactersIgnoringModifiers == "," {
                store.requestSettings()
                return nil
            }
            // Let TextField receive typing / paste / etc.
            return event
        }
    }

    /// True when an alert TextField / field editor (or any NSText*) is first responder.
    private static func isEditingText() -> Bool {
        let responder = NSApp.keyWindow?.firstResponder
        return responder is NSTextView || responder is NSTextField
    }

    /// Command without Option/Control (Shift alone is fine — e.g. ⌘⇧V).
    private static func isCommandOnly(_ event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            .subtracting([.shift, .capsLock, .numericPad, .function])
        return mods == .command
    }

    private func moveCanvasSelection(keyCode: UInt16) {
        let items = store.visibleItems
        guard !items.isEmpty else { return }
        // Nil or an ID outside the open collection: any arrow seeds top-left (no neighbor jump).
        guard let current = items.first(where: { $0.id == store.selectedItemID }) else {
            if let seed = Self.topLeftItem(in: items) {
                store.setCanvasSelection(seed.id)
            }
            return
        }
        let target: LauncherItem?
        switch KeyCode(rawValue: keyCode) {
        case .leftArrow:
            target = Self.nearestOnAxis(from: current, in: items, horizontal: true, forward: false)
        case .rightArrow:
            target = Self.nearestOnAxis(from: current, in: items, horizontal: true, forward: true)
        case .downArrow:
            target = Self.nearestOnAxis(from: current, in: items, horizontal: false, forward: true)
        case .upArrow:
            target = Self.nearestOnAxis(from: current, in: items, horizontal: false, forward: false)
        default:
            target = nil
        }
        if let target {
            store.setCanvasSelection(target.id)
        }
    }

    private func collapseMultiSelectionToTopLeft() {
        let selected = store.visibleItems.filter { store.selectedItemIDs.contains($0.id) }
        if let seed = Self.topLeftItem(in: selected) {
            store.setCanvasSelection(seed.id)
        }
    }

    /// Lowest `gridRow`, then lowest `gridColumn` (grid is source of truth for placement).
    private static func topLeftItem(in items: [LauncherItem]) -> LauncherItem? {
        items.min { a, b in
            if a.gridRow != b.gridRow { return a.gridRow < b.gridRow }
            if a.gridColumn != b.gridColumn { return a.gridColumn < b.gridColumn }
            return a.id.uuidString < b.id.uuidString
        }
    }

    /// Arrow neighbor: prefer the pressed axis (same row for ←/→, same column for ↑/↓),
    /// then the closest cell along that axis. Avoids Euclidean jumps onto a nearer diagonal.
    private static func nearestOnAxis(
        from current: LauncherItem,
        in items: [LauncherItem],
        horizontal: Bool,
        forward: Bool
    ) -> LauncherItem? {
        items
            .filter { item in
                guard item.id != current.id else { return false }
                if horizontal {
                    return forward ? item.gridColumn > current.gridColumn : item.gridColumn < current.gridColumn
                }
                return forward ? item.gridRow > current.gridRow : item.gridRow < current.gridRow
            }
            .min { a, b in
                let aPerp = abs(horizontal ? a.gridRow - current.gridRow : a.gridColumn - current.gridColumn)
                let bPerp = abs(horizontal ? b.gridRow - current.gridRow : b.gridColumn - current.gridColumn)
                if aPerp != bPerp { return aPerp < bPerp }
                let aAlong = abs(horizontal ? a.gridColumn - current.gridColumn : a.gridRow - current.gridRow)
                let bAlong = abs(horizontal ? b.gridColumn - current.gridColumn : b.gridRow - current.gridRow)
                if aAlong != bAlong { return aAlong < bAlong }
                // Stable keyboard focus: prefer lower column, then lower row (not UUID order).
                if a.gridColumn != b.gridColumn { return a.gridColumn < b.gridColumn }
                return a.gridRow < b.gridRow
            }
    }
}
