import AppKit
import UniformTypeIdentifiers

/// Shared custom / UTI pasteboard types used across ingest and external drag.
extension NSPasteboard.PasteboardType {
    /// Private canvas item id (`com.kakabaev.scatter.internal-item`). Stable across Debug / Install.
    static let internalItem = NSPasteboard.PasteboardType("\(AppIdentity.productReverseDNS).internal-item")

    /// Browser / webloc link title (`public.url-name`).
    static let urlName = NSPasteboard.PasteboardType("public.url-name")

    /// Legacy Safari / WebKit titles array (`WebURLsWithTitlesPboardType`).
    static let webURLsWithTitles = NSPasteboard.PasteboardType("WebURLsWithTitlesPboardType")

    /// VS Code / Cursor Explorer file copy (`code/file-list`).
    static let vsCodeFileList = NSPasteboard.PasteboardType("code/file-list")

    /// Legacy Finder filename array (`NSFilenamesPboardType`).
    static let filenames = NSPasteboard.PasteboardType("NSFilenamesPboardType")

    /// Safari Copy Link / rich-link paste (`com.apple.linkpresentation.metadata`).
    static let linkPresentationMetadata = NSPasteboard.PasteboardType(
        "com.apple.linkpresentation.metadata"
    )

    /// UTI-backed `public.url` (same raw value as `.URL` on current macOS).
    static let publicURL = NSPasteboard.PasteboardType(UTType.url.identifier)

    /// UTI-backed `public.file-url` (same raw value as `.fileURL` on current macOS).
    static let publicFileURL = NSPasteboard.PasteboardType(UTType.fileURL.identifier)

    /// Modern file-promise item metadata (`com.apple.NSFilePromiseItemMetaData`).
    /// Screenshot UI and other promise sources advertise this alongside `.filePromise`.
    static let filePromiseItemMetaData = NSPasteboard.PasteboardType(
        "com.apple.NSFilePromiseItemMetaData"
    )

    /// Promised content UTI (`com.apple.pasteboard.promised-file-content-type`).
    static let promisedFileContentType = NSPasteboard.PasteboardType(
        "com.apple.pasteboard.promised-file-content-type"
    )
}
