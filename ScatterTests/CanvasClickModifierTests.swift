import AppKit
import XCTest
@testable import Scatter_Dev

/// Click actions use the mouse-up flags, not a later `NSEvent.modifierFlags` read.
@MainActor
final class CanvasClickModifierTests: XCTestCase {
    func testCommandWinsOverShift() {
        XCTAssertEqual(CanvasView.clickIntent(for: [.command, .shift]), .reveal)
        XCTAssertEqual(CanvasView.clickIntent(for: [.command]), .reveal)
    }

    func testShiftTogglesWithoutCommand() {
        XCTAssertEqual(CanvasView.clickIntent(for: [.shift]), .toggleMembership)
    }

    func testPlainClickOpensAndOptionKeepsWindow() {
        XCTAssertEqual(CanvasView.clickIntent(for: []), .open)
        XCTAssertTrue(CanvasView.clickKeepsWindow(for: [.option]))
        XCTAssertFalse(CanvasView.clickKeepsWindow(for: []))
        XCTAssertTrue(CanvasView.clickKeepsWindow(for: [.command, .option]))
    }
}
