import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Empty-area hit target: click runs `onClick`; drag past a small threshold moves the window.
/// Uses AppKit so `performDrag(with:)` receives the original mouse-down event.
/// Finder / browser drops are handled here too — SwiftUI `.onDrop` on an `NSViewRepresentable`
/// often shows the green-plus cursor but never completes `NSItemProvider` loads for regular files.
/// Canvas item reposition uses `NSDraggingSession` (tiles are display-only; this view owns the pointer).
struct WindowBackgroundDragView: NSViewRepresentable {
    struct MenuItem {
        var title: String
        var isSeparator: Bool = false
        /// Evaluated when the menu opens; `nil` means always enabled. Ignored for separators/submenus.
        var isEnabled: ((CGPoint) -> Bool)? = nil
        /// Canvas/local point where the context menu was opened (flipped view coords).
        var action: (CGPoint) -> Void = { _ in }
        /// When non-nil, this entry is a submenu titled `title`.
        var children: [MenuItem]? = nil
        /// App icon (or other) shown on the row via `NSMenuItem.image`.
        var image: NSImage? = nil
        /// When true, title uses the bold menu font (`attributedTitle`).
        var isBold: Bool = false
        /// When true, row shows a system checkbox (`NSMenuItem.state = .on`).
        var isOn: Bool = false

        static func separator() -> MenuItem {
            MenuItem(title: "", isSeparator: true)
        }

        static func submenu(title: String, children: [MenuItem]) -> MenuItem {
            MenuItem(title: title, children: children)
        }

        init(
            title: String,
            image: NSImage? = nil,
            isBold: Bool = false,
            isOn: Bool = false,
            isEnabled: ((CGPoint) -> Bool)? = nil,
            action: @escaping (CGPoint) -> Void
        ) {
            self.title = title
            self.isSeparator = false
            self.isEnabled = isEnabled
            self.action = action
            self.children = nil
            self.image = image
            self.isBold = isBold
            self.isOn = isOn
        }

        private init(title: String, isSeparator: Bool) {
            self.title = title
            self.isSeparator = isSeparator
            self.isEnabled = nil
            self.action = { _ in }
            self.children = nil
            self.image = nil
            self.isBold = false
            self.isOn = false
        }

        private init(title: String, children: [MenuItem]) {
            self.title = title
            self.isSeparator = false
            self.isEnabled = nil
            self.action = { _ in }
            self.children = children
            self.image = nil
            self.isBold = false
            self.isOn = false
        }
    }

    struct ItemFrame {
        var id: UUID
        var frame: CGRect
    }

    /// Canvas tile pointer + internal drop (nil on sidebar chrome / pass-through overlay).
    struct ItemDragHandling {
        var isSelectingItems: () -> Bool
        /// Short click (no drag). Select-mode toggles; otherwise open / modifiers.
        var onItemClick: (UUID) -> Void
        var dragImage: (UUID) -> NSImage?
        /// Private id + optional public file/URL types for outside-app drops.
        var makeDragWriter: (UUID) -> ItemDragPasteboard.DragWriter
        var onSessionBegan: (UUID, Bool /* hideSource */, CGSize /* grabOffset */) -> Void
        var onHideSourceChanged: (Bool) -> Void
        var onSessionEnded: () -> Void
        /// Dock Trash (outside session ended with `.delete`) — remove tile only.
        var onExternalDelete: (UUID) -> Void
        /// Internal drag over canvas. `cursorInView` is flipped view coords; return whether the
        /// lattice accepts (shows snap UI). `isCopy` reflects Option at this update.
        var onInternalDragUpdated: (UUID, CGPoint, Bool /* isCopy */) -> Bool
        var onInternalDragExited: () -> Void
        /// Commit internal drop on canvas. Return false to reject (slide-back).
        var onInternalDrop: (UUID, CGPoint, Bool /* isCopy */) -> Bool
    }

