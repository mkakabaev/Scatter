import AppKit
import UniformTypeIdentifiers

/// One pasteboard parse for Finder / browser / editor drop and ⌘V.
struct PasteboardContents {

    struct Item {
        var url: URL
        /// `public.url-name` for http(s); nil for files / folders / apps.
        var title: String?
    }

    var items: [Item]
    /// File paths (native file URLs or a VS Code file list) were on the pasteboard, even if all
    /// were missing. ⌘V must not fall back to a bitmap then — Finder copies carry an icon TIFF.
    var offeredFilePaths = false
    /// `pasted-images/` files written for this read (bitmap ⌘V, file-promise drop). Nothing else
    /// references them yet — recycle them if the ingest does not land.
    var materializedPastes: [URL] = []

    var isEmpty: Bool { items.isEmpty }

    /// One freshly saved managed paste.
    static func materializedPaste(_ url: URL) -> PasteboardContents {
        PasteboardContents(items: [.init(url: url, title: nil)], materializedPastes: [url])
    }

    fileprivate static func untitled(_ urls: [URL], offeredFilePaths: Bool = false) -> PasteboardContents {
        PasteboardContents(items: urls.map { .init(url: $0, title: nil) }, offeredFilePaths: offeredFilePaths)
    }

    /// Each tile owns its managed paste: an existing `pasted-images/` file coming back in (Reveal
    /// then drag from Finder, Add…, Copy in Finder) is swapped for a fresh copy, tracked in
    /// `materializedPastes`. Nil when any copy fails; the copies made here are recycled, the
    /// caller still owns the original `materializedPastes`.
    func owningManagedPastes() -> PasteboardContents? {
        var result = self
        let fresh = Set(materializedPastes.map(\.standardizedFileURL))
        var copies: [URL] = []
        for index in result.items.indices {
            let url = result.items[index].url
            guard !fresh.contains(url.standardizedFileURL), PastedImageStore.isManaged(url) else { continue }
            guard let copy = PastedImageStore.duplicateIfManaged(url) else {
                copies.forEach(PastedImageStore.removeIfManaged)
                return nil
            }
            copies.append(copy)
            result.items[index].url = copy
        }
        result.materializedPastes += copies
        return result
    }
}

enum PasteboardIngest {
    /// Type-level “could ⌘V ingest this?” check for enabling Paste. Does not stat files or decode images.
    /// A later `read` / `imagePNGData` may still be empty (missing paths, undecodable bitmap).
    static func containsIngestiblePayload(on pasteboard: NSPasteboard) -> Bool {
        let candidates: [NSPasteboard.PasteboardType] = [
            .fileURL,
            .filenames,
            .vsCodeFileList,
            .URL,
            .png,
            .tiff,
        ]
        if pasteboard.availableType(from: candidates) != nil {
            return true
        }
        if let string = pasteboard.string(forType: .string), URL.httpURL(from: string) != nil {
            return true
        }
        return (pasteboard.types ?? []).contains { type in
            UTType(type.rawValue)?.conforms(to: .image) == true
        }
    }

    /// Screenshot UI / other file-promise drags. Type names only — no decode or disk write.
    /// Promise sources often also offer a temporary `public.file-url` that can vanish after drop.
    static func containsFilePromise(on pasteboard: NSPasteboard) -> Bool {
        // Prefer `NSFilePromiseReceiver.readableDraggedTypes` over deprecated `.filePromise`.
        var markers: [NSPasteboard.PasteboardType] = NSFilePromiseReceiver.readableDraggedTypes.map {
            NSPasteboard.PasteboardType($0)
        }
        markers.append(contentsOf: [
            .filePromiseItemMetaData,
            .promisedFileContentType,
        ])
        return pasteboard.availableType(from: markers) != nil
    }

    /// Drop commit (not drag-update): file-promise + drawable bitmap → owned `pasted-images/` file
    /// per promised image — Screenshot UI and browser image drags become image tiles, not their
    /// temp path or the image's web address. Durable file URLs still win (they are the files).
    /// Keeps `read(from:)` side-effect-free for `draggingUpdated` caching. Falls back to `read`
    /// when there is no promise, no bitmap, or every managed save fails.
    static func readMaterializingFilePromises(from pasteboard: NSPasteboard) -> PasteboardContents {
        let plain = read(from: pasteboard)
        guard containsFilePromise(on: pasteboard),
              plain.items.allSatisfy({ !$0.url.isFileURL || isTemporaryPromiseFile($0.url) })
        else { return plain }
        let saved = promisedImagePNGs(on: pasteboard).compactMap(PastedImageStore.savePNG)
        guard !saved.isEmpty else { return refusingTemporaryPromiseFiles(plain) }
        return PasteboardContents(items: saved.map { .init(url: $0, title: nil) }, materializedPastes: saved)
    }

