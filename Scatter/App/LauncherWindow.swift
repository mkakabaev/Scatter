import AppKit
import QuickLookUI

/// Nonactivating launcher panel: can be key (type-to-search) without stealing the menu bar.
/// Swallows Esc / unhandled keys without AppKit’s alert beep.
/// Window moves are mouse-tracked (`trackUserMove`) so the grab point stays under the cursor
/// across displays; AppKit / WindowServer drags are off (`isMovable`).
final class LauncherWindow: NSPanel {
    var onCancel: (() -> Void)?
    /// Saved levels while a user window-drag is holding the launcher above other apps.
    private var windowDragOrdering: WindowDragOrdering?
    /// True while `trackUserMove` owns the frame — skip AppKit’s display-edge constrain.
    private var isTrackingUserMove = false
    /// Match historical item-drag threshold in `WindowBackgroundDragView`.
    private static let userMoveThreshold: CGFloat = 4
    /// Title-bar band: sidebar traffic-light strip is 30 pt; names chrome is 32 pt.
    private static let titlebarDragBand: CGFloat = 32
    /// Outer frame slop reserved for live resize, matching AppKit’s edge grab.
    private static let resizeEdgeSlop: CGFloat = 5

    /// Builds the panel with its fixed chrome. Sizing, placement, shadow, and delegate wiring
    /// depend on app state and stay in `AppDelegate.setupMainWindow`.
    init(content: NSViewController) {
        super.init(
            // Placeholder; `AppDelegate` applies the restored size before the panel is shown.
            contentRect: NSRect(x: 0, y: 0, width: WindowMetrics.minWidth, height: WindowMetrics.minHeight),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        title = AppIdentity.displayName
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        toolbar = nil
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        // Nonactivating: shown by hotkey / status item the app stays inactive, and AppKit
        // suppresses `.help` tooltips for inactive apps unless this is set.
        allowsToolTipsWhenApplicationIsInactive = true
        // Server-side / `performDrag` moves desync on macOS 27.2 for this transparent panel.
        // isMovable = false 
        // isMovableByWindowBackground = false
        // Appear on the Space the user is currently viewing (not the Space where the panel last lived).
        collectionBehavior.insert(.moveToActiveSpace)

        // Clear AppKit chrome so SwiftUI can paint a translucent preference color once
        // (avoid double-compositing the same alpha on window + content).
        content.view.wantsLayer = true
        content.view.layer?.backgroundColor = NSColor.clear.cgColor
        content.view.focusRingType = .none
        contentViewController = content
        isOpaque = false
        backgroundColor = .clear
        // Close only — keep .resizable for edge resize, but hide minimize/zoom (agent app).
        standardWindowButton(.miniaturizeButton)?.isHidden = true
        standardWindowButton(.zoomButton)?.isHidden = true

        installWindowDragOrdering()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override var canBecomeKey: Bool { true }

    /// Leftover AppKit move requests use the tracked loop instead of `performDrag`.
    override func performDrag(with event: NSEvent) {
        guard event.type == .leftMouseDown || NSEvent.pressedMouseButtons & (1 << 0) != 0 else { return }
        trackUserMove(with: event)
    }

    /// Keep the grab point: AppKit’s constrain re-fits the frame when the screen assignment flips.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        if isTrackingUserMove { return frameRect }
        return super.constrainFrameRect(frameRect, to: screen)
    }

    /// Empty title-bar band (canvas / names top inset, chrome beside controls) moves the window.
    /// Tiles, name rows, sidebar chrome hosts, and trailing controls keep their own mouse-down.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, shouldBeginTitlebarUserMove(event) {
            if !isKeyWindow { makeKey() }
            trackUserMove(with: event)
            return
        }
        super.sendEvent(event)
    }

    /// Track a window move from `mouseDown` until mouse-up. Origin follows screen mouse delta
    /// so a display crossing cannot slide the grab point off the press location.
    func trackUserMove(with event: NSEvent, onClick: (() -> Void)? = nil) {
        guard !isTrackingUserMove else { return }
        let startMouse = NSEvent.mouseLocation
        let startOrigin = frame.origin
        var didMove = false

        trackEvents(
            matching: [.leftMouseDragged, .leftMouseUp],
            timeout: NSEvent.foreverDuration,
            mode: .eventTracking
        ) { tracked, stop in
            guard let tracked else { return }
            if tracked.type == .leftMouseUp {
                stop.pointee = true
                return
            }
            let mouse = NSEvent.mouseLocation
            let dx = mouse.x - startMouse.x
            let dy = mouse.y - startMouse.y
            if !didMove {
                guard hypot(dx, dy) >= Self.userMoveThreshold else { return }
                didMove = true
                isTrackingUserMove = true
                beginWindowDragOrdering()
            }
            let origin = NSPoint(x: startOrigin.x + dx, y: startOrigin.y + dy)
            setFrame(NSRect(origin: origin, size: frame.size), display: true, animate: false)
        }

        if didMove {
            isTrackingUserMove = false
            constrainUserMoveOntoScreen()
            endWindowDragOrdering()
        } else {
            onClick?()
        }
    }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onCancel?()
            return
        }
        // Do not call super — NSWindow.keyDown beeps for keys the first responder ignores.
    }

    // Quick Look walks the key window’s responder chain when the panel opens.
    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool {
        QuickLookPreview.shared.isSessionActive
    }

    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        QuickLookPreview.shared.attach(to: panel)
    }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        QuickLookPreview.shared.detach(from: panel)
    }
}