    var onClick: () -> Void
    /// Right-click menu for empty canvas / sidebar padding (AppKit — reliable over NSView).
    var contextMenuItems: [MenuItem] = []
    /// Called when the empty-area context menu is about to appear.
    var onContextMenuOpen: (() -> Void)? = nil
    /// Pasteboard ingest result and drop point in flipped view coordinates.
    var onURLsDropped: ((PasteboardContents, CGPoint) -> Void)? = nil
    /// True while an accepted Finder/browser drag is inside this view. Fired only on transitions.
    var onExternalDragChanged: ((Bool) -> Void)? = nil
    /// When true, ordinary clicks pass through (`hitTest` returns nil). Drag routing still
    /// uses registered pasteboard types and z-order, so this view can sit above tiles.
    var passesMouseEventsThrough: Bool = false
    /// Canvas item frames in this view’s flipped coordinates (for item context-menu hit-testing).
    var itemFrames: [ItemFrame] = []
    /// When set, right-click on an item pops this AppKit menu (tiles sit above this view, so the
    /// local monitor consumes the event — SwiftUI `.contextMenu` cannot show `NSMenuItem.image`).
    var itemContextMenuItems: ((UUID) -> [MenuItem])? = nil
    /// Regions of this view covered by controls drawn above the tiles (palette, selection bar),
    /// in the same flipped coordinates as `itemFrames`. A right-click inside one is not an item hit.
    var itemContextMenuBlockedRects: [CGRect] = []
    var itemDragHandling: ItemDragHandling? = nil

    func makeNSView(context: Context) -> WindowBackgroundDragNSView {
        let view = WindowBackgroundDragNSView()
        apply(to: view)
        return view
    }

    func updateNSView(_ nsView: WindowBackgroundDragNSView, context: Context) {
        apply(to: nsView)
    }

    private func apply(to view: WindowBackgroundDragNSView) {
        view.onClick = onClick
        view.contextMenuItems = contextMenuItems
        view.onContextMenuOpen = onContextMenuOpen
        view.onURLsDropped = onURLsDropped
        view.onExternalDragChanged = onExternalDragChanged
        view.passesMouseEventsThrough = passesMouseEventsThrough
        // Canvas is the only surface that ingests Finder/URL drops; sidebar chrome does not.
        view.isCanvasDropTarget = onURLsDropped != nil
        view.itemFrames = itemFrames
        view.itemContextMenuItems = itemContextMenuItems
        view.itemContextMenuBlockedRects = itemContextMenuBlockedRects
        view.itemDragHandling = itemDragHandling
        view.updateItemContextMenuMonitoring()
        view.registerDraggedTypes()
    }
}

final class WindowBackgroundDragNSView: NSView, NSDraggingSource {
    /// Stable lookup for ⌘V placement — avoids ambiguous walks when multiple drag views exist.
    private static let canvasDropIdentifier = NSUserInterfaceItemIdentifier("scatter.canvasDrop")

    var onClick: (() -> Void)?
    var contextMenuItems: [WindowBackgroundDragView.MenuItem] = []
    var onContextMenuOpen: (() -> Void)?
    var onURLsDropped: ((PasteboardContents, CGPoint) -> Void)?
    var onExternalDragChanged: ((Bool) -> Void)?
    var passesMouseEventsThrough = false
    /// True when this view is the canvas drop surface (set from `onURLsDropped != nil`).
    fileprivate var isCanvasDropTarget = false {
        didSet {
            identifier = isCanvasDropTarget ? Self.canvasDropIdentifier : nil
        }
    }
    var itemFrames: [WindowBackgroundDragView.ItemFrame] = []
    var itemContextMenuItems: ((UUID) -> [WindowBackgroundDragView.MenuItem])?
    var itemContextMenuBlockedRects: [CGRect] = []
    var itemDragHandling: WindowBackgroundDragView.ItemDragHandling?

    private var lastMenuPoint: CGPoint = .zero
    /// Retains leaf-item targets for the open context menu.
    private var menuHandlers: [ContextMenuHandler] = []

    private var rightMouseMonitor: Any?

