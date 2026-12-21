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

        func pump(_ seconds: TimeInterval = 0.08) {
            let deadline = Date().addingTimeInterval(seconds)
            while Date() < deadline {
                if let ev = NSApp.nextEvent(matching: .any, until: deadline, inMode: .default, dequeue: true) {
                    NSApp.sendEvent(ev)
                    NSApp.updateWindows()
                }
            }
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

        pump(0.15)
        let ql = QuickLookPreview.shared
        let panel = try XCTUnwrap(QLPreviewPanel.shared())

        // Ensure a canvas item is selected.
        try postKey(.keyDown, keyCode: KeyCode.rightArrow.rawValue, chars: "\u{F703}")
        pump(0.05)

        // Tap 1 (short tap < 0.5s): opens sticky Quick Look.
        try postKey(.keyDown, keyCode: KeyCode.space.rawValue, chars: " ")
        pump(0.05)
        XCTAssertTrue(ql.isAwaitingSpaceKeyUp)
        try postKey(.keyUp, keyCode: KeyCode.space.rawValue, chars: " ")
        pump(0.25)
        XCTAssertTrue(ql.isSticky)
        XCTAssertTrue(panel.isVisible)

        // Non-Space unmodified keys (e.g. Down arrow) must not close sticky Quick Look.
        try postKey(.keyDown, keyCode: KeyCode.downArrow.rawValue, chars: "\u{F701}")
        pump(0.1)
        XCTAssertTrue(ql.isSticky, "Non-Space keyDown must not close sticky Quick Look")
        XCTAssertTrue(panel.isVisible, "Quick Look panel must stay visible after non-Space keyDown")

        // Tap 2: closes sticky Quick Look cleanly (must not reopen).
        try postKey(.keyDown, keyCode: KeyCode.space.rawValue, chars: " ")
        pump(0.05)
        try postKey(.keyUp, keyCode: KeyCode.space.rawValue, chars: " ")
        pump(0.35)

        XCTAssertFalse(ql.isSessionActive)
        XCTAssertFalse(ql.isSticky)
        XCTAssertFalse(panel.isVisible)
        // Key status comes back asynchronously after the panel closes (slower in a full run).
        let keyDeadline = Date().addingTimeInterval(2)
        while !LauncherWindow.isKey, Date() < keyDeadline {
            pump(0.05)
        }
        XCTAssertTrue(LauncherWindow.isKey)
    }
}