extension LauncherWindow {
    /// The sole launcher panel (AppDelegate creates one). Still found while ordered out.
    static var shared: LauncherWindow? {
        NSApp.windows.first { $0 is LauncherWindow } as? LauncherWindow
    }

    /// `shared` only while ordered in — nil when hidden (use for hit-testing / presenting UI).
    static var visible: LauncherWindow? {
        shared.flatMap { $0.isVisible ? $0 : nil }
    }

    /// True when the launcher panel is the key window (not Settings / About / QL).
    static var isKey: Bool {
        NSApp.keyWindow is LauncherWindow
    }
}

private extension LauncherWindow {
    struct WindowDragOrdering {
        var launcherLevel: NSWindow.Level
        var companions: [(NSWindow, NSWindow.Level)]
    }

    func installWindowDragOrdering() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleWindowDragScreenChange(_:)),
            name: NSWindow.didChangeScreenNotification,
            object: self
        )
    }

    /// Crossing displays restacks the panel; keep it above other apps for the rest of the drag.
    @objc func handleWindowDragScreenChange(_ notification: Notification) {
        guard windowDragOrdering != nil else { return }
        reassertWindowDragOrdering()
    }

    func beginWindowDragOrdering() {
        guard isVisible else { return }
        // Raise paths stand down while Quick Look is up — do not bury the preview.
        guard !QuickLookPreview.shared.isSessionActive else { return }
        guard windowDragOrdering == nil else {
            reassertWindowDragOrdering()
            return
        }

        let companions = NSApp.windows.compactMap { window -> (NSWindow, NSWindow.Level)? in
            guard window !== self, window.isVisible, window.level > level else { return nil }
            return (window, window.level)
        }
        windowDragOrdering = WindowDragOrdering(launcherLevel: level, companions: companions)
        reassertWindowDragOrdering()
    }

    func reassertWindowDragOrdering() {
        guard let snapshot = windowDragOrdering else { return }
        // Floating keeps the panel above other apps’ normal windows while WindowServer
        // restacks on a display change. Same-level `orderFrontRegardless` is not enough.
        level = max(snapshot.launcherLevel, .floating)
        orderFrontRegardless()
        for (companion, _) in snapshot.companions where companion.isVisible {
            if companion.level <= level {
                companion.level = NSWindow.Level(rawValue: level.rawValue + 1)
            }
            companion.orderFrontRegardless()
        }
    }

    func endWindowDragOrdering() {
        guard let snapshot = windowDragOrdering else { return }
        windowDragOrdering = nil
        for (companion, savedLevel) in snapshot.companions {
            companion.level = savedLevel
        }
        level = snapshot.launcherLevel
        // Stay in front on the destination display after the level drops back.
        if isVisible, !QuickLookPreview.shared.isSessionActive {
            orderFrontRegardless()
            for (companion, _) in snapshot.companions where companion.isVisible {
                companion.orderFrontRegardless()
            }
        }
    }

    /// After a tracked drag, keep the title bar reachable on the screen under the mouse.
    func constrainUserMoveOntoScreen() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
            ?? self.screen
        let next = super.constrainFrameRect(frame, to: screen)
        guard next != frame else { return }
        setFrame(next, display: true, animate: false)
    }

    func shouldBeginTitlebarUserMove(_ event: NSEvent) -> Bool {
        let point = event.locationInWindow
        if isInResizeEdge(point) { return false }
        if isInStandardWindowButton(point) { return false }
        let fromTop = frame.height - point.y
        guard fromTop >= 0, fromTop <= Self.titlebarDragBand else { return false }
        // Mode / Settings sit in the top-trailing chrome; SwiftUI hits are not always `NSControl`.
        if point.x >= frame.width - 96 { return false }
        guard let hit = hitView(atWindowPoint: point) else { return true }
        if ancestor(of: hit, is: SidebarSplitterView.self) != nil { return false }
        if ancestor(of: hit, is: NSControl.self) != nil { return false }
        if ancestor(of: hit, is: NSTextView.self) != nil { return false }
        if let host = ancestor(of: hit, is: WindowBackgroundDragView.Host.self) {
            // Sidebar chrome already tracks a window move. Canvas / names hosts own tiles and
            // rows; empty space in this band is title-bar, so a click must not clear selection.
            guard host.marqueeHandling != nil else { return false }
            let local = host.convert(point, from: nil)
            return host.itemID(at: local) == nil
        }
        // Empty inset, hosting fill, scroll chrome, title-bar container: we own the drag.
        return true
    }

    func ancestor<T: NSView>(of hit: NSView, is type: T.Type) -> T? {
        var ancestor: NSView? = hit
        while let view = ancestor {
            if let match = view as? T { return match }
            ancestor = view.superview
        }
        return nil
    }

    func isInResizeEdge(_ point: NSPoint) -> Bool {
        let slop = Self.resizeEdgeSlop
        return point.x <= slop
            || point.y <= slop
            || point.x >= frame.width - slop
            || point.y >= frame.height - slop
    }

    func isInStandardWindowButton(_ point: NSPoint) -> Bool {
        for kind: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] {
            guard let button = standardWindowButton(kind), !button.isHidden else { continue }
            let rect = button.convert(button.bounds, to: nil).insetBy(dx: -4, dy: -4)
            if rect.contains(point) { return true }
        }
        return false
    }

    func hitView(atWindowPoint point: NSPoint) -> NSView? {
        guard let theme = contentView?.superview else {
            return contentView?.hitTest(contentView?.convert(point, from: nil) ?? point)
        }
        return theme.hitTest(theme.convert(point, from: nil))
    }
}
