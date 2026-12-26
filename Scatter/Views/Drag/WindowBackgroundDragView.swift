import AppKit
import SwiftUI

/// Empty-area hit target: click runs `onClick`; drag past a small threshold moves the window,
/// or draws a selection box when `marqueeHandling` is set (canvas).
/// Window moves use `LauncherWindow.trackUserMove` so the grab point stays under the cursor.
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
        /// Shortcut drawn beside the title. Empty hides it. A context menu is not the main menu,
        /// so this does not replace the launcher’s ⌘V monitor.
        var keyEquivalent: String = ""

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
            keyEquivalent: String = "",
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
            self.keyEquivalent = keyEquivalent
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

    struct ItemFrame: Equatable {
        var id: UUID
        var frame: CGRect
        /// Registers a hover tooltip when non-empty. Empty shows none.
        /// Displayed text may be richer: see `itemToolTip`.
        var toolTip: String = ""
    }

    /// Canvas tile pointer + internal drop (nil on sidebar chrome / pass-through overlay).
    struct ItemDragHandling {
        /// IDs included when a drag starts from `pressedID` (multi when that tile is selected).
        /// Primary (pressed) should be first; remaining in stable grid order.
        var dragItemIDs: (UUID) -> [UUID]
        /// Short click (no drag). Shift toggles membership; otherwise sole-select + open / modifiers.
        /// Flags are those of the mouse-up event — a later `NSEvent.modifierFlags` read can miss a released key.
        /// `clickCount` is the mouse-up count (name list opens on 2; grid ignores it).
        var onItemClick: (UUID, NSEvent.ModifierFlags, Int) -> Void
        /// False while blocking UI is up (alert, restore). Item click / drag must not start.
        var allowsItemPointer: () -> Bool
        var dragImage: (UUID) -> NSImage?
        /// Private id + optional public file/URL types for outside-app drops.
        var makeDragWriter: (UUID) -> ItemDragPasteboard.DragWriter
        var onSessionBegan: (Set<UUID>, UUID /* primary */, Bool /* hideSource */, CGSize /* grabOffset */) -> Void
        var onHideSourceChanged: (Bool) -> Void
        var onSessionEnded: () -> Void
        /// Dock Trash (outside session ended with `.delete`) — remove tiles only.
        var onExternalDelete: (Set<UUID>) -> Void
        /// Internal drag over canvas. `cursorInView` is flipped view coords; return whether the
        /// drop is accepted (snap UI for single; sidebar-only for multi). `isCopy` = Option.
        var onInternalDragUpdated: (Set<UUID>, CGPoint, Bool /* isCopy */) -> Bool
        var onInternalDragExited: () -> Void
        /// Commit internal drop on canvas. Return false to reject (slide-back).
        var onInternalDrop: (Set<UUID>, CGPoint, Bool /* isCopy */) -> Bool
        /// Session moved (including over the sidebar). `cursorInView` is this canvas view’s coords.
        var onDragMovedInView: (CGPoint) -> Void
        /// When the session ends with no destination (gaps / Escape not involved): commit the
        /// highlighted sidebar collection if still set. Return true when a move/copy ran.
        var onSidebarHoverCommit: ((Set<UUID>, Bool /* isCopy */) -> Bool)?
    }

    /// Empty-area drag selects every tile in `itemFrames` the box touches instead of moving the window.
    struct MarqueeHandling {
        /// Selection when the box starts; Escape puts it back.
        var selection: () -> Set<UUID>
        var setSelection: (Set<UUID>) -> Void
        /// Box in this view’s flipped coordinates; `nil` when it ends.
        var showBox: (CGRect?) -> Void
    }

    var onClick: () -> Void
    /// Empty-canvas double-click (no drag). Nil keeps a double-click as a second click.
    var onDoubleClick: (() -> Void)? = nil
    /// Right-click menu for empty canvas / sidebar padding (AppKit — reliable over NSView).
    var contextMenuItems: [MenuItem] = []
    /// Called when the empty-area context menu is about to appear.
    var onContextMenuOpen: (() -> Void)? = nil
    /// Pasteboard ingest result and drop point in flipped view coordinates. Return false when ingest refused.
    var onURLsDropped: ((PasteboardContents, CGPoint) -> Bool)? = nil
    /// True while an accepted Finder/browser drag is inside this view. Fired only on transitions.
    var onExternalDragChanged: ((Bool) -> Void)? = nil
    /// When true, ordinary clicks pass through (`hitTest` returns nil). Drag routing still
    /// uses registered pasteboard types and z-order, so this view can sit above tiles.
    var passesMouseEventsThrough: Bool = false
    /// Canvas item frames in this view’s flipped coordinates (item hit-testing and tooltips —
    /// tiles are display-only, so SwiftUI `.help` on them never fires).
    var itemFrames: [ItemFrame] = []
    /// Resolved when the tooltip is about to show. Nil falls back to `ItemFrame.toolTip`.
    var itemToolTip: ((UUID) -> String)? = nil
    /// When set, right-click on an item pops this AppKit menu (tiles sit above this view, so the
    /// local monitor consumes the event — SwiftUI `.contextMenu` cannot show `NSMenuItem.image`).
    var itemContextMenuItems: ((UUID) -> [MenuItem])? = nil
    /// Regions of this view covered by controls drawn above the tiles (e.g. background palette),
    /// in the same flipped coordinates as `itemFrames`. A right-click inside one is not an item hit.
    var itemContextMenuBlockedRects: [CGRect] = []
    var itemDragHandling: ItemDragHandling? = nil
    var marqueeHandling: MarqueeHandling? = nil

    func makeNSView(context: Context) -> Host {
        let view = Host()
        apply(to: view)
        return view
    }

    func updateNSView(_ nsView: Host, context: Context) {
        apply(to: nsView)
    }

    private func apply(to view: Host) {
        view.onClick = onClick
        view.onDoubleClick = onDoubleClick
        view.contextMenuItems = contextMenuItems
        view.onContextMenuOpen = onContextMenuOpen
        view.onURLsDropped = onURLsDropped
        view.onExternalDragChanged = onExternalDragChanged
        view.passesMouseEventsThrough = passesMouseEventsThrough
        // Canvas is the only surface that ingests Finder/URL drops; sidebar chrome does not.
        view.isCanvasDropTarget = onURLsDropped != nil
        view.itemFrames = itemFrames
        view.itemToolTip = itemToolTip
        view.itemContextMenuItems = itemContextMenuItems
        view.itemContextMenuBlockedRects = itemContextMenuBlockedRects
        view.itemDragHandling = itemDragHandling
        view.marqueeHandling = marqueeHandling
        view.updateItemContextMenuMonitoring()
        view.registerDraggedTypes()
    }
}
