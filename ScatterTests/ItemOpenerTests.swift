import XCTest
@testable import Scatter_Dev

final class ItemOpenerTests: XCTestCase {
    func testLaunchEnvironmentSetsTZForValidIANA() {
        let env = ItemOpener.launchEnvironment(timeZoneIdentifier: "America/New_York")
        XCTAssertEqual(
            env,
            [
                "TZ": "America/New_York",
                "__XPC_TZ": "America/New_York",
            ]
        )
    }

    func testLaunchEnvironmentEmptyForNilOrInvalid() {
        XCTAssertTrue(ItemOpener.launchEnvironment(timeZoneIdentifier: nil).isEmpty)
        XCTAssertTrue(ItemOpener.launchEnvironment(timeZoneIdentifier: "Not/ARealZone").isEmpty)
        XCTAssertTrue(ItemOpener.launchEnvironment(timeZoneIdentifier: "").isEmpty)
    }

    func testOpenConfigurationMergesTZWhenApplyTimeZone() {
        var settings = AppState.Settings.default
        settings.timeZoneIdentifier = "Europe/Moscow"
        let item = LauncherItem(
            kind: .app,
            displayName: "App",
            position: .zero,
            applyTimeZone: true
        )
        let configuration = ItemOpener.openConfiguration(item: item, settings: settings)
        let environment = configuration.environment
        XCTAssertEqual(environment["TZ"], "Europe/Moscow")
        XCTAssertEqual(environment["__XPC_TZ"], "Europe/Moscow")
        // Replaces inheritance when set — must still carry process env (PATH/HOME/…).
        let pathOrHome =
            !(environment["PATH"] ?? "").isEmpty || !(environment["HOME"] ?? "").isEmpty
        XCTAssertTrue(pathOrHome)
    }

    func testInheritableEnvironmentDropsScatterProcessKeys() {
        let filtered = ItemOpener.inheritableEnvironment([
            "PATH": "/usr/bin",
            "HOME": "/Users/me",
            "__CFBundleIdentifier": "com.example.scatter",
            "XPC_SERVICE_NAME": "application.com.example.scatter.1",
            "DYLD_INSERT_LIBRARIES": "/tmp/lib.dylib",
            "__XPC_DYLD_LIBRARY_PATH": "/tmp",
            "__XPC_TZ": "UTC",
        ])
        XCTAssertEqual(filtered, ["PATH": "/usr/bin", "HOME": "/Users/me", "__XPC_TZ": "UTC"])
    }

    func testOpenConfigurationSkipsTZWhenApplyTimeZoneOff() {
        var settings = AppState.Settings.default
        settings.timeZoneIdentifier = "Europe/Moscow"
        let item = LauncherItem(
            kind: .app,
            displayName: "App",
            position: .zero,
            applyTimeZone: false
        )
        let configuration = ItemOpener.openConfiguration(item: item, settings: settings)
        XCTAssertNil(configuration.environment["TZ"])
        XCTAssertNil(configuration.environment["__XPC_TZ"])
    }

    func testOpenConfigurationSkipsTZWhenIdentifierInvalid() {
        var settings = AppState.Settings.default
        settings.timeZoneIdentifier = "Not/ARealZone"
        let item = LauncherItem(
            kind: .app,
            displayName: "App",
            position: .zero,
            applyTimeZone: true
        )
        let configuration = ItemOpener.openConfiguration(item: item, settings: settings)
        XCTAssertNil(configuration.environment["TZ"])
        XCTAssertNil(configuration.environment["__XPC_TZ"])
    }

    func testMissingOpenWithMessageUsesDisplayNameWhenURLGiven() {
        let url = URL(fileURLWithPath: "/Applications/Missing Helper.app", isDirectory: true)
        let message = ItemOpener.missingOpenWithMessage(applicationURL: url)
        XCTAssertTrue(message.contains("could not be found"))
        XCTAssertTrue(message.contains("Missing Helper") || message.contains("Missing Helper.app"))
    }

    func testMissingOpenWithMessageGenericWhenNoURL() {
        XCTAssertEqual(
            ItemOpener.missingOpenWithMessage(applicationURL: nil),
            "The Open With application could not be found."
        )
    }

    // MARK: - prepareOpen / prepareReveal

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("scatter-item-opener-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    private func failureMessage<T>(_ result: Result<T, ItemOpener.Failure>?) -> String? {
        guard case .failure(let failure)? = result else { return nil }
        return failure.message
    }

