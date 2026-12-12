import XCTest
@testable import Scatter_Dev

final class EditorOpenableDetectorTests: XCTestCase {
    func testFolderAlwaysOffers() {
        let item = LauncherItem(
            kind: .folder,
            displayName: "Src",
            position: .init(.zero)
        )
        XCTAssertTrue(EditorOpenableDetector.shouldOfferWorkspaceOpenWith(for: item))
    }

    func testAppAndURLNeverOffer() {
        let app = LauncherItem(kind: .app, displayName: "Finder", position: .init(.zero))
        let url = LauncherItem(
            kind: .url,
            urlString: "https://example.com",
            displayName: "Example",
            position: .init(.zero)
        )
        XCTAssertFalse(EditorOpenableDetector.shouldOfferWorkspaceOpenWith(for: app))
        XCTAssertFalse(EditorOpenableDetector.shouldOfferWorkspaceOpenWith(for: url))
    }

    func testUnresolvedSwiftDisplayNameOffers() {
        let item = LauncherItem(
            kind: .file,
            displayName: "AppState.swift",
            position: .init(.zero)
        )
        XCTAssertTrue(EditorOpenableDetector.shouldOfferWorkspaceOpenWith(for: item))
    }

    func testUnresolvedPNGDisplayNameDoesNotOffer() {
        let item = LauncherItem(
            kind: .file,
            displayName: "photo.png",
            position: .init(.zero)
        )
        XCTAssertFalse(EditorOpenableDetector.shouldOfferWorkspaceOpenWith(for: item))
    }

    func testUnresolvedDockerfileBasenameOffers() {
        let item = LauncherItem(
            kind: .file,
            displayName: "Dockerfile",
            position: .init(.zero)
        )
        XCTAssertTrue(EditorOpenableDetector.shouldOfferWorkspaceOpenWith(for: item))
    }

    func testResolvedTextFileOffers() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("scatter-editor-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let file = dir.appendingPathComponent("notes.md")
        try "# hi".write(to: file, atomically: true, encoding: .utf8)
        let item = LauncherItem(
            kind: .file,
            urlString: file.path,
            displayName: "notes.md",
            position: .init(.zero)
        )
        XCTAssertTrue(EditorOpenableDetector.shouldOfferWorkspaceOpenWith(for: item))
    }
}
