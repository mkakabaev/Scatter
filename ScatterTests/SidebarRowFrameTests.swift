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
        let root = CollectionSidebar(onRequestNew: {}, onRequestRename: { _ in }, onRequestDelete: { _ in })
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

        var rows: [SidebarRowFrameNSView] = []
        func collect(_ view: NSView) {
            if let row = view as? SidebarRowFrameNSView { rows.append(row) }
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
}