    /// Match historical item-drag threshold in `CanvasView`.
    private let dragThreshold: CGFloat = 4
    /// Cache `PasteboardIngest.read` across `draggingUpdated` for the same pasteboard generation.
    private var acceptCacheChangeCount: Int?
    private var acceptCacheResult = false
    /// Last value sent to `onExternalDragChanged`, so `draggingUpdated` does not republish.
    private var externalDragActive = false
    /// True while an accepted internal item drag is over this canvas (snap UI).
    private var internalDragActive = false
    /// Active canvas item drag (for outside mask + Trash). Cleared in `draggingSession:endedAt:`.
    private var activeItemDragID: UUID?
    /// Whether the active item drag published `fileURL` / `public.url` (apps: false).
    private var activeItemDragAllowsExternalCopy = false
    /// Temp webloc / pasted-image link for the in-flight session.
    private var activeDragEndCleanup: (() -> Void)?
    /// Temps from finished sessions — kept until the next drag (or safety delay) so Finder
    /// “Keep Both” / slow copies still find the source (`-43` if we delete too soon).
    private var pendingDragTempCleanups: [() -> Void] = []
    private var pendingDragTempSafetyWorkItem: DispatchWorkItem?
    /// Last-resort orphan cleanup if the user never starts another drag.
    private static let dragTempSafetyCleanupDelay: TimeInterval = 5 * 60

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        if passesMouseEventsThrough { return nil }
        return super.hitTest(point)
    }

    /// Prefer the tagged canvas drop view over a generic `onURLsDropped` walk.
    static func canvasDropTarget(in root: NSView?) -> WindowBackgroundDragNSView? {
        guard let root else { return nil }
        if let drag = root as? WindowBackgroundDragNSView, drag.isCanvasDropTarget {
            return drag
        }
        for child in root.subviews {
            if let found = canvasDropTarget(in: child) { return found }
        }
        return nil
    }

    /// Canvas surface that owns tile frames (not the pass-through drop overlay).
    private static func canvasItemHitTarget(in root: NSView?) -> WindowBackgroundDragNSView? {
        guard let root else { return nil }
        if let drag = root as? WindowBackgroundDragNSView,
           drag.isCanvasDropTarget,
           drag.itemContextMenuItems != nil {
            return drag
        }
        for child in root.subviews {
            if let found = canvasItemHitTarget(in: child) { return found }
        }
        return nil
    }

    /// Tile under the mouse in the visible launcher window, if any (same hit rules as item context menus).
    static func itemIDUnderMouse() -> UUID? {
        guard let window = NSApp.windows.first(where: { $0 is LauncherWindow && $0.isVisible }),
              let canvas = canvasItemHitTarget(in: window.contentView) else {
            return nil
        }
        let windowPoint = window.convertPoint(fromScreen: NSEvent.mouseLocation)
        let local = canvas.convert(windowPoint, from: nil)
        return canvas.itemID(at: local)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerDraggedTypes()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    fileprivate func registerDraggedTypes() {
        var types: [NSPasteboard.PasteboardType] = [
            .fileURL,
            .URL,
            NSPasteboard.PasteboardType(UTType.url.identifier),
            NSPasteboard.PasteboardType(UTType.fileURL.identifier),
        ]
        // Only the canvas surface that owns `itemDragHandling` accepts internal item drags.
        // The pass-through Finder overlay must NOT register this type — it sits above the
        // canvas and would swallow the session with a permanent reject (no snap UI / no drop).
        if itemDragHandling != nil {
            types.append(ItemDragPasteboard.pasteboardType)
        }
        registerForDraggedTypes(types)
    }

    deinit {
        tearDownItemContextMenuMonitoring()
    }

    fileprivate func updateItemContextMenuMonitoring() {
        if itemContextMenuItems != nil {
            installItemContextMenuMonitoring()
        } else {
            tearDownItemContextMenuMonitoring()
        }
    }

    private func installItemContextMenuMonitoring() {
        guard rightMouseMonitor == nil else { return }
        rightMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: .rightMouseDown) { [weak self] event in
            guard let self else { return event }
            // Tiles sit above this NSView, so `menu(for:)` is not asked for item hits. Consume the
            // event and pop an AppKit menu so browser rows can use `NSMenuItem.image` / bold titles.
            guard let itemID = self.itemIDAtEvent(event),
                  let builder = self.itemContextMenuItems else {
                return event
            }
            let items = builder(itemID)
            guard !items.isEmpty else { return event }

            let point = self.convert(event.locationInWindow, from: nil)
            self.lastMenuPoint = point
            self.menuHandlers.removeAll(keepingCapacity: true)
            let menu = self.buildMenu(from: items, point: point)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                NSMenu.popUpContextMenu(menu, with: event, for: self)
            }
            return nil
        }
    }

    private func itemIDAtEvent(_ event: NSEvent) -> UUID? {
        guard let window, event.window === window else { return nil }
        return itemID(at: convert(event.locationInWindow, from: nil))
    }

    /// Hit-test in this view’s flipped coordinates. Blocked chrome (palette / selection bar) wins over tiles.
    private func itemID(at point: CGPoint) -> UUID? {
        guard bounds.contains(point) else { return nil }
        // The monitor sees every right-click in the window, including ones on a control that
        // covers a tile. Those belong to the control, not to the tile underneath.
        guard !itemContextMenuBlockedRects.contains(where: { $0.contains(point) }) else { return nil }
        return itemFrames.last(where: { $0.frame.contains(point) })?.id
    }

    private func tearDownItemContextMenuMonitoring() {
        if let rightMouseMonitor {
            NSEvent.removeMonitor(rightMouseMonitor)
        }
        rightMouseMonitor = nil
    }

    // MARK: - Context menu

    override func menu(for event: NSEvent) -> NSMenu? {
        guard !contextMenuItems.isEmpty else { return nil }
        lastMenuPoint = convert(event.locationInWindow, from: nil)
        // Item menus are owned by the right-mouse monitor (`itemContextMenuItems`).
        if itemFrames.contains(where: { $0.frame.contains(lastMenuPoint) }) {
            return nil
        }
        if itemContextMenuBlockedRects.contains(where: { $0.contains(lastMenuPoint) }) {
            return nil
        }
        menuHandlers.removeAll(keepingCapacity: true)
        onContextMenuOpen?()
        return buildMenu(from: contextMenuItems, point: lastMenuPoint)
    }

    private func buildMenu(
        from items: [WindowBackgroundDragView.MenuItem],
        point: CGPoint
    ) -> NSMenu {
        let menu = NSMenu()
        // Without this, AppKit re-enables items that have a valid target/action.
        menu.autoenablesItems = false
        for item in items {
            if item.isSeparator {
                menu.addItem(.separator())
                continue
            }
            if let children = item.children {
                let mi = NSMenuItem(title: item.title, action: nil, keyEquivalent: "")
                mi.submenu = buildMenu(from: children, point: point)
                // Disable the parent when every leaf under it is disabled.
                mi.isEnabled = hasEnabledLeaf(in: children, point: point)
                menu.addItem(mi)
                continue
            }
            let enabled = item.isEnabled?(point) ?? true
            let handler = ContextMenuHandler(point: point, isEnabled: enabled, run: item.action)
            menuHandlers.append(handler)
            let mi = NSMenuItem(
                title: item.title,
                action: #selector(ContextMenuHandler.invoke(_:)),
                keyEquivalent: ""
            )
            mi.target = handler
            mi.isEnabled = enabled
            mi.state = item.isOn ? .on : .off
            if item.isBold {
                let size = NSFont.menuFont(ofSize: 0).pointSize
                mi.attributedTitle = NSAttributedString(
                    string: item.title,
                    attributes: [.font: NSFont.boldSystemFont(ofSize: size)]
                )
            }
            if let image = item.image {
                mi.image = image
                Self.forceMenuImageVisible(mi)
            }
            menu.addItem(mi)
        }
        return menu
    }

    /// macOS 26+ may hide menu images unless visibility is forced (SwiftUI Label never reaches here).
    private static func forceMenuImageVisible(_ item: NSMenuItem) {
        let key = "preferredImageVisibility"
        guard item.responds(to: NSSelectorFromString("setPreferredImageVisibility:")) else { return }
        // `NSImageVisibility.visible` / UIKit equivalent raw value is 1.
        item.setValue(1, forKey: key)
    }

    private func hasEnabledLeaf(
        in items: [WindowBackgroundDragView.MenuItem],
        point: CGPoint
    ) -> Bool {
        for item in items {
            if item.isSeparator { continue }
            if let children = item.children {
                if hasEnabledLeaf(in: children, point: point) { return true }
                continue
            }
            if item.isEnabled?(point) ?? true { return true }
        }
        return false
    }
}

