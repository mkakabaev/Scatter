import AppKit
import SwiftUI
import XCTest
@testable import Scatter_Dev

/// Hosts the real sidebar so row frames come from SwiftUI's scroll view, not hand-built rects.
@MainActor
final class SidebarRowFrameTests: XCTestCase {
    func testEachRowCenterTargetsThatRowAndHiddenRowsTakeNoDrops() throws {
        let store = AppStore()
        for index in 2...8 where store.state.collections.count < index {
            store.addCollection(named: "Row \(index)")
        }
        let session = ItemDragSessionController()
        let root = SidebarView(onRequestNew: {}, onRequestRename: { _ in }, onRequestDelete: { _ in })
            .environment(store)
            .environment(session)
        // Short enough that the last rows sit below the scroll viewport.
        let window = NSWindow(
            contentRect: NSRect(x: 100, y: 100, width: 200, height: 160),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView = NSHostingView(rootView: root)
        window.orderFront(nil)
        defer { window.orderOut(nil) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))

        var rows: [CollectionRowFrameNSView] = []
        func collect(_ view: NSView) {
            if let row = view as? CollectionRowFrameNSView { rows.append(row) }
            view.subviews.forEach(collect)
        }
        collect(try XCTUnwrap(window.contentView))
        let ordered = store.sortedCollections.map(\.id)
        XCTAssertEqual(rows.count, ordered.count)

        var visibleCount = 0
        for row in rows {
            guard let frame = row.screenFrame else { continue }
            visibleCount += 1
            XCTAssertLessThanOrEqual(frame.height, row.bounds.height, "A row reports only its own frame")
            let hit = session.sidebarTarget(
                atScreenPoint: CGPoint(x: frame.midX, y: frame.midY),
                orderedCollectionIDs: ordered,
                excluding: nil
            )
            XCTAssertEqual(hit, row.collectionID)
        }
        XCTAssertGreaterThanOrEqual(visibleCount, 2)
        XCTAssertLessThan(visibleCount, rows.count, "Rows below the viewport take no drops")
    }

    func testRecentMenuFramesCoverTheRowsAsLaidOut() throws {
        let store = AppStore()
        let recents = (0..<3).map {
            RecentItem(
                item: LauncherItem(kind: .url, urlString: "https://example.com/\($0)", displayName: "Item \($0)", position: .zero),
                collectionName: "Open"
            )
        }
        let window = NSWindow(
            contentRect: NSRect(x: 100, y: 100, width: 200, height: 300),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView = NSHostingView(rootView: RecentItemsSection(recents: recents).environment(store))
        window.orderFront(nil)
        defer { window.orderOut(nil) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))

        var hosts: [WindowBackgroundDragView.Host] = []
        func collect(_ view: NSView) {
            if let host = view as? WindowBackgroundDragView.Host, host.itemContextMenuItems != nil { hosts.append(host) }
            view.subviews.forEach(collect)
        }
        collect(try XCTUnwrap(window.contentView))
        XCTAssertEqual(hosts.count, 1)
        let host = try XCTUnwrap(hosts.first)

        // The surface takes its height from the real rows, so a mismatch means the menu would miss them.
        XCTAssertEqual(host.bounds.height, try XCTUnwrap(host.itemFrames.last).frame.maxY, accuracy: 0.5)
        XCTAssertEqual(host.itemFrames.map(\.id), recents.map(\.id))
        for frame in host.itemFrames {
            XCTAssertEqual(host.itemID(at: CGPoint(x: frame.frame.midX, y: frame.frame.midY)), frame.id)
        }
        XCTAssertNil(host.hitTest(CGPoint(x: host.frame.midX, y: host.frame.midY)), "clicks reach the rows")
    }
}
