import Foundation

/// Bitmap pastes (⌘V) live beside `icons/` as `pasted-images/<name>.png` — owned by Scatter.
enum PastedImageStore {
    static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent(AppIdentity.applicationSupportFolderName, isDirectory: true)
            .appendingPathComponent("pasted-images", isDirectory: true)
    }

    static func ensureDirectory() {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// True when `url` is a file under `pasted-images/` (standardized path prefix).
    static func isManaged(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        let filePath = url.standardizedFileURL.path
        let dirPath = directory.standardizedFileURL.path
        guard !dirPath.isEmpty else { return false }
        return filePath.hasPrefix(dirPath + "/")
    }

    /// Write PNG bytes; returns the new file URL or nil on failure.
    static func savePNG(_ data: Data) -> URL? {
        ensureDirectory()
        let url = uniquePNGURL()
        do {
            try data.write(to: url, options: [.atomic])
            return url
        } catch {
            NSLog("\(AppIdentity.displayName) pasted-image save failed: \(error)")
            return nil
        }
    }

    /// Delete the file when it lives under `pasted-images/`.
    static func removeIfManaged(_ url: URL) {
        guard isManaged(url) else { return }
        try? FileManager.default.removeItem(at: url)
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
            NSLog("\(AppIdentity.displayName) pasted-image duplicate failed: \(error)")
            return nil
        }
    }

    private static func uniquePNGURL() -> URL {
        let stamp = Self.fileNameDateFormatter.string(from: Date())
        var candidate = directory.appendingPathComponent("Pasted Image \(stamp).png", isDirectory: false)
        var suffix = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent(
                "Pasted Image \(stamp) \(suffix).png",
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