/// Leaf context-menu action target. Kept alive by `WindowBackgroundDragNSView.menuHandlers`.
private final class ContextMenuHandler: NSObject {
    private let point: CGPoint
    private let isEnabled: Bool
    private let run: (CGPoint) -> Void

    init(point: CGPoint, isEnabled: Bool, run: @escaping (CGPoint) -> Void) {
        self.point = point
        self.isEnabled = isEnabled
        self.run = run
    }

    @objc func invoke(_ sender: Any?) {
        guard isEnabled else { return }
        run(point)
    }
}

extension WindowBackgroundDragNSView {
    // MARK: - Dragging destination

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        clearAcceptCache()
        return draggingUpdated(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        if let itemID = ItemDragPasteboard.itemID(from: sender.draggingPasteboard) {
            return updateInternalDrag(sender, itemID: itemID)
        }
        let operation: NSDragOperation = canAcceptExternal(sender) ? .copy : []
        setExternalDragActive(operation == .copy)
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
        if ItemDragPasteboard.containsInternalItem(sender.draggingPasteboard) {
            guard itemDragHandling != nil else { return false }
            let point = convert(sender.draggingLocation, from: nil)
            guard let itemID = ItemDragPasteboard.itemID(from: sender.draggingPasteboard) else {
                return false
            }
            let isCopy = NSEvent.modifierFlags.contains(.option)
            return itemDragHandling?.onInternalDragUpdated(itemID, point, isCopy) ?? false
        }
        return canAcceptExternal(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer {
            clearAcceptCache()
            setExternalDragActive(false)
            setInternalDragActive(false)
        }
        if let itemID = ItemDragPasteboard.itemID(from: sender.draggingPasteboard) {
            guard let handling = itemDragHandling else { return false }
            // Back canvas + pass-through overlay can both be asked; commit once.
            guard Self.claimDrop(changeCount: sender.draggingPasteboard.changeCount) else { return true }
            let point = convert(sender.draggingLocation, from: nil)
            let isCopy = NSEvent.modifierFlags.contains(.option)
            let ok = handling.onInternalDrop(itemID, point, isCopy)
            handling.onInternalDragExited()
            return ok
        }
        guard let onURLsDropped else { return false }
        // The pass-through overlay and the canvas view behind it can both be registered.
        // AppKit delivers the drop to one of them; ignore a second delivery of the same drag.
        guard Self.claimDrop(changeCount: sender.draggingPasteboard.changeCount) else { return true }
        let point = convert(sender.draggingLocation, from: nil)
        let contents = PasteboardIngest.read(from: sender.draggingPasteboard)
        guard !contents.isEmpty else { return false }
        onURLsDropped(contents, point)
        return true
    }

    private func updateInternalDrag(_ sender: NSDraggingInfo, itemID: UUID) -> NSDragOperation {
        guard let handling = itemDragHandling else {
            setInternalDragActive(false)
            return []
        }
        setExternalDragActive(false)
        let point = convert(sender.draggingLocation, from: nil)
        let isCopy = NSEvent.modifierFlags.contains(.option)
        let accepted = handling.onInternalDragUpdated(itemID, point, isCopy)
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

    private func canAcceptExternal(_ sender: NSDraggingInfo) -> Bool {
        guard onURLsDropped != nil else { return false }
        // Internal item drags must not fall through to Finder ingest.
        if ItemDragPasteboard.containsInternalItem(sender.draggingPasteboard) {
            return false
        }
        let changeCount = sender.draggingPasteboard.changeCount
        if acceptCacheChangeCount == changeCount {
            return acceptCacheResult
        }
        acceptCacheChangeCount = changeCount
        acceptCacheResult = !PasteboardIngest.read(from: sender.draggingPasteboard).isEmpty
        return acceptCacheResult
    }

    private func clearAcceptCache() {
        acceptCacheChangeCount = nil
        acceptCacheResult = false
    }

    // MARK: - NSDraggingSource

    func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        if context == .withinApplication {
            return [.move, .copy]
        }
        // Outside: never `.move`. Apps / unresolved → Trash-only; others also `.copy`.
        return activeItemDragAllowsExternalCopy ? [.copy, .delete] : [.delete]
    }

    func draggingSession(_ session: NSDraggingSession, movedTo screenPoint: NSPoint) {
        let hideSource = !NSEvent.modifierFlags.contains(.option)
        itemDragHandling?.onHideSourceChanged(hideSource)
    }

    func draggingSession(
        _ session: NSDraggingSession,
        endedAt screenPoint: NSPoint,
        operation: NSDragOperation
    ) {
        let deletedID = (operation == .delete) ? activeItemDragID : nil
        activeItemDragID = nil
        activeItemDragAllowsExternalCopy = false
        if let cleanup = activeDragEndCleanup {
            activeDragEndCleanup = nil
            pendingDragTempCleanups.append(cleanup)
            schedulePendingDragTempSafetyCleanup()
        }
        if let deletedID {
            itemDragHandling?.onExternalDelete(deletedID)
        }
        itemDragHandling?.onSessionEnded()
    }

    /// Drop temps from prior sessions before creating new ones.
    private func flushPendingDragTempCleanups() {
        pendingDragTempSafetyWorkItem?.cancel()
        pendingDragTempSafetyWorkItem = nil
        let pending = pendingDragTempCleanups
        pendingDragTempCleanups = []
        pending.forEach { $0() }
    }

    /// Quit path: also fold in the in-flight session cleanup (drag may not have ended).
    private func flushDragTempsForTerminate() {
        if let cleanup = activeDragEndCleanup {
            activeDragEndCleanup = nil
            pendingDragTempCleanups.append(cleanup)
        }
        flushPendingDragTempCleanups()
    }

    /// Walk every launcher window’s canvas drop view and delete deferred paste/webloc temps.
    static func flushAllDragTempsForTerminate() {
        for window in NSApp.windows {
            canvasDropTarget(in: window.contentView)?.flushDragTempsForTerminate()
        }
    }

    private func schedulePendingDragTempSafetyCleanup() {
        pendingDragTempSafetyWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.flushPendingDragTempCleanups()
        }
        pendingDragTempSafetyWorkItem = work
        DispatchQueue.main.asyncAfter(
            deadline: .now() + Self.dragTempSafetyCleanupDelay,
            execute: work
        )
    }

