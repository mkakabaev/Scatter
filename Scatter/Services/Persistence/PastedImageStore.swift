import AppKit
import Foundation

/// Bitmap pastes (⌘V) live beside `icons/` as `pasted-images/<name>.<ext>` — owned by Scatter.
enum PastedImageStore {
    /// macOS point baseline: 72 DPI is 1×, 144 DPI is 2×.
    private static let pointsPerInch: Double = 72
    private static var directory: URL {
        AppIdentity.applicationSupportDirectory
            .appendingPathComponent("pasted-images", isDirectory: true)
    }

    private static func ensureDirectory() {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private static var directoryIsSymlink: Bool {
        (try? directory.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true
    }

    /// True when `url` is a file under `pasted-images/` (symlink-resolved path prefix).
    /// The directory itself is not managed — recycling it would trash every owned paste.
    /// A symlinked `pasted-images/` owns nothing: its target is not Scatter’s to recycle.
    static func isManaged(_ url: URL) -> Bool {
        guard url.isFileURL, !directoryIsSymlink else { return false }
        let filePath = url.resolvingSymlinksInPath().standardizedFileURL.path
        let dirPath = directory.resolvingSymlinksInPath().standardizedFileURL.path
        guard !dirPath.isEmpty, filePath != dirPath else { return false }
        return filePath.hasPrefix(dirPath + "/")
    }

    /// Application Support or `pasted-images/` itself — never a tile target.
    /// A folder tile aimed at either path would make Remove recycle the library or every paste.
    static func isUnsafeTileTarget(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        let path = url.resolvingSymlinksInPath().standardizedFileURL.path
        let support = AppIdentity.applicationSupportDirectory.resolvingSymlinksInPath().standardizedFileURL.path
        let pastes = directory.resolvingSymlinksInPath().standardizedFileURL.path
        return path == support || path == pastes
    }

    /// For a path in another library’s `pasted-images/` (`…/Application Support/<folder>/pasted-images/<name>`,
    /// any identity or home): the same-named file in this library, when it exists. Nil for managed
    /// or unrelated paths. Only meaningful right after a snapshot restore filled `pasted-images/`.
    static func localCopy(ofForeignPaste url: URL) -> URL? {
        guard url.isFileURL, !isManaged(url) else { return nil }
        let parent = url.deletingLastPathComponent()
        guard parent.lastPathComponent == directory.lastPathComponent,
              parent.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent
                == AppIdentity.applicationSupportDirectory.deletingLastPathComponent().lastPathComponent
        else { return nil }
        let local = directory.appendingPathComponent(url.lastPathComponent, isDirectory: false)
        return FileManager.default.fileExists(atPath: local.path) ? local : nil
    }

    /// Write PNG bytes; returns the new file URL or nil on failure.
    static func savePNG(_ data: Data) -> URL? {
        save(data, fileExtension: FileExtension.png.rawValue)
    }

    /// Tile title for a managed paste: filename stem without a trailing `@Nx` scale suffix.
    /// The suffix stays on the file so Quick Look can show Retina size.
    static func tileDisplayName(for url: URL) -> String {
        strippingScaleSuffix(from: url.deletingPathExtension().lastPathComponent)
    }

    /// Drop a trailing `@` + digits + `x` (for example `@2x`). Unchanged when absent.
    static func strippingScaleSuffix(from name: String) -> String {
        guard let at = name.lastIndex(of: "@") else { return name }
        let suffix = name[name.index(after: at)...]
        guard suffix.count >= 2, suffix.last == "x" else { return name }
        let digits = suffix.dropLast()
        guard !digits.isEmpty, digits.allSatisfy(\.isNumber) else { return name }
        let stripped = String(name[..<at])
        return stripped.isEmpty ? name : stripped
    }

    /// Write image bytes with `fileExtension`; returns the new file URL or nil on failure.
    /// When ImageIO reports DPI/72 ≥ 2, the name gets that `@Nx` suffix so Quick Look
    /// shows Retina scale. Missing DPI leaves the name unsuffixed. Tile titles omit the suffix.
    static func save(_ data: Data, fileExtension: String) -> URL? {
        ensureDirectory()
        let url = uniqueURL(
            fileExtension: sanitizedExtension(fileExtension),
            scaleSuffix: scaleSuffix(dpi: ImageHeaderReader.dpi(from: data))
        )
        do {
            try data.write(to: url, options: [.atomic])
            return url
        } catch {
            // Call sites (e.g. paste) already beep on nil — log only here.
            Feedback.report("pasted-image save failed", error: error)
            return nil
        }
    }

    /// Recycle `pasted-images/` files not referenced by any live item (clean-load bootstrap only).
    static func pruneOrphans(keepingPaths: Set<String>) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else { return }
        for url in files where url.isFileURL {
            let path = url.resolvingSymlinksInPath().standardizedFileURL.path
            guard !keepingPaths.contains(path) else { continue }
            removeIfManaged(url)
        }
    }

    /// Move a `pasted-images/` file to the system Trash (not a permanent delete).
    static func removeIfManaged(_ url: URL) {
        guard isManaged(url), FileManager.default.fileExists(atPath: url.path) else { return }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
              !isDirectory.boolValue else { return }
        // `recycle` matches Finder Trash; `trashItem` alone was unreliable for some paths.
        NSWorkspace.shared.recycle([url]) { _, error in
            if let error {
                Feedback.report("pasted-image recycle failed", error: error)
                do {
                    var resulting: NSURL?
                    try FileManager.default.trashItem(at: url, resultingItemURL: &resulting)
                } catch {
                    Feedback.report("pasted-image trashItem failed", error: error, userCue: true)
                }
            }
        }
    }

    /// Option-drag clone: copy a managed paste file under a new name. Nil if not managed or copy fails.
    static func duplicateIfManaged(_ url: URL) -> URL? {
        guard isManaged(url) else { return nil }
        ensureDirectory()
        let dest = uniqueURL(
            fileExtension: sanitizedExtension(url.pathExtension),
            scaleSuffix: scaleSuffix(dpi: ImageHeaderReader.dpi(at: url))
        )
        do {
            try FileManager.default.copyItem(at: url, to: dest)
            return dest
        } catch {
            Feedback.report("pasted-image duplicate failed", error: error, userCue: true)
            return nil
        }
    }

    /// Folder name prefix under `temporaryDirectory` for external-drag copies.
    private static let dragTempFolderPrefix = "scatter-paste-"

    /// Temp copy for external drag under `FileManager.temporaryDirectory` /
    /// `scatter-paste-<uuid>/<filename>`. Always a real file (never a symlink — a consumer
    /// could follow it into the owned file); `copyItem` clones on APFS, so large pastes stay cheap.
    /// Never put the live Application Support path on the pasteboard.
    static func makeDragTempCopy(of url: URL) -> URL? {
        guard isManaged(url), FileManager.default.fileExists(atPath: url.path) else { return nil }
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(dragTempFolderPrefix)\(UUID().uuidString)", isDirectory: true)
        let dest = dir.appendingPathComponent(url.lastPathComponent, isDirectory: false)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: url, to: dest)
            return dest
        } catch {
            Feedback.report("pasted-image drag temp copy failed", error: error)
            try? FileManager.default.removeItem(at: dir)
            return nil
        }
    }

    /// Removes the unique temp folder that contains `tempFileURL` (from `makeDragTempCopy`).
    static func cleanupDragTempCopy(_ tempFileURL: URL) {
        let dir = tempFileURL.deletingLastPathComponent()
        guard dir.lastPathComponent.hasPrefix(dragTempFolderPrefix) else { return }
        try? FileManager.default.removeItem(at: dir)
    }

    /// `@2x` / `@3x` when rounded DPI/72 is at least 2; otherwise empty.
    /// Quick Look keys off that suffix immediately before the extension.
    private static func scaleSuffix(dpi: Double?) -> String {
        guard let dpi, dpi > 0 else { return "" }
        let scale = Int((dpi / pointsPerInch).rounded())
        guard scale >= 2 else { return "" }
        return "@\(scale)x"
    }

    private static func uniqueURL(fileExtension: String, scaleSuffix: String) -> URL {
        let dotted = "\(scaleSuffix).\(fileExtension)"
        let stamp = Self.fileNameDateFormatter.string(from: Date())
        var candidate = directory.appendingPathComponent("Pasted Image \(stamp)\(dotted)", isDirectory: false)
        var suffix = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent(
                "Pasted Image \(stamp) \(suffix)\(dotted)",
                isDirectory: false
            )
            suffix += 1
        }
        return candidate
    }

    /// Lowercase alphanumeric extension; anything else becomes `png`.
    private static func sanitizedExtension(_ raw: String) -> String {
        let ext = raw.lowercased()
        guard !ext.isEmpty, ext.allSatisfy({ $0.isLetter || $0.isNumber }) else {
            return FileExtension.png.rawValue
        }
        return ext
    }

    private static let fileNameDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        // No year — pastes are almost always current; collision suffix if same minute.
        formatter.dateFormat = "MMM d 'at' HH.mm"
        return formatter
    }()
}