    /// Screenshot temp paths vanish after drop — never bookmark them when materializing failed.
    private static func refusingTemporaryPromiseFiles(_ contents: PasteboardContents) -> PasteboardContents {
        var result = contents
        result.items.removeAll { $0.url.isFileURL && isTemporaryPromiseFile($0.url) }
        return result
    }

    /// Promise sources stage their file under the per-user temp area, which can vanish after drop.
    private static func isTemporaryPromiseFile(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        let path = url.standardizedFileURL.path
        return path.hasPrefix("/var/folders/") || path.hasPrefix("/private/var/folders/")
    }

    /// One PNG per pasteboard item that carries a bitmap; else the pasteboard-level bitmap.
    private static func promisedImagePNGs(on pasteboard: NSPasteboard) -> [Data] {
        let perItem = (pasteboard.pasteboardItems ?? []).compactMap { item -> Data? in
            if let png = item.data(forType: .png), looksLikeImage(png) { return png }
            return item.data(forType: .tiff).flatMap(pngData(fromImageData:))
        }
        if !perItem.isEmpty { return perItem }
        return imagePNGData(from: pasteboard).map { [$0] } ?? []
    }

    /// Drag-accept check: existing file/URL ingest, or a file-promise that still advertises an image type.
    static func canAcceptDrop(on pasteboard: NSPasteboard) -> Bool {
        if !read(from: pasteboard).isEmpty {
            return true
        }
        guard containsFilePromise(on: pasteboard) else { return false }
        if pasteboard.availableType(from: [.png, .tiff]) != nil {
            return true
        }
        return (pasteboard.types ?? []).contains { type in
            UTType(type.rawValue)?.conforms(to: .image) == true
        }
    }

    /// Copy Link payload on `pasteboard`. Plain text and `public.url` are the absolute http(s) URL.
    /// `public.url-name` and `WebURLsWithTitles` are set when `title` is a usable name.
    /// No file URL (ingest prefers files and would skip the link), no private item id, and no
    /// Link Presentation metadata (that marks a paste as Safari and can bind Always Open).
    /// Returns false when `url` is not http(s) or the pasteboard rejects the write.
    @discardableResult
    static func writeLink(url: URL, title: String, to pasteboard: NSPasteboard = .general) -> Bool {
        guard url.isHTTP else { return false }
        let absolute = url.absoluteString
        let name = linkTitle(title, urlString: absolute)
        // Pasteboard-level writes: `writeObjects` drops the legacy WebURLsWithTitles type.
        pasteboard.clearContents()
        var types: [NSPasteboard.PasteboardType] = [.publicURL, .string]
        if name != nil {
            types.append(contentsOf: [.urlName, .webURLsWithTitles])
        }
        guard pasteboard.addTypes(types, owner: nil) != 0 else { return false }
        guard pasteboard.setString(absolute, forType: .publicURL),
              pasteboard.setString(absolute, forType: .string) else { return false }
        if let name {
            guard pasteboard.setString(name, forType: .urlName),
                  pasteboard.setPropertyList([[absolute], [name]], forType: .webURLsWithTitles) else {
                return false
            }
        }
        return true
    }

    /// Prefer on-disk file URLs; otherwise VS Code/Cursor `code/file-list`; otherwise http(s); otherwise
    /// any file or http(s) `NSURL`.
    /// Does not read raw bitmap pastes — those are ⌘V-only via `imagePNGData(from:)`.
    static func read(from pasteboard: NSPasteboard) -> PasteboardContents {
        if let files = pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL], !files.isEmpty {
            let existing = files.filter {
                FileManager.default.fileExists(atPath: $0.path) && !PastedImageStore.isUnsafeTileTarget($0)
            }
            // File URLs were offered: never fall through to text/http when all are missing.
            return .untitled(existing, offeredFilePaths: true)
        }

