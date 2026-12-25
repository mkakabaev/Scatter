import Foundation

/// Shared file extensions used across ingest, Open With, drag/Quick Look, and persistence.
struct FileExtension: RawRepresentable, Hashable, Sendable {
    let rawValue: String

    init(rawValue: String) {
        self.rawValue = rawValue
    }

    init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    /// macOS application bundle (`.app`).
    static let app = Self("app")

    /// Code OSS / VS Code / Cursor workspace file (`.code-workspace`).
    static let codeWorkspace = Self("code-workspace")

    /// Scatter library snapshot archive (`.scatterlib`).
    static let scatterlib = Self("scatterlib")

    /// macOS internet shortcut (`.webloc`) for URL drag and Quick Look.
    static let webloc = Self("webloc")

    /// Icon sidecar bitmap, and the fallback managed-paste encoding (`.png`).
    static let png = Self("png")

    /// Extension with leading dot (e.g. `".webloc"`).
    var dotted: String { ".\(rawValue)" }

    /// Case-insensitive match against a raw extension string (without leading dot).
    func matches(_ candidate: String) -> Bool {
        candidate.caseInsensitiveCompare(rawValue) == .orderedSame
    }
}

extension URL {
    /// Case-insensitive check against a `FileExtension` (e.g. `url.hasPathExtension(.app)`).
    func hasPathExtension(_ expected: FileExtension) -> Bool {
        expected.matches(pathExtension)
    }
}
