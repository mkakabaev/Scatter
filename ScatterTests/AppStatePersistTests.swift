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
                  "gridColumn": 0,
                  "gridRow": 0
                },
                {
                  "id": "\(badID.uuidString)",
                  "kind": "not-a-real-kind",
                  "displayName": "Bad",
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

    func testSettingsDecodeClampsGridSpacing() throws {
        let json = """
        {
          "collections": [],
          "settings": {
            "gridSpacingHorizontal": 999,
            "gridSpacingVertical": -4
          }
        }
        """
        let data = try XCTUnwrap(json.data(using: .utf8))
        let state = try JSONDecoder().decode(AppState.self, from: data)
        XCTAssertEqual(state.settings.gridSpacingHorizontal, SnapToGrid.maxGridSpacing)
        XCTAssertEqual(state.settings.gridSpacingVertical, SnapToGrid.minGridSpacing)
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

    func testZeroAlphaItemBackgroundDecodesAsClear() throws {
        let itemID = UUID()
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
                  "id": "\(itemID.uuidString)",
                  "kind": "app",
                  "displayName": "Clear",
                  "gridColumn": 0,
                  "gridRow": 0,
                  "backgroundColor": "#00000000"
                },
                {
                  "id": "\(UUID().uuidString)",
                  "kind": "file",
                  "displayName": "Tinted",
                  "gridColumn": 1,
                  "gridRow": 0,
                  "backgroundColor": "#97FFEC00"
                }
              ]
            }
          ],
          "settings": {}
        }
        """
        let data = try XCTUnwrap(json.data(using: .utf8))
        let state = try JSONDecoder().decode(AppState.self, from: data)
        XCTAssertNil(state.collections[0].items[0].backgroundColor)
        XCTAssertEqual(state.collections[0].items[1].backgroundColor, HexColor(parsing: "#97FFEC00"))

        let encoded = try JSONEncoder().encode(state.collections[0].items[0])
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        XCTAssertNil(object["backgroundColor"])
    }

    func testInvalidLastOpenedAtKeepsTheItem() throws {
        let json = """
        {"id": "\(UUID().uuidString)", "kind": "app", "displayName": "App", "lastOpenedAt": "yesterday"}
        """
        let item = try JSONDecoder().decode(LauncherItem.self, from: Data(json.utf8))
        XCTAssertNil(item.lastOpenedAt)
    }

    func testZeroAlphaItemBackgroundInitIsClear() {
        let item = LauncherItem(
            kind: .app,
            displayName: "Clear",
            position: .zero,
            backgroundColor: HexColor(parsing: "#00000000")
        )
        XCTAssertNil(item.backgroundColor)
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

    func testHexOfValidLengthWithNonHexDigitsIsRejected() {
        XCTAssertNil(HexColor(parsing: "#GGGGGG"))
        XCTAssertNil(HexColor(parsing: "#12ZZ56"))
        XCTAssertNil(HexColor(parsing: "+12345"))
        XCTAssertNil(HexColor(parsing: "#FF１２３４"))
        XCTAssertEqual(HexColor(parsing: "#1e1e1e"), HexColor(rawValue: "#1E1E1E"))
    }

    func testNonHexBackgroundColorOfValidLengthFallsBackToDefault() throws {
        let json = """
        {
          "collections": [],
          "settings": {
            "backgroundColor": "#GGGGGG"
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
