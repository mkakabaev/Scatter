import XCTest
@testable import Scatter_Dev

final class ItemURLResolverTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("scatter-url-resolver-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
        tempDir = nil
    }

    func testHTTPURLStringResolvesWithoutBookmark() {
        let item = LauncherItem(
            kind: .url,
            urlString: "https://example.com/path",
            displayName: "Example",
            position: .zero
        )
        XCTAssertEqual(ItemURLResolver.resolve(item)?.absoluteString, "https://example.com/path")
    }

    func testBookmarkPreferredOverExistingURLString() throws {
        let bookmarked = tempDir.appendingPathComponent("bookmarked.txt")
        let other = tempDir.appendingPathComponent("other.txt")
        try "bookmark".write(to: bookmarked, atomically: true, encoding: .utf8)
        try "other".write(to: other, atomically: true, encoding: .utf8)
        let bookmark = try XCTUnwrap(MinimalBookmark.data(for: bookmarked))

        let item = LauncherItem(
            kind: .file,
            bookmarkData: bookmark,
            urlString: other.path,
            displayName: "Doc",
            position: .zero
        )
        let resolved = try XCTUnwrap(ItemURLResolver.resolve(item))
        XCTAssertEqual(
            resolved.resolvingSymlinksInPath().standardizedFileURL.path,
            bookmarked.resolvingSymlinksInPath().standardizedFileURL.path
        )
    }

    func testMissingBookmarkFallsBackToExistingURLString() throws {
        let bookmarked = tempDir.appendingPathComponent("bookmarked-gone.txt")
        let fallback = tempDir.appendingPathComponent("fallback.txt")
        try "bookmark".write(to: bookmarked, atomically: true, encoding: .utf8)
        try "fallback".write(to: fallback, atomically: true, encoding: .utf8)
        let bookmark = try XCTUnwrap(MinimalBookmark.data(for: bookmarked))
        try FileManager.default.removeItem(at: bookmarked)

        let item = LauncherItem(
            kind: .file,
            bookmarkData: bookmark,
            urlString: fallback.path,
            displayName: "Doc",
            position: .zero
        )
        let resolved = try XCTUnwrap(ItemURLResolver.resolve(item))
        XCTAssertEqual(
            resolved.resolvingSymlinksInPath().standardizedFileURL.path,
            fallback.resolvingSymlinksInPath().standardizedFileURL.path
        )
    }

    func testUnresolvableBookmarkWithoutURLStringReturnsNil() throws {
        // After delete, `.minimalBookmark` resolve typically fails entirely (nil) —
        // same as no bookmark. When resolve *does* return a missing path, resolveDetailed
        // still surfaces that URL so open/reveal can report a missing target.
        let bookmarked = tempDir.appendingPathComponent("only-bookmark-gone.txt")
        try "bookmark".write(to: bookmarked, atomically: true, encoding: .utf8)
        let bookmark = try XCTUnwrap(MinimalBookmark.data(for: bookmarked))
        try FileManager.default.removeItem(at: bookmarked)

        let item = LauncherItem(
            kind: .file,
            bookmarkData: bookmark,
            displayName: "Doc",
            position: .zero
        )
        XCTAssertNil(ItemURLResolver.resolve(item))
    }

    func testMissingPathWithNoBookmarkReturnsNil() {
        let missing = tempDir.appendingPathComponent("missing-\(UUID().uuidString).txt")
        let item = LauncherItem(
            kind: .file,
            urlString: missing.path,
            displayName: "gone",
            position: .zero
        )
        XCTAssertNil(ItemURLResolver.resolve(item))
    }

    func testURLStringPathFallbackWhenNoBookmark() throws {
        let file = tempDir.appendingPathComponent("plain.txt")
        try "hi".write(to: file, atomically: true, encoding: .utf8)
        let item = LauncherItem(
            kind: .file,
            urlString: file.path,
            displayName: "plain.txt",
            position: .zero
        )
        XCTAssertEqual(ItemURLResolver.resolve(item)?.path, file.path)
    }

    func testStatusTrashedForTrashAndTrashesPathComponents() throws {
        for folder in [".Trash", ".Trashes"] {
            let trash = tempDir.appendingPathComponent(folder, isDirectory: true)
            try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
            let file = trash.appendingPathComponent("doc.txt")
            try "hi".write(to: file, atomically: true, encoding: .utf8)
            let item = LauncherItem(kind: .file, urlString: file.path, displayName: "doc", position: .zero)
            XCTAssertEqual(
                ItemURLResolver.status(of: item, resolved: ItemURLResolver.resolve(item)),
                .trashed,
                folder
            )
        }
    }

    func testHostlessHTTPSDoesNotResolve() {
        let item = LauncherItem(
            kind: .url,
            urlString: "https://",
            displayName: "Empty",
            position: .zero
        )
        XCTAssertNil(ItemURLResolver.resolve(item))
    }

    func testIsCodeWorkspaceFromURLStringPath() {
        let item = LauncherItem(
            kind: .file,
            urlString: "/tmp/Project.code-workspace",
            displayName: "Project",
            position: .zero
        )
        XCTAssertTrue(ItemURLResolver.isCodeWorkspace(item))
    }

    func testIsCodeWorkspaceFalseForOrdinaryFile() {
        let item = LauncherItem(
            kind: .file,
            urlString: "/tmp/notes.txt",
            displayName: "notes.txt",
            position: .zero
        )
        XCTAssertFalse(ItemURLResolver.isCodeWorkspace(item))
    }
}
