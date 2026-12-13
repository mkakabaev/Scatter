import XCTest
@testable import Scatter_Dev

final class AppStatePersistTests: XCTestCase {
    func testLossyItemDecodeDropsUndecodableItems() throws {
        let goodID = UUID()
        let badID = UUID()
        let collectionID = UUID()
        let json = """
        {
          "collections": [
            {
              "id": "\(collectionID.uuidString)",
              "name": "Test",
              "sortIndex": 0,
              "items": [
                {
                  "id": "\(goodID.uuidString)",
                  "kind": "file",
                  "displayName": "Good",
                  "position": { "x": 0, "y": 0 },
                  "gridColumn": 0,
                  "gridRow": 0
                },
                {
                  "id": "\(badID.uuidString)",
                  "kind": "not-a-real-kind",
                  "displayName": "Bad",
                  "position": { "x": 0, "y": 0 },
                  "gridColumn": 1,
                  "gridRow": 0
                }
              ]
            }
          ],
          "settings": {}
        }
        """
        let data = try XCTUnwrap(json.data(using: .utf8))
        let state = try JSONDecoder().decode(AppState.self, from: data)
        XCTAssertEqual(state.collections.count, 1)
        XCTAssertEqual(state.collections[0].items.count, 1)
        XCTAssertEqual(state.collections[0].items[0].id, goodID)
    }

    func testSettingsDecodeClampsIconAndLabelSize() throws {
        let json = """
        {
          "collections": [],
          "settings": {
            "iconSize": 9999,
            "labelSize": 1
          }
        }
        """
        let data = try XCTUnwrap(json.data(using: .utf8))
        let state = try JSONDecoder().decode(AppState.self, from: data)
        XCTAssertEqual(state.settings.iconSize, TileMetrics.maxIconSize)
        XCTAssertEqual(state.settings.labelSize, TileMetrics.minLabelSize)
    }

    func testSettingsDecodeClampsWindowSizeToMinimum() throws {
        let json = """
        {
          "collections": [],
          "settings": {
            "windowWidth": 12,
            "windowHeight": 3.2
          }
        }
        """
        let data = try XCTUnwrap(json.data(using: .utf8))
        let state = try JSONDecoder().decode(AppState.self, from: data)
        XCTAssertEqual(state.settings.windowWidth, WindowMetrics.minWidth)
        XCTAssertEqual(state.settings.windowHeight, WindowMetrics.minHeight)
    }

    func testInvalidBackgroundColorFallsBackToDefault() throws {
        let json = """
        {
          "collections": [],
          "settings": {
            "backgroundColor": "not-a-color"
          }
        }
        """
        let data = try XCTUnwrap(json.data(using: .utf8))
        let state = try JSONDecoder().decode(AppState.self, from: data)
        XCTAssertEqual(state.settings.backgroundColor, AppState.Settings.default.backgroundColor)
    }

    func testMissingSidebarColorFallsBackToDefault() throws {
        let json = """
        {
          "collections": [],
          "settings": {
            "backgroundColor": "#F21E1E1E"
          }
        }
        """
        let data = try XCTUnwrap(json.data(using: .utf8))
        let state = try JSONDecoder().decode(AppState.self, from: data)
        XCTAssertEqual(state.settings.sidebarColor, AppState.Settings.default.sidebarColor)
    }

    func testInvalidSidebarColorFallsBackToDefault() throws {
        let json = """
        {
          "collections": [],
          "settings": {
            "sidebarColor": "not-a-color"
          }
        }
        """
        let data = try XCTUnwrap(json.data(using: .utf8))
        let state = try JSONDecoder().decode(AppState.self, from: data)
        XCTAssertEqual(state.settings.sidebarColor, AppState.Settings.default.sidebarColor)
    }

    func testLossyCollectionDecodeDropsUndecodableShells() throws {
        let goodID = UUID()
        let itemID = UUID()
        let json = """
        {
          "collections": [
            {
              "id": "\(goodID.uuidString)",
              "name": "Keep",
              "sortIndex": 0,
              "items": [
                {
                  "id": "\(itemID.uuidString)",
                  "kind": "file",
                  "displayName": "Doc",
                  "position": { "x": 0, "y": 0 },
                  "gridColumn": 0,
                  "gridRow": 0
                }
              ]
            },
            {
              "id": "not-a-uuid",
              "name": "Bad shell",
              "sortIndex": 1,
              "items": []
            }
          ],
          "settings": {}
        }
        """
        let data = try XCTUnwrap(json.data(using: .utf8))
        let state = try JSONDecoder().decode(AppState.self, from: data)
        XCTAssertEqual(state.collections.count, 1)
        XCTAssertEqual(state.collections[0].id, goodID)
        XCTAssertEqual(state.collections[0].items.count, 1)
        XCTAssertEqual(state.collections[0].items[0].id, itemID)
    }

    @MainActor
    func testStarterStateHasAppsCollectionWithFinderAndSafari() {
        let state = StatePersister.makeStarterState()
        XCTAssertEqual(state.collections.count, 1)
        XCTAssertEqual(state.collections[0].name, "Apps")
        XCTAssertEqual(state.collections[0].items.count, 2)
        let names = Set(state.collections[0].items.map(\.displayName))
        XCTAssertTrue(names.contains("Finder"))
        XCTAssertTrue(names.contains("Safari"))
    }
}
