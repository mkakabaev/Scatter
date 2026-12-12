import XCTest
@testable import Scatter_Dev

final class OpenWithResolverTests: XCTestCase {
    func testResolveApplicationAtExistingPath() throws {
        let textEdit = URL(fileURLWithPath: "/System/Applications/TextEdit.app", isDirectory: true)
        guard FileManager.default.fileExists(atPath: textEdit.path) else {
            throw XCTSkip("TextEdit.app not present at \(textEdit.path)")
        }
        let resolved = try XCTUnwrap(OpenWithResolver.resolve(applicationAt: textEdit))
        XCTAssertEqual(
            resolved.url.resolvingSymlinksInPath().standardizedFileURL.path,
            textEdit.resolvingSymlinksInPath().standardizedFileURL.path
        )
        XCTAssertFalse(resolved.displayName.isEmpty)
    }

    func testResolveApplicationAtMissingPathReturnsNil() {
        let missing = URL(
            fileURLWithPath: "/Applications/Scatter-Missing-\(UUID().uuidString).app",
            isDirectory: true
        )
        XCTAssertNil(OpenWithResolver.resolve(applicationAt: missing))
    }

    func testResolveApplicationAtPlainFileReturnsNil() throws {
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("scatter-open-with-\(UUID().uuidString).txt")
        try "not an app".write(to: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        XCTAssertFalse(OpenWithResolver.applicationExists(at: file))
        XCTAssertNil(OpenWithResolver.resolve(applicationAt: file))
    }

    func testResolveForItemWithMissingOpenWithReturnsNil() {
        let item = LauncherItem(
            kind: .file,
            urlString: "/tmp/notes.txt",
            displayName: "notes.txt",
            position: .init(.zero),
            openWithBundleIdentifier: "com.example.missing-open-with-\(UUID().uuidString)"
        )
        XCTAssertTrue(item.hasOpenWith)
        XCTAssertNil(OpenWithResolver.resolve(for: item))
    }

    func testResolveForItemWithTextEditBookmark() throws {
        let textEdit = URL(fileURLWithPath: "/System/Applications/TextEdit.app", isDirectory: true)
        guard FileManager.default.fileExists(atPath: textEdit.path) else {
            throw XCTSkip("TextEdit.app not present at \(textEdit.path)")
        }
        let bookmark = try XCTUnwrap(MinimalBookmark.data(for: textEdit))
        let item = LauncherItem(
            kind: .file,
            urlString: "/tmp/notes.txt",
            displayName: "notes.txt",
            position: .init(.zero),
            openWithBookmarkData: bookmark
        )
        let resolved = try XCTUnwrap(OpenWithResolver.resolve(for: item))
        XCTAssertEqual(
            resolved.url.resolvingSymlinksInPath().standardizedFileURL.path,
            textEdit.resolvingSymlinksInPath().standardizedFileURL.path
        )
    }
}