    func testPrepareOpenFailsWhenLocationUnresolvable() throws {
        let missing = try makeTempDir().appendingPathComponent("gone.txt")
        let item = LauncherItem(kind: .file, urlString: missing.path, displayName: "gone", position: .zero)
        let result = ItemOpener.prepareOpen(item, withApplicationAt: nil, settings: .default)
        XCTAssertEqual(failureMessage(result), ItemOpener.unresolvedLocationMessage)
    }

    func testPrepareOpenFailsWhenOneShotOpenWithAppMissing() throws {
        let dir = try makeTempDir()
        let file = dir.appendingPathComponent("doc.txt")
        try "hi".write(to: file, atomically: true, encoding: .utf8)
        let item = LauncherItem(kind: .file, urlString: file.path, displayName: "doc.txt", position: .zero)
        let helper = dir.appendingPathComponent("Missing Helper.app", isDirectory: true)
        let result = ItemOpener.prepareOpen(item, withApplicationAt: helper, settings: .default)
        XCTAssertEqual(failureMessage(result), ItemOpener.missingOpenWithMessage(applicationURL: helper))
    }

    func testPrepareOpenSucceedsForExistingFileWithSystemDefault() throws {
        let file = try makeTempDir().appendingPathComponent("doc.txt")
        try "hi".write(to: file, atomically: true, encoding: .utf8)
        let item = LauncherItem(kind: .file, urlString: file.path, displayName: "doc.txt", position: .zero)
        let plan = try ItemOpener.prepareOpen(item, withApplicationAt: nil, settings: .default).get()
        XCTAssertEqual(plan.url.path, file.path)
        XCTAssertFalse(plan.isApp)
        XCTAssertNil(plan.openWithURL)
        XCTAssertNil(plan.refreshedItemBookmark)
        XCTAssertNil(plan.refreshedOpenWithBookmark)
    }

    func testPrepareOpenIgnoresOpenWithForApps() throws {
        let dir = try makeTempDir()
        let app = dir.appendingPathComponent("Fake.app", isDirectory: true)
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        let item = LauncherItem(kind: .app, urlString: app.path, displayName: "Fake", position: .zero)
        let helper = dir.appendingPathComponent("Missing Helper.app", isDirectory: true)
        let plan = try ItemOpener.prepareOpen(item, withApplicationAt: helper, settings: .default).get()
        XCTAssertTrue(plan.isApp)
        XCTAssertNil(plan.openWithURL)
    }

    // MARK: - Saved Open With that no longer resolves (no silent fallback)

    private let missingBundleID = "com.kakabaev.scatter.tests.no-such-app"

    /// Bookmark to an `.app` that was then deleted.
    private func deletedAppBookmark(in dir: URL) throws -> Data {
        let app = dir.appendingPathComponent("Gone Helper.app", isDirectory: true)
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        let bookmark = try XCTUnwrap(MinimalBookmark.data(for: app))
        try FileManager.default.removeItem(at: app)
        return bookmark
    }

    func testPrepareOpenFailsForFileWhenSavedOpenWithBundleIDMissing() throws {
        let file = try makeTempDir().appendingPathComponent("doc.txt")
        try "hi".write(to: file, atomically: true, encoding: .utf8)
        var item = LauncherItem(kind: .file, urlString: file.path, displayName: "doc", position: .zero)
        item.openWithBundleIdentifier = missingBundleID
        let result = ItemOpener.prepareOpen(item, withApplicationAt: nil, settings: .default)
        XCTAssertEqual(failureMessage(result), ItemOpener.missingOpenWithMessage(applicationURL: nil))
    }

    func testPrepareOpenFailsForFileWhenSavedOpenWithBookmarkMissing() throws {
        let dir = try makeTempDir()
        let file = dir.appendingPathComponent("doc.txt")
        try "hi".write(to: file, atomically: true, encoding: .utf8)
        var item = LauncherItem(kind: .file, urlString: file.path, displayName: "doc", position: .zero)
        item.openWithBookmarkData = try deletedAppBookmark(in: dir)
        let result = ItemOpener.prepareOpen(item, withApplicationAt: nil, settings: .default)
        XCTAssertEqual(failureMessage(result), ItemOpener.missingOpenWithMessage(applicationURL: nil))
    }

    func testPrepareOpenFailsForURLWhenSavedOpenWithMissing() throws {
        var item = LauncherItem(kind: .url, urlString: "https://example.com", displayName: "Example", position: .zero)
        item.openWithBundleIdentifier = missingBundleID
        item.openWithBookmarkData = try deletedAppBookmark(in: makeTempDir())
        let result = ItemOpener.prepareOpen(item, withApplicationAt: nil, settings: .default)
        XCTAssertEqual(failureMessage(result), ItemOpener.missingOpenWithMessage(applicationURL: nil))
    }

