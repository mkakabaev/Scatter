import SwiftUI
import AppKit

struct MainWindowView: View {
    @EnvironmentObject private var store: AppStore
    @State private var renameText: String = ""
    /// New identity each Rename… so the alert `TextField` is not reused empty.
    @State private var renameFieldID = UUID()
    /// Collection the Rename… context menu was opened on. Not the active selection.
    @State private var renameCollectionID: UUID?
    @State private var newCollectionName = ""
    @State private var showNewCollection = false
    /// Collection waiting on the Delete confirmation. Only set when it has items.
    @State private var deleteCollectionID: UUID?
    /// Live splitter width while dragging. Nil uses the saved preference.
    @State private var sidebarWidthOverride: Double?

    var body: some View {
        ZStack(alignment: .topTrailing) {
            store.state.settings.backgroundColor.color

            GeometryReader { geo in
                let width = sidebarWidth(in: geo.size.width)
                HStack(spacing: 0) {
                    CollectionSidebar(
                        onRequestNew: { showNewCollection = true },
                        onRequestRename: { collection in
                            renameText = collection.name
                            renameFieldID = UUID()
                            renameCollectionID = collection.id
                        },
                        onRequestDelete: { collection in
                            // Nothing to lose in an empty collection; anything else asks first (no undo).
                            if collection.items.isEmpty {
                                store.deleteCollection(collection.id)
                            } else {
                                deleteCollectionID = collection.id
                            }
                        }
                    )
                    .frame(width: width)

                    SidebarSplitter(
                        width: width,
                        containerWidth: geo.size.width,
                        onChange: { sidebarWidthOverride = $0 },
                        onEnd: { final in
                            store.updateSettings { $0.sidebarWidth = final }
                            sidebarWidthOverride = nil
                        }
                    )
                    .frame(width: CGFloat(SidebarLayout.splitterThickness))
                    .frame(maxHeight: .infinity)

                    CanvasView()
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }

            // Flush with window top-trailing (opposite traffic lights).
            Button {
                store.requestSettings()
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Settings")
            .padding(.top, 6)
            .padding(.trailing, 8)
            .opacity(store.isSearching ? 0.35 : 1)

            // Canvas item drag preview — above sidebar/canvas so the tile can follow over collections.
            itemDragPreviewOverlay
                .zIndex(5)

            if store.isSearching {
                // No opacity transition on the overlay: animating an NSTextField
                // (field editor) on first focus flashes a small frosted “ghost” window.
                SearchOverlayView()
                    .zIndex(10)
            }
        }
        .ignoresSafeArea(edges: .top)
        .frame(minWidth: 640, minHeight: 400)
        .background(KeyMonitor(handler: handleKey))
        .background(
            CollectionWheelMonitor(
                isEnabled: canSwitchCollectionByWheel,
                onStep: { store.selectAdjacentCollection(delta: $0) }
            )
        )
        .alert(
            store.openFailure.map { "Couldn’t Open \($0.itemName)" } ?? "Couldn’t Open Item",
            isPresented: Binding(
                get: { store.openFailure != nil },
                set: { if !$0 { store.clearOpenFailure() } }
            )
        ) {
            Button("OK", role: .cancel) { store.clearOpenFailure() }
            if let command = store.openFailure?.recoveryCommand {
                Button("Copy Command") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(command, forType: .string)
                    store.clearOpenFailure()
                }
            }
        } message: {
            Text(store.openFailure?.message ?? "")
        }
        .alert(
            "Couldn’t Save Layout",
            isPresented: Binding(
                get: { store.saveFailureMessage != nil },
                set: { if !$0 { store.clearSaveFailure() } }
            )
        ) {
            Button("OK", role: .cancel) { store.clearSaveFailure() }
        } message: {
            Text(store.saveFailureMessage ?? "")
        }
        .alert(
            "Couldn’t Load Layout",
            isPresented: Binding(
                get: { store.loadFailureMessage != nil },
                set: { if !$0 { store.clearLoadFailure() } }
            )
        ) {
            Button("OK", role: .cancel) { store.clearLoadFailure() }
        } message: {
            Text(store.loadFailureMessage ?? "")
        }
        .alert(
            "Couldn’t Add Items",
            isPresented: Binding(
                get: { store.ingestFailureMessage != nil },
                set: { if !$0 { store.clearIngestFailure() } }
            )
        ) {
            Button("OK", role: .cancel) { store.clearIngestFailure() }
        } message: {
            Text(store.ingestFailureMessage ?? "")
        }
        .alert("New Collection", isPresented: $showNewCollection) {
            TextField("Name", text: $newCollectionName)
            Button("Cancel", role: .cancel) { newCollectionName = "" }
            Button("Create") {
                let name = newCollectionName.trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty { store.addCollection(named: name) }
                newCollectionName = ""
            }
        }
        .alert("Rename Collection", isPresented: Binding(
            get: { renameCollectionID != nil },
            set: { if !$0 { renameCollectionID = nil } }
        )) {
            TextField("Name", text: $renameText)
                .id(renameFieldID)
            Button("Cancel", role: .cancel) { renameCollectionID = nil }
            Button("Rename") {
                if let id = renameCollectionID {
                    let name = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !name.isEmpty { store.renameCollection(id, to: name) }
                }
                renameCollectionID = nil
            }
        }
        .alert(
            deleteCollectionTitle,
            isPresented: Binding(
                get: { deleteCollectionID != nil },
                set: { if !$0 { deleteCollectionID = nil } }
            )
        ) {
            Button("Cancel", role: .cancel) { deleteCollectionID = nil }
            Button("Delete", role: .destructive) {
                if let id = deleteCollectionID {
                    store.deleteCollection(id)
                }
                deleteCollectionID = nil
            }
        } message: {
            Text(deleteCollectionMessage)
        }
        .onChange(of: showNewCollection) { _, _ in syncCollectionAlertFlag() }
        .onChange(of: renameCollectionID) { _, _ in syncCollectionAlertFlag() }
        .onChange(of: deleteCollectionID) { _, _ in syncCollectionAlertFlag() }
        // Accept keyboard focus for type-to-search / arrows; no system focus ring
        // (that blue rect flashes around the content, especially during live resize).
        .focusable()
        .focusEffectDisabled()
    }

    private func syncCollectionAlertFlag() {
        store.isPresentingCollectionAlert = showNewCollection
            || renameCollectionID != nil
            || deleteCollectionID != nil
    }

    private var collectionPendingDelete: AppState.Collection? {
        guard let id = deleteCollectionID else { return nil }
        return store.state.collections.first { $0.id == id }
    }

    private var deleteCollectionTitle: String {
        guard let collection = collectionPendingDelete else { return "Delete Collection?" }
        return "Delete “\(collection.name)”?"
    }

    private var deleteCollectionMessage: String {
        let count = collectionPendingDelete?.items.count ?? 0
        let items = count == 1 ? "Its 1 item" : "Its \(count) items"
        return "\(items) will be removed from \(AppIdentity.displayName). This can’t be undone."
    }

    /// Floating copy of the dragged canvas tile; global origin → window-local via the root GeometryReader.
    @ViewBuilder
    private var itemDragPreviewOverlay: some View {
        if let preview = store.itemDragPreview,
           let item = store.findItem(preview.itemID) {
            let settings = store.state.settings
            let iconSize = settings.iconSize
            let labelSize = settings.labelSize
            let titleLineLimit = settings.titleLineLimit
            let tileWidth = TileMetrics.tileWidth(iconSize: iconSize)
            let tileHeight = TileMetrics.tileHeight(
                iconSize: iconSize,
                labelSize: labelSize,
                titleLineLimit: titleLineLimit
            )
            GeometryReader { geo in
                let root = geo.frame(in: .global)
                let local = CGPoint(
                    x: preview.globalOrigin.x - root.minX,
                    y: preview.globalOrigin.y - root.minY
                )
                LauncherItemView(
                    item: item,
                    iconSize: iconSize,
                    labelSize: labelSize,
                    titleLineLimit: titleLineLimit,
                    isSelected: false
                )
                .frame(width: tileWidth, height: tileHeight, alignment: .top)
                .offset(x: local.x, y: local.y)
            }
            .allowsHitTesting(false)
        }
    }

    private func sidebarWidth(in containerWidth: CGFloat) -> CGFloat {
        let stored = sidebarWidthOverride ?? store.state.settings.sidebarWidth
        return CGFloat(SidebarLayout.clamped(stored, containerWidth: Double(containerWidth)))
    }

    /// Same gates as ⌘↑ / ⌘↓: launcher is key, not searching, and no alert / palette / text field owns the window.
    private func canSwitchCollectionByWheel(_ event: NSEvent) -> Bool {
        guard store.isMainWindowVisible else { return false }
        guard Self.isLauncherKeyWindow() else { return false }
        guard event.window is LauncherWindow else { return false }
        if store.isSamplingItemBackground { return false }
        if store.isPresentingBlockingUI { return false }
        if store.isSearching { return false }
        if Self.isEditingText() { return false }
        if store.backgroundPickerItemID != nil { return false }
        return true
    }

    private func handleKey(_ event: NSEvent) -> NSEvent? {
        // Space keyUp must run even when QL is key (long-press dismiss / short-press sticky).
        if event.type == .keyUp {
            return handleKeyUp(event)
        }

        guard store.isMainWindowVisible else { return event }
        // Local monitors see app-wide keyDowns — only handle keys when the launcher is key
        // (Settings / other windows must keep typing, Escape, ⌘V, etc.).
        guard Self.isLauncherKeyWindow() else { return event }

        // The system eyedropper must receive Escape (cancel) and the sample click.
        if store.isSamplingItemBackground {
            return event
        }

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

        if store.backgroundPickerItemID != nil {
            if event.keyCode == 53 { // escape — close the palette, keep the window
                store.handleMainWindowCancel()
                return nil
            }
            if event.modifierFlags.contains(.command) {
                return event
            }
            return nil
        }

        if store.isSelectingItems {
            if event.keyCode == 53 { // escape — leave select mode, keep the window
                store.handleMainWindowCancel()
                return nil
            }
            // No open / arrows / type-to-search while selecting (Delete is never batch-remove).
            if event.modifierFlags.contains(.command) {
                if event.keyCode == 126 {
                    store.selectAdjacentCollection(delta: -1)
                    return nil
                }
                if event.keyCode == 125 {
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
            return nil
        }

        if event.modifierFlags.contains(.command) {
            if event.keyCode == 126 { // up
                store.selectAdjacentCollection(delta: -1)
                return nil
            }
            if event.keyCode == 125 { // down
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

        switch event.keyCode {
        case 53: // escape
            store.handleMainWindowCancel()
            return nil
        case 36, 76: // return — ⌘ reveals (same as ⌘-click); plain opens and always hides
            if let id = store.selectedItemID, let item = store.findItem(id) {
                if event.modifierFlags.contains(.command) {
                    let keepOpen = event.modifierFlags.contains(.option)
                    ItemOpener.reveal(item, keepWindowOpen: keepOpen, store: store)
                } else {
                    ItemOpener.open(item, settings: store.state.settings, keepWindowOpen: false, store: store)
                }
            }
            return nil
        case 49: // space — Quick Look (arm on down; keyUp commits or dismisses)
            if Self.isPlainSpace(event) {
                if !event.isARepeat {
                    store.handleSpacePreviewKeyDown()
                }
                return nil
            }
            return event
        case 123, 124, 125, 126: // arrows — canvas neighbor selection
            moveCanvasSelection(keyCode: event.keyCode)
            return nil
        case 51: // delete — start/continue search via backspace only if already searching
            return event
        default:
            break
        }

        // Type-to-search: first character opens the global search overlay (Space is Quick Look only).
        if let chars = event.charactersIgnoringModifiers, chars.count == 1,
           let ch = chars.first,
           !event.modifierFlags.contains(.command),
           !event.modifierFlags.contains(.option),
           !event.modifierFlags.contains(.control) {
            if ch.isLetter || ch.isNumber || ch == "." || ch == "-" || ch == "_" {
                store.appendTypedCharacter(ch)
                return nil
            }
        }
        return event
    }

    /// Finish a Space preview hold. Does not require the launcher to be key — QL steals key on show.
    private func handleKeyUp(_ event: NSEvent) -> NSEvent? {
        guard event.keyCode == 49 else { return event }
        guard Self.isPlainSpace(event) else { return event }
        guard QuickLookPreview.shared.isAwaitingSpaceKeyUp else { return event }
        store.handleSpacePreviewKeyUp()
        return nil
    }

    private static func isPlainSpace(_ event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            .subtracting([.capsLock, .numericPad, .function, .shift])
        return mods.isEmpty
    }

    private func handleSearchKey(_ event: NSEvent) -> NSEvent? {
        switch event.keyCode {
        case 53: // escape — close overlay only; window stays
            store.clearSearch()
            return nil
        case 36, 76: // return — open selected hit (TextField onSubmit also handles this)
            if let id = store.searchSelectedItemID,
               let hit = store.searchResults.first(where: { $0.item.id == id }) {
                let keepOpen = event.modifierFlags.contains(.option)
                if event.modifierFlags.contains(.command) {
                    ItemOpener.reveal(hit.item, keepWindowOpen: keepOpen, store: store)
                } else {
                    ItemOpener.open(hit.item, settings: store.state.settings, keepWindowOpen: keepOpen, store: store)
                }
                if !keepOpen { store.clearSearch() }
                return nil
            }
            return event
        case 125: // down
            store.selectAdjacentSearchResult(delta: 1)
            return nil
        case 126: // up
            store.selectAdjacentSearchResult(delta: -1)
            return nil
        case 51: // delete/backspace — let TextField handle when focused; also sync via Binding
            return event
        default:
            // Let TextField receive typing / paste / etc.
            return event
        }
    }

    /// True when the nonactivating launcher panel is the key window.
    private static func isLauncherKeyWindow() -> Bool {
        NSApp.keyWindow is LauncherWindow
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
                store.setCanvasSelection(seed.id, highlighted: true)
            }
            return
        }
        let target: LauncherItem?
        switch keyCode {
        case 123: // left
            target = Self.nearestOnAxis(from: current, in: items, horizontal: true, forward: false)
        case 124: // right
            target = Self.nearestOnAxis(from: current, in: items, horizontal: true, forward: true)
        case 125: // down
            target = Self.nearestOnAxis(from: current, in: items, horizontal: false, forward: true)
        case 126: // up
            target = Self.nearestOnAxis(from: current, in: items, horizontal: false, forward: false)
        default:
            target = nil
        }
        if let target {
            store.setCanvasSelection(target.id, highlighted: true)
        } else if !store.isCanvasSelectionHighlighted {
            // Mouse-selected item: first arrow reveals the accent without moving.
            store.setCanvasSelection(current.id, highlighted: true)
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
                return a.id.uuidString < b.id.uuidString
            }
    }
}

/// Hairline between the collection panel and the canvas. Hit target is wider than the line.
/// Tracking uses AppKit so live width updates do not cancel the drag.
private struct SidebarSplitter: NSViewRepresentable {
    var width: CGFloat
    var containerWidth: CGFloat
    var onChange: (Double) -> Void
    var onEnd: (Double) -> Void

    func makeNSView(context: Context) -> SidebarSplitterView {
        SidebarSplitterView()
    }

    func updateNSView(_ view: SidebarSplitterView, context: Context) {
        view.currentWidth = width
        view.containerWidth = containerWidth
        view.onChange = onChange
        view.onEnd = onEnd
    }
}

private final class SidebarSplitterView: NSView {
    var currentWidth: CGFloat = SidebarLayout.defaultWidth
    var containerWidth: CGFloat = 900
    var onChange: ((Double) -> Void)?
    var onEnd: ((Double) -> Void)?

    override var isFlipped: Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .resizeLeftRight)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.35).setFill()
        bounds.fill()
        NSColor.white.withAlphaComponent(0.12).setFill()
        NSRect(x: bounds.maxX - 1, y: 0, width: 1, height: bounds.height).fill()
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        let startX = event.locationInWindow.x
        let startWidth = currentWidth
        window.trackEvents(
            matching: [.leftMouseDragged, .leftMouseUp],
            timeout: NSEvent.foreverDuration,
            mode: .eventTracking
        ) { event, stop in
            guard let event else { return }
            let next = SidebarLayout.clamped(
                Double(startWidth + (event.locationInWindow.x - startX)),
                containerWidth: Double(self.containerWidth)
            )
            if event.type == .leftMouseUp {
                self.onEnd?(next)
                stop.pointee = true
            } else {
                self.onChange?(next)
            }
        }
    }
}
