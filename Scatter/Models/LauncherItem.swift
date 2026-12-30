import Foundation
import CoreGraphics

// cSpell: ignore favicons

struct LauncherItem: Codable, Identifiable, Equatable {

    enum Kind: String, Codable {
        case app
        case file
        case folder
        case url

        /// Files and folders are eligible for the Finder-drop Open With confirmation when a
        /// `.code-workspace` handler exists. Files still need `EditorOpenableDetector`;
        /// `*.code-workspace` files skip the dialog.
        var offersOpenWithOnDrop: Bool {
            self == .file || self == .folder
        }

        var missingTargetMessage: String {
            switch self {
            case .folder:
                return "This folder no longer exists."
            case .file:
                return "This file no longer exists."
            case .app:
                return "This application no longer exists."
            case .url:
                return "The item’s location could not be resolved."
            }
        }

        var trashedTargetMessage: String {
            switch self {
            case .folder:
                return "This folder is in the Trash. Put it back in Finder to open it."
            case .file:
                return "This file is in the Trash. Put it back in Finder to open it."
            case .app:
                return "This application is in the Trash. Put it back in Finder to open it."
            case .url:
                return "The item’s location could not be resolved."
            }
        }

        /// Short kind spoken after the tile name (VoiceOver value).
        var accessibilityValue: String {
            switch self {
            case .app: return "Application"
            case .file: return "File"
            case .folder: return "Folder"
            case .url: return "Link"
            }
        }
    }

    var id: UUID
    var kind: Kind
    var bookmarkData: Data?
    var urlString: String?
    var displayName: String
    /// Derived top-left from `gridColumn`/`gridRow` + empty-row compression. Memory only.
    var position: CGPoint
    /// Painted tile height from `displayName` + settings (title lines used). Memory only —
    /// refreshed in `SnapToGrid.applyCompressedPositions` (settings / rename / place).
    var paintedHeight: CGFloat
    /// Stable grid coordinates. Absolute `position` is derived from these + empty-row compression.
    var gridColumn: Int
    var gridRow: Int
    var openWithBookmarkData: Data?
    var openWithBundleIdentifier: String?
    /// Visible tile swatch. `nil` and fully transparent hex are both clear.
    var backgroundColor: HexColor? {
        didSet { backgroundColor = Self.visibleBackground(backgroundColor) }
    }
    var applyTimeZone: Bool
    /// Last successful open through Scatter; orders the sidebar Recent list. `nil` = never opened.
    var lastOpenedAt: Date?
    /// In-memory custom tile PNG (`nil` = system / generic icon).
    /// Persisted as `icons/<id>.png` via `ItemIconStore` (URL favicons + image/video posters);
    /// hydrated at launch. Never encoded into `state.json`.
    var iconPNGData: Data?

    init(
        id: UUID = UUID(),
        kind: Kind,
        bookmarkData: Data? = nil,
        urlString: String? = nil,
        displayName: String,
        position: CGPoint,
        paintedHeight: CGFloat = 0,
        gridColumn: Int = 0,
        gridRow: Int = 0,
        openWithBookmarkData: Data? = nil,
        openWithBundleIdentifier: String? = nil,
        backgroundColor: HexColor? = nil,
        applyTimeZone: Bool = false,
        lastOpenedAt: Date? = nil,
        iconPNGData: Data? = nil
    ) {
        self.id = id
        self.kind = kind
        self.bookmarkData = bookmarkData
        self.urlString = urlString
        self.displayName = displayName
        self.position = position
        self.paintedHeight = paintedHeight
        self.gridColumn = gridColumn
        self.gridRow = gridRow
        self.openWithBookmarkData = openWithBookmarkData
        self.openWithBundleIdentifier = openWithBundleIdentifier
        self.backgroundColor = Self.visibleBackground(backgroundColor)
        self.applyTimeZone = applyTimeZone
        self.lastOpenedAt = lastOpenedAt
        self.iconPNGData = iconPNGData
    }

    /// Zero-alpha hex is stored as no swatch (same as a missing `backgroundColor`).
    private static func visibleBackground(_ color: HexColor?) -> HexColor? {
        guard let color, !color.isFullyTransparent else { return nil }
        return color
    }

    private enum CodingKeys: String, CodingKey {
        case id, kind, bookmarkData, urlString, displayName
        case gridColumn, gridRow
        case openWithBookmarkData, openWithBundleIdentifier
        case backgroundColor, applyTimeZone, lastOpenedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        kind = try c.decode(Kind.self, forKey: .kind)
        bookmarkData = try c.decodeIfPresent(Data.self, forKey: .bookmarkData)
        urlString = try c.decodeIfPresent(String.self, forKey: .urlString)
        displayName = try c.decode(String.self, forKey: .displayName)
        position = .zero
        paintedHeight = 0
        gridColumn = try c.decodeIfPresent(Int.self, forKey: .gridColumn) ?? 0
        gridRow = try c.decodeIfPresent(Int.self, forKey: .gridRow) ?? 0
        openWithBookmarkData = try c.decodeIfPresent(Data.self, forKey: .openWithBookmarkData)
        openWithBundleIdentifier = try c.decodeIfPresent(String.self, forKey: .openWithBundleIdentifier)
        // Invalid hex or zero alpha → clear tile background; do not fail the item (or the layout).
        backgroundColor = Self.visibleBackground(try? c.decodeIfPresent(HexColor.self, forKey: .backgroundColor))
        applyTimeZone = try c.decodeIfPresent(Bool.self, forKey: .applyTimeZone) ?? false
        // A bad date only drops the item from Recent; do not fail the item.
        lastOpenedAt = try? c.decodeIfPresent(Date.self, forKey: .lastOpenedAt)
        iconPNGData = nil
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(kind, forKey: .kind)
        try c.encodeIfPresent(bookmarkData, forKey: .bookmarkData)
        try c.encodeIfPresent(urlString, forKey: .urlString)
        try c.encode(displayName, forKey: .displayName)
        try c.encode(gridColumn, forKey: .gridColumn)
        try c.encode(gridRow, forKey: .gridRow)
        try c.encodeIfPresent(openWithBookmarkData, forKey: .openWithBookmarkData)
        try c.encodeIfPresent(openWithBundleIdentifier, forKey: .openWithBundleIdentifier)
        try c.encodeIfPresent(backgroundColor, forKey: .backgroundColor)
        if applyTimeZone {
            try c.encode(true, forKey: .applyTimeZone)
        }
        try c.encodeIfPresent(lastOpenedAt, forKey: .lastOpenedAt)
    }

    var hasOpenWith: Bool {
        openWithBundleIdentifier != nil || openWithBookmarkData != nil
    }

    /// Open With is for files, folders, and URLs — never apps.
    var supportsOpenWith: Bool { kind != .app }
}