    func testPrepareOpenIgnoresStoredOpenWithForApps() throws {
        let dir = try makeTempDir()
        let app = dir.appendingPathComponent("Fake.app", isDirectory: true)
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        var item = LauncherItem(kind: .app, urlString: app.path, displayName: "Fake", position: .zero)
        item.openWithBundleIdentifier = missingBundleID
        item.openWithBookmarkData = try deletedAppBookmark(in: dir)
        let plan = try ItemOpener.prepareOpen(item, withApplicationAt: nil, settings: .default).get()
        XCTAssertTrue(plan.isApp)
        XCTAssertNil(plan.openWithURL)
        XCTAssertEqual(plan.url.path, app.path)
    }

    func testPrepareRevealSkipsURLItems() {
        let item = LauncherItem(kind: .url, urlString: "https://example.com", displayName: "Example", position: .zero)
        XCTAssertNil(ItemOpener.prepareReveal(item))
    }

    func testPrepareRevealFailsWhenLocationUnresolvable() throws {
        let missing = try makeTempDir().appendingPathComponent("gone.txt")
        let item = LauncherItem(kind: .file, urlString: missing.path, displayName: "gone", position: .zero)
        XCTAssertEqual(failureMessage(ItemOpener.prepareReveal(item)), ItemOpener.unresolvedLocationMessage)
    }

    // MARK: - Trashed / missing targets

    private func unavailableTarget<T>(_ result: Result<T, ItemOpener.Failure>?) -> ItemOpener.UnavailableTarget? {
        guard case .failure(let failure)? = result else { return nil }
        return failure.unavailableTarget
    }

    /// File under a `.Trash` path component (stands in for `~/.Trash` without touching it).
    private func makeTrashedFile() throws -> URL {
        let trash = try makeTempDir().appendingPathComponent(".Trash", isDirectory: true)
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        let file = trash.appendingPathComponent("doc.txt")
        try "hi".write(to: file, atomically: true, encoding: .utf8)
        return file
    }

    func testStatusReportsTrashedMissingAndAvailable() throws {
        let trashed = try makeTrashedFile()
        let trashedItem = LauncherItem(kind: .file, urlString: trashed.path, displayName: "doc", position: .zero)
        XCTAssertEqual(ItemURLResolver.status(of: trashedItem, resolved: ItemURLResolver.resolve(trashedItem)), .trashed)

        let missing = try makeTempDir().appendingPathComponent("gone.txt")
        let missingItem = LauncherItem(kind: .file, urlString: missing.path, displayName: "gone", position: .zero)
        XCTAssertEqual(ItemURLResolver.status(of: missingItem, resolved: ItemURLResolver.resolve(missingItem)), .missing)

        let urlItem = LauncherItem(kind: .url, urlString: "https://example.com", displayName: "Example", position: .zero)
        XCTAssertEqual(ItemURLResolver.status(of: urlItem, resolved: ItemURLResolver.resolve(urlItem)), .available)
    }

    func testPrepareOpenFailsForTrashedTarget() throws {
        let file = try makeTrashedFile()
        let item = LauncherItem(kind: .file, urlString: file.path, displayName: "doc", position: .zero)
        let result = ItemOpener.prepareOpen(item, withApplicationAt: nil, settings: .default)
        XCTAssertEqual(failureMessage(result), LauncherItem.Kind.file.trashedTargetMessage)
        XCTAssertEqual(unavailableTarget(result), .trashed(URL(fileURLWithPath: file.path)))
    }

    func testPrepareOpenMarksMissingTarget() throws {
        let missing = try makeTempDir().appendingPathComponent("gone.txt")
        let item = LauncherItem(kind: .file, urlString: missing.path, displayName: "gone", position: .zero)
        XCTAssertEqual(unavailableTarget(ItemOpener.prepareOpen(item, withApplicationAt: nil, settings: .default)), .missing)
        XCTAssertEqual(unavailableTarget(ItemOpener.prepareReveal(item)), .missing)
    }

    func testPrepareRevealAllowsTrashedTarget() throws {
        let file = try makeTrashedFile()
        let item = LauncherItem(kind: .file, urlString: file.path, displayName: "doc", position: .zero)
        XCTAssertEqual(try ItemOpener.prepareReveal(item)?.get().url.path, file.path)
    }

    func testTrashedFileDragIsPrivateOnly() throws {
        let file = try makeTrashedFile()
        let item = LauncherItem(kind: .file, urlString: file.path, displayName: "doc", position: .zero)
        XCTAssertFalse(ItemDragPasteboard.makeDragWriter(itemID: item.id, item: item).allowsExternalCopy)
    }
}