    // MARK: - Pointer: item drag session or window drag

    override func mouseDown(with event: NSEvent) {
        guard event.type == .leftMouseDown, let window else { return }
        let local = convert(event.locationInWindow, from: nil)

        if let handling = itemDragHandling,
           let itemID = itemID(at: local) {
            trackItemPointer(event: event, itemID: itemID, handling: handling)
            return
        }

        trackWindowDrag(event: event)
    }

    private func trackItemPointer(
        event: NSEvent,
        itemID: UUID,
        handling: WindowBackgroundDragView.ItemDragHandling
    ) {
        guard let window else { return }
        let start = event.locationInWindow
        var beganSession = false

        window.trackEvents(
            matching: [.leftMouseDragged, .leftMouseUp],
            timeout: NSEvent.foreverDuration,
            mode: .eventTracking
        ) { tracked, stop in
            guard let tracked else { return }
            if tracked.type == .leftMouseUp {
                if !beganSession {
                    DispatchQueue.main.async { handling.onItemClick(itemID) }
                }
                stop.pointee = true
                return
            }
            if beganSession { return }
            let dx = tracked.locationInWindow.x - start.x
            let dy = tracked.locationInWindow.y - start.y
            guard hypot(dx, dy) >= self.dragThreshold else { return }
            // Select mode: click toggles only — keep tracking until mouseUp.
            if handling.isSelectingItems() { return }
            beganSession = true
            self.beginItemDraggingSession(itemID: itemID, event: event, handling: handling)
            stop.pointee = true
        }
    }

