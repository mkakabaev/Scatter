import Foundation

struct AppState: Codable, Equatable {
    var collections: [Collection]
    var settings: Settings

    static let empty = AppState(collections: [], settings: .default)

    init(collections: [Collection], settings: Settings) {
        self.collections = collections
        self.settings = settings
    }

    private enum CodingKeys: String, CodingKey {
        case collections, settings
    }

    /// A collection shell this build cannot decode is left out instead of failing the whole
    /// layout (same idea as lossy items). Invalid / missing settings fall back to defaults.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        collections = (try c.decodeIfPresent([LossyCollection].self, forKey: .collections) ?? [])
            .compactMap(\.collection)
        settings = (try? c.decodeIfPresent(Settings.self, forKey: .settings)) ?? .default
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(collections, forKey: .collections)
        try c.encode(settings, forKey: .settings)
    }

    private struct LossyCollection: Decodable {
        let collection: Collection?

        init(from decoder: Decoder) throws {
            collection = try? Collection(from: decoder)
        }
    }

    struct Collection: Codable, Identifiable, Equatable {
        var id: UUID
        var name: String
        var sortIndex: Int
        var items: [LauncherItem]

        init(id: UUID = UUID(), name: String, sortIndex: Int, items: [LauncherItem] = []) {
            self.id = id
            self.name = name
            self.sortIndex = sortIndex
            self.items = items
        }

        private enum CodingKeys: String, CodingKey {
            case id, name, sortIndex, items
        }

        /// An item this build cannot decode (e.g. a `kind` added by a newer build) is left out
        /// instead of failing the whole layout. `StatePersister` compares against the raw item
        /// count so it can back up the original file and tell the user.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(UUID.self, forKey: .id)
            name = try c.decode(String.self, forKey: .name)
            sortIndex = try c.decode(Int.self, forKey: .sortIndex)
            items = (try c.decodeIfPresent([LossyItem].self, forKey: .items) ?? []).compactMap(\.item)
        }

        private struct LossyItem: Decodable {
            let item: LauncherItem?

            init(from decoder: Decoder) throws {
                item = try? LauncherItem(from: decoder)
            }
        }
    }

    struct Settings: Equatable {
        var backgroundColor: HexColor
        /// Sidebar chrome fill (independent of window `backgroundColor`).
        var sidebarColor: HexColor
        var iconSize: Double
        var labelSize: Double
        /// Title lines reserved per tile; see `TileMetrics` for clamps.
        var titleLineLimit: Int
        var gridSpacingHorizontal: Double
        var gridSpacingVertical: Double
        /// Empty-row pitch as a fraction of a full occupied row; see `SnapToGrid` for clamps.
        var emptyRowHeightFactor: Double
        var selectedCollectionID: UUID?
        /// Collection panel width. Restored on launch; see `WindowMetrics` for clamps.
        var sidebarWidth: Double
        var windowWidth: Double
        var windowHeight: Double
        /// IANA time zone (`America/Los_Angeles`). `nil` means the system zone — do not inject `TZ`.
        var timeZoneIdentifier: String?
        var launchAtLogin: Bool

        static let `default` = Settings(
            backgroundColor: HexColor(rawValue: "#F21E1E1E")!,
            sidebarColor: HexColor(rawValue: "#59000000")!, // was Color.black.opacity(0.35)
            iconSize: 64,
            labelSize: 12,
            titleLineLimit: 2,
            gridSpacingHorizontal: 6,
            gridSpacingVertical: 2,
            emptyRowHeightFactor: SnapToGrid.defaultEmptyRowHeightFactor,
            selectedCollectionID: nil,
            sidebarWidth: WindowMetrics.defaultSidebarWidth,
            windowWidth: 730,
            windowHeight: 470,
            timeZoneIdentifier: nil,
            launchAtLogin: false
        )
    }
}

extension AppState.Settings: Codable {
    private enum CodingKeys: String, CodingKey {
        case backgroundColor, sidebarColor, iconSize, labelSize, titleLineLimit
        case gridSpacingHorizontal, gridSpacingVertical, emptyRowHeightFactor
        case selectedCollectionID, sidebarWidth, windowWidth, windowHeight
        case timeZoneIdentifier, launchAtLogin
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // Invalid hex must not fail the whole `AppState` (would seed Finder/Safari).
        backgroundColor = (try? c.decodeIfPresent(HexColor.self, forKey: .backgroundColor))
            ?? Self.default.backgroundColor
        sidebarColor = (try? c.decodeIfPresent(HexColor.self, forKey: .sidebarColor))
            ?? Self.default.sidebarColor
        iconSize = TileMetrics.clampedIconSize(
            (try? c.decodeIfPresent(Double.self, forKey: .iconSize)) ?? Self.default.iconSize
        )
        labelSize = TileMetrics.clampedLabelSize(
            (try? c.decodeIfPresent(Double.self, forKey: .labelSize)) ?? Self.default.labelSize
        )
        titleLineLimit = TileMetrics.clampedTitleLineLimit(
            (try? c.decodeIfPresent(Int.self, forKey: .titleLineLimit)) ?? Self.default.titleLineLimit
        )
        gridSpacingHorizontal = ((try? c.decodeIfPresent(Double.self, forKey: .gridSpacingHorizontal))
            ?? Self.default.gridSpacingHorizontal).rounded()
        gridSpacingVertical = ((try? c.decodeIfPresent(Double.self, forKey: .gridSpacingVertical))
            ?? Self.default.gridSpacingVertical).rounded()
        emptyRowHeightFactor = SnapToGrid.clampedEmptyRowHeightFactor(
            (try? c.decodeIfPresent(Double.self, forKey: .emptyRowHeightFactor))
                ?? Self.default.emptyRowHeightFactor
        )
        selectedCollectionID = try? c.decodeIfPresent(UUID.self, forKey: .selectedCollectionID)
        sidebarWidth = ((try? c.decodeIfPresent(Double.self, forKey: .sidebarWidth))
            ?? Self.default.sidebarWidth).rounded()
        windowWidth = WindowMetrics.clampedWidth(
            (try? c.decodeIfPresent(Double.self, forKey: .windowWidth)) ?? Self.default.windowWidth
        )
        windowHeight = WindowMetrics.clampedHeight(
            (try? c.decodeIfPresent(Double.self, forKey: .windowHeight)) ?? Self.default.windowHeight
        )
        timeZoneIdentifier = try? c.decodeIfPresent(String.self, forKey: .timeZoneIdentifier)
        launchAtLogin = (try? c.decodeIfPresent(Bool.self, forKey: .launchAtLogin)) ?? false
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(backgroundColor, forKey: .backgroundColor)
        try c.encode(sidebarColor, forKey: .sidebarColor)
        try c.encode(iconSize, forKey: .iconSize)
        try c.encode(labelSize, forKey: .labelSize)
        try c.encode(titleLineLimit, forKey: .titleLineLimit)
        try c.encode(gridSpacingHorizontal, forKey: .gridSpacingHorizontal)
        try c.encode(gridSpacingVertical, forKey: .gridSpacingVertical)
        try c.encode(emptyRowHeightFactor, forKey: .emptyRowHeightFactor)
        try c.encodeIfPresent(selectedCollectionID, forKey: .selectedCollectionID)
        try c.encode(sidebarWidth, forKey: .sidebarWidth)
        try c.encode(windowWidth, forKey: .windowWidth)
        try c.encode(windowHeight, forKey: .windowHeight)
        try c.encodeIfPresent(timeZoneIdentifier, forKey: .timeZoneIdentifier)
        try c.encode(launchAtLogin, forKey: .launchAtLogin)
    }
}
