import AppKit
import QuickLookUI
import XCTest
@testable import Scatter_Dev

@MainActor
final class KeyMonitorTests: XCTestCase {
    override func tearDown() {
        QuickLookPreview.shared.close()
        super.tearDown()
    }

    func testKeyMonitorSwallowsUpAndDownArrowsWithoutMovingCaret() throws {
        let coordinator = KeyMonitor.Coordinator()
        var intercepted: [UInt16] = []
        coordinator.install { event in
            if event.type == .keyDown,
               event.keyCode == KeyCode.upArrow.rawValue || event.keyCode == KeyCode.downArrow.rawValue {
                intercepted.append(event.keyCode)
                return nil
            }
            return event
        }
        defer { coordinator.remove() }

        let window = NSWindow(
            contentRect: NSRect(x: -2000, y: -2000, width: 200, height: 60),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let field = SearchNSTextField(string: "hello world")
        field.frame = NSRect(x: 10, y: 10, width: 180, height: 30)
        window.contentView?.addSubview(field)
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }

        window.makeFirstResponder(field)
        let editor = try XCTUnwrap(field.currentEditor())
        let mid = NSRange(location: 5, length: 0)
        editor.selectedRange = mid

        let upEvent = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            characters: "\u{F700}",
            charactersIgnoringModifiers: "\u{F700}",
            isARepeat: false,
            keyCode: KeyCode.upArrow.rawValue
        ))
        NSApp.sendEvent(upEvent)
        XCTAssertEqual(editor.selectedRange, mid, "Swallowed Up arrow must not jump caret to start")

        let downEvent = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            characters: "\u{F701}",
            charactersIgnoringModifiers: "\u{F701}",
            isARepeat: false,
            keyCode: KeyCode.downArrow.rawValue
        ))
        NSApp.sendEvent(downEvent)
        XCTAssertEqual(editor.selectedRange, mid, "Swallowed Down arrow must not jump caret to end")
        XCTAssertEqual(intercepted, [KeyCode.upArrow.rawValue, KeyCode.downArrow.rawValue])

        // Unhandled keys (e.g. Left arrow) must still pass through to the field editor.
        let leftEvent = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            characters: "\u{F702}",
            charactersIgnoringModifiers: "\u{F702}",
            isARepeat: false,
            keyCode: KeyCode.leftArrow.rawValue
        ))
        NSApp.sendEvent(leftEvent)
        XCTAssertEqual(editor.selectedRange, NSRange(location: 4, length: 0))
    }

    func testKeyMonitorSwallowsSpaceSoKeyWindowDoesNotReceiveIt() throws {
        final class RecordingWindow: NSWindow {
            var receivedKeyCodes: [UInt16] = []
            override func keyDown(with event: NSEvent) {
                receivedKeyCodes.append(event.keyCode)
            }
        }

        let coordinator = KeyMonitor.Coordinator()
        coordinator.install { event in
            event.type == .keyDown && event.keyCode == KeyCode.space.rawValue ? nil : event
        }
        defer { coordinator.remove() }

        let window = RecordingWindow(
            contentRect: NSRect(x: -2000, y: -2000, width: 120, height: 60),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }

        let spaceDown = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            characters: " ",
            charactersIgnoringModifiers: " ",
            isARepeat: false,
            keyCode: KeyCode.space.rawValue
        ))
        NSApp.sendEvent(spaceDown)

        XCTAssertTrue(
            window.receivedKeyCodes.isEmpty,
            "Swallowed Space keyDown must not reach the key window"
        )
    }

    func testQuickLookStickyClosesOnSecondSpaceTap() throws {
        let launcher = try XCTUnwrap(LauncherWindow.shared)
        let delegate = try XCTUnwrap(launcher.delegate as? AppDelegate)
        _ = delegate.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false)
        defer { launcher.orderOut(nil) }

        func postKey(_ type: NSEvent.EventType, keyCode: UInt16, chars: String) throws {
            let winNum = NSApp.keyWindow?.windowNumber ?? launcher.windowNumber
            let ev = try XCTUnwrap(NSEvent.keyEvent(
                with: type,
                location: .zero,
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: winNum,
                context: nil,
                characters: chars,
                charactersIgnoringModifiers: chars,
                isARepeat: false,
                keyCode: keyCode
            ))
            NSApp.postEvent(ev, atStart: false)
        }

        let ql = QuickLookPreview.shared
        let panel = try XCTUnwrap(QLPreviewPanel.shared())

        // Keys are dropped until the launcher is key, and the window server grants that asynchronously.
        try waitForFocus("Launcher must become key") { LauncherWindow.isKey }

        // Ensure a canvas item is selected.
        try postKey(.keyDown, keyCode: KeyCode.rightArrow.rawValue, chars: "\u{F703}")
        pump(0.05)

        // Tap 1 (short tap < 0.5s): opens sticky Quick Look.
        try postKey(.keyDown, keyCode: KeyCode.space.rawValue, chars: " ")
        XCTAssertTrue(pump(until: { ql.isAwaitingSpaceKeyUp }))
        try postKey(.keyUp, keyCode: KeyCode.space.rawValue, chars: " ")
        XCTAssertTrue(pump(until: { ql.isSticky && panel.isVisible }))
        try waitForFocus("Sticky Quick Look must become key") { panel.isKeyWindow }

        // Non-Space unmodified keys (e.g. Down arrow) must not close sticky Quick Look.
        try postKey(.keyDown, keyCode: KeyCode.downArrow.rawValue, chars: "\u{F701}")
        pump(0.1)
        XCTAssertTrue(ql.isSticky, "Non-Space keyDown must not close sticky Quick Look")
        XCTAssertTrue(panel.isVisible, "Quick Look panel must stay visible after non-Space keyDown")

        // Tap 2: closes sticky Quick Look cleanly.
        try postKey(.keyDown, keyCode: KeyCode.space.rawValue, chars: " ")
        try postKey(.keyUp, keyCode: KeyCode.space.rawValue, chars: " ")
        XCTAssertTrue(pump(until: { !ql.isSessionActive && !panel.isVisible }))
        try waitForFocus("Launcher must get key back") { LauncherWindow.isKey }

        // Must not reopen.
        pump(0.2)
        XCTAssertFalse(ql.isSessionActive)
        XCTAssertFalse(panel.isVisible)
    }

    /// Sticky QL is key, so names-mode arrows must still walk reading order through the local monitor.
    func testNameListQuickLookArrowsWalkReadingOrderFromTheKeyMonitor() throws {
        let launcher = try XCTUnwrap(LauncherWindow.shared)
        let delegate = try XCTUnwrap(launcher.delegate as? AppDelegate)
        _ = delegate.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false)
        let store = try hostStore(from: delegate)
        let originalMode = store.canvasViewMode
        let originalSelection = store.selectedItemIDs
        defer {
            QuickLookPreview.shared.close()
            store.setCanvasViewMode(originalMode)
            store.replaceCanvasSelection(originalSelection)
            launcher.orderOut(nil)
        }

        func postKey(_ type: NSEvent.EventType, keyCode: UInt16, chars: String) throws {
            let winNum = NSApp.keyWindow?.windowNumber ?? launcher.windowNumber
            let ev = try XCTUnwrap(NSEvent.keyEvent(
                with: type,
                location: .zero,
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: winNum,
                context: nil,
                characters: chars,
                charactersIgnoringModifiers: chars,
                isARepeat: false,
                keyCode: keyCode
            ))
            NSApp.postEvent(ev, atStart: false)
        }

        try waitForFocus("Launcher must become key") { LauncherWindow.isKey }

        let items = store.visibleItemsInReadingOrder
        try XCTSkipUnless(items.count >= 2, "Need two starter tiles to distinguish names Down from grid Down")
        let first = items[0]
        let second = items[1]
        XCTAssertEqual(first.gridRow, second.gridRow, "Starter tiles share a row, so grid Down has nowhere to go")

        store.setCanvasViewMode(.names)
        store.setCanvasSelection(first.id)
        store.showQuickLook(for: first)

        let ql = QuickLookPreview.shared
        let panel = try XCTUnwrap(QLPreviewPanel.shared())
        XCTAssertTrue(pump(until: { ql.isSticky && panel.isVisible }))
        try waitForFocus("Sticky Quick Look must become key") { panel.isKeyWindow }

        try postKey(.keyDown, keyCode: KeyCode.downArrow.rawValue, chars: "\u{F701}")
        XCTAssertTrue(
            pump(until: { store.selectedItemID == second.id }),
            "names-mode Quick Look Down must walk to the next reading-order tile"
        )
        XCTAssertEqual(store.quickLookPreviewItemID, second.id)
        XCTAssertTrue(ql.isSticky, "arrow must not dismiss Quick Look")
        XCTAssertTrue(panel.isVisible)
    }

    /// The panel fades out after `close()`; its completion must not take down a session opened meanwhile.
    func testQuickLookReopenedDuringFadeOutStaysOpen() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("ql-\(UUID().uuidString).txt")
        try Data("preview".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }

        let ql = QuickLookPreview.shared
        let panel = try XCTUnwrap(QLPreviewPanel.shared())

        ql.showSticky(fileURL: file)
        XCTAssertTrue(pump(until: { panel.isVisible }))
        pump(0.3)

        ql.close()
        XCTAssertTrue(panel.isVisible, "Precondition: the panel is still fading out")
        ql.beginSpacePress(fileURL: file)
        ql.handleSpaceKeyUp()

        // Well past the fade (~0.5s).
        pump(1.2)
        XCTAssertTrue(ql.isSticky)
        XCTAssertTrue(panel.isVisible)

        ql.close()
        XCTAssertTrue(pump(until: { !panel.isVisible }))
        XCTAssertFalse(ql.isSessionActive)
    }

    private func hostStore(from delegate: AppDelegate) throws -> AppStore {
        let value = Mirror(reflecting: delegate).children.first { $0.label == "store" }?.value
        if let store = value as? AppStore { return store }
        return try XCTUnwrap(try XCTUnwrap(value as? AppStore?))
    }

    /// Waits for a key-window change. Skips when another app took keyboard focus: the window server
    /// then withholds key status, which says nothing about Scatter.
    private func waitForFocus(_ message: String, until condition: () -> Bool) throws {
        if pump(until: condition) { return }
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "unknown"
        try XCTSkipUnless(NSApp.isActive, "\(message) — skipped, \(front) took keyboard focus")
        XCTFail(message)
    }

    /// Runs the app's event loop for `seconds`.
    private func pump(_ seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if let ev = NSApp.nextEvent(matching: .any, until: deadline, inMode: .default, dequeue: true) {
                NSApp.sendEvent(ev)
                NSApp.updateWindows()
            }
        }
    }

    /// Runs the event loop until `condition` holds; `false` on timeout.
    private func pump(until condition: () -> Bool, timeout: TimeInterval = 5) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else { return false }
            pump(0.02)
        }
        return true
    }
}