    private func beginItemDraggingSession(
        itemID: UUID,
        event: NSEvent,
        handling: WindowBackgroundDragView.ItemDragHandling
    ) {
        guard let frame = itemFrames.first(where: { $0.id == itemID })?.frame else { return }
        let mouse = convert(event.locationInWindow, from: nil)
        let grabOffset = CGSize(width: mouse.x - frame.minX, height: mouse.y - frame.minY)
        let hideSource = !NSEvent.modifierFlags.contains(.option)
        handling.onSessionBegan(itemID, hideSource, grabOffset)

        flushPendingDragTempCleanups()
        let writer = handling.makeDragWriter(itemID)
        activeItemDragID = itemID
        activeItemDragAllowsExternalCopy = writer.allowsExternalCopy
        activeDragEndCleanup = writer.cleanupAfterDrag

        let draggingItem = NSDraggingItem(pasteboardWriter: writer.pasteboardWriter)
        draggingItem.draggingFrame = frame
        let image = handling.dragImage(itemID)
        draggingItem.imageComponentsProvider = {
            guard let image else { return [] }
            let component = NSDraggingImageComponent(key: .icon)
            component.contents = image
            component.frame = CGRect(origin: .zero, size: frame.size)
            return [component]
        }
        beginDraggingSession(with: [draggingItem], event: event, source: self)
    }

    private func trackWindowDrag(event: NSEvent) {
        guard let window else { return }
        let start = event.locationInWindow
        var didMoveWindow = false

        window.trackEvents(
            matching: [.leftMouseDragged, .leftMouseUp],
            timeout: NSEvent.foreverDuration,
            mode: .eventTracking
        ) { tracked, stop in
            guard let tracked else { return }
            if tracked.type == .leftMouseUp {
                if !didMoveWindow {
                    DispatchQueue.main.async { self.onClick?() }
                }
                stop.pointee = true
                return
            }
            let dx = tracked.locationInWindow.x - start.x
            let dy = tracked.locationInWindow.y - start.y
            guard !didMoveWindow, hypot(dx, dy) >= self.dragThreshold else { return }
            didMoveWindow = true
            // Original mouse-down required; AppKit continues the move from here.
            window.performDrag(with: event)
            stop.pointee = true
        }
    }
}