        // VS Code / Cursor Explorer copy: private type with newline-separated URI strings.
        // Readable at pasteboard level even when macOS stores it under a dyn. UTI on the item.
        // Same as native file URLs: missing paths → empty (beep), never fall through to http(s).
        if let codeList = urlsFromVSCodeFileList(on: pasteboard) {
            let existing = codeList.filter {
                FileManager.default.fileExists(atPath: $0.path) && !PastedImageStore.isUnsafeTileTarget($0)
            }
            return .untitled(existing, offeredFilePaths: true)
        }

        if let link = webLink(on: pasteboard) {
            return link
        }

        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL], !urls.isEmpty {
            // Same missing-path rule as the file-URL-only branch: drop absent files. Other schemes
            // (`vnc:`, `mailto:`, …) have no tile kind.
            let kept = urls.filter { url in
                if url.isFileURL {
                    return FileManager.default.fileExists(atPath: url.path)
                        && !PastedImageStore.isUnsafeTileTarget(url)
                }
                return url.isHTTPWithHost
            }
            if urls.contains(where: \.isFileURL) {
                return .untitled(kept, offeredFilePaths: true)
            }
            if !kept.isEmpty {
                return .untitled(kept)
            }
        }

        return PasteboardContents(items: [])
    }

    private static func webLink(on pasteboard: NSPasteboard) -> PasteboardContents? {
        guard let url = webURL(on: pasteboard) else { return nil }
        let title = WebDisplayName.usableTitle(pasteboard.string(forType: .urlName))
        return PasteboardContents(items: [.init(url: url, title: title)])
    }

    /// Heuristic: general pasteboard carries Link Presentation metadata → treat source as Safari.
    static func containsLinkPresentationMetadata(on pasteboard: NSPasteboard) -> Bool {
        pasteboard.data(forType: .linkPresentationMetadata) != nil
    }

    /// Raw clipboard bitmap for ⌘V when `read(from:)` is empty (screenshots, Copy Image, Preview).
    /// Prefers PNG bytes; otherwise TIFF / `NSImage` → PNG. Nil when nothing drawable is present.
    static func imagePNGData(from pasteboard: NSPasteboard) -> Data? {
        if let png = pasteboard.data(forType: .png), looksLikeImage(png) {
            return png
        }
        if let tiff = pasteboard.data(forType: .tiff), let png = pngData(fromImageData: tiff) {
            return png
        }
        if let images = pasteboard.readObjects(forClasses: [NSImage.self], options: nil) as? [NSImage],
           let image = images.first,
           let tiff = image.tiffRepresentation,
           let png = pngData(fromImageData: tiff) {
            return png
        }
        return nil
    }

    private static func looksLikeImage(_ data: Data) -> Bool {
        guard !data.isEmpty else { return false }
        return NSImage(data: data) != nil
    }

    private static func pngData(fromImageData data: Data) -> Data? {
        guard let image = NSImage(data: data),
              let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }

    private static func urlsFromVSCodeFileList(on pasteboard: NSPasteboard) -> [URL]? {
        guard let data = pasteboard.data(forType: .vsCodeFileList),
              let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else {
            return nil
        }
        let urls = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .compactMap { URL(string: String($0)) }
        return urls.isEmpty ? nil : urls
    }

    private static func webURL(on pasteboard: NSPasteboard) -> URL? {
        if let string = pasteboard.string(forType: .URL), let url = URL.httpURL(from: string) {
            return url
        }
        if let data = pasteboard.data(forType: .URL) {
            if let string = String(data: data, encoding: .utf8), let url = URL.httpURL(from: string) {
                return url
            }
            if let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? String,
               let url = URL.httpURL(from: plist) {
                return url
            }
            if let url = URL(dataRepresentation: data, relativeTo: nil), url.isHTTPWithHost {
                return url
            }
        }
        // Browser address-bar / plain Copy often puts only UTF-8 text on the pasteboard.
        if let string = pasteboard.string(forType: .string), let url = URL.httpURL(from: string) {
            return url
        }
        return nil
    }

    /// Nil when empty or identical to the URL (same rule as `WebDisplayName.of`).
    private static func linkTitle(_ title: String, urlString: String) -> String? {
        guard let name = WebDisplayName.usableTitle(title), name != urlString else { return nil }
        return name
    }
}
