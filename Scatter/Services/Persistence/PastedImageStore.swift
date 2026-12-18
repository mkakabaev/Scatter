import AppKit
import Foundation

/// Bitmap pastes (⌘V) live beside `icons/` as `pasted-images/<name>.png` — owned by Scatter.
enum PastedImageStore {
    private static var directory: URL {
        AppIdentity.applicationSupportDirectory
            .appendingPathComponent("pasted-images", isDirectory: true)
    }

    private static func ensureDirectory() {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// True when `url` is a file under `pasted-images/` (symlink-resolved path prefix).
    static func isManaged(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        let filePath = url.resolvingSymlinksInPath().standardizedFileURL.path
        let dirPath = directory.resolvingSymlinksInPath().standardizedFileURL.path
        guard !dirPath.isEmpty else { return false }
        return filePath == dirPath || filePath.hasPrefix(dirPath + "/")
    }

    /// Write PNG bytes; returns the new file URL or nil on failure.
    static func savePNG(_ data: Data) -> URL? {
        ensureDirectory()
        let url = uniquePNGURL()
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
        let dest = uniquePNGURL()
        do {
            try FileManager.default.copyItem(at: url, to: dest)
            return dest
        } catch {
            Feedback.report("pasted-image duplicate failed", error: error, userCue: true)
            return nil
        }
    }

    /// Folder name prefix under `temporaryDirectory` for external-drag symlinks / copies.
    private static let dragTempFolderPrefix = "scatter-paste-"

    /// At or above this size, external drag prefers a symlink (cheap for large pastes;
    /// Finder resolves it on drop). Smaller files are always copied. Symlink failures
    /// still fall back to copy. A consumer that follows the link and writes can still
    /// mutate the owned App Support file.
    static let dragTempSymlinkMinByteCount: Int64 = 1_048_576

    /// Temp file for external drag under `FileManager.temporaryDirectory` /
    /// `scatter-paste-<uuid>/<filename>.png`. Small files → copy; large → symlink then
    /// copy fallback. Never put the live Application Support path on the pasteboard.
    static func makeDragTempCopy(of url: URL) -> URL? {
        guard isManaged(url), FileManager.default.fileExists(atPath: url.path) else { return nil }
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(dragTempFolderPrefix)\(UUID().uuidString)", isDirectory: true)
        let dest = dir.appendingPathComponent(url.lastPathComponent, isDirectory: false)
        let preferSymlink = (fileByteCount(of: url) ?? 0) >= dragTempSymlinkMinByteCount
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            if preferSymlink {
                do {
                    // Absolute destination so the link works from `/var/.../T/` to App Support.
                    try FileManager.default.createSymbolicLink(
                        at: dest,
                        withDestinationURL: url.resolvingSymlinksInPath().standardizedFileURL
                    )
                    return dest
                } catch {
                    // Permissions / FS limits → full copy.
                }
            }
            try FileManager.default.copyItem(at: url, to: dest)
            return dest
        } catch {
            Feedback.report("pasted-image drag temp link/copy failed", error: error)
            try? FileManager.default.removeItem(at: dir)
            return nil
        }
    }

    /// `nil` when size cannot be read (treat as small → copy).
    private static func fileByteCount(of url: URL) -> Int64? {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
              let size = values.fileSize else { return nil }
        return Int64(size)
    }

    /// Removes the unique temp folder that contains `tempFileURL` (from `makeDragTempCopy`).
    static func cleanupDragTempCopy(_ tempFileURL: URL) {
        let dir = tempFileURL.deletingLastPathComponent()
        guard dir.lastPathComponent.hasPrefix(dragTempFolderPrefix) else { return }
        try? FileManager.default.removeItem(at: dir)
    }

    private static func uniquePNGURL() -> URL {
        let stamp = Self.fileNameDateFormatter.string(from: Date())
        var candidate = directory.appendingPathComponent("Pasted Image \(stamp)\(FileExtension.png.dotted)", isDirectory: false)
        var suffix = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent(
                "Pasted Image \(stamp) \(suffix)\(FileExtension.png.dotted)",
                isDirectory: false
            )
            suffix += 1
        }
        return candidate
    }

    private static let fileNameDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        // No year — pastes are almost always current; collision suffix if same minute.
        formatter.dateFormat = "MMM d 'at' HH.mm"
        return formatter
    }()
}
