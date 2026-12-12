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
            position: .init(.zero),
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

    func testOpenConfigurationSkipsTZWhenApplyTimeZoneOff() {
        var settings = AppState.Settings.default
        settings.timeZoneIdentifier = "Europe/Moscow"
        let item = LauncherItem(
            kind: .app,
            displayName: "App",
            position: .init(.zero),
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
            position: .init(.zero),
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
}
