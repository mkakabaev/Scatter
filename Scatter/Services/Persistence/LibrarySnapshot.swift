import Foundation
import UniformTypeIdentifiers

/// Zip-based point-in-time copy of Application Support (`state.json` + icon/paste sidecars).
/// File extension `.scatterlib` (zip bytes). Export/restore for the running identity only.
enum LibrarySnapshot {
    static let fileExtension = FileExtension.scatterlib.rawValue
    static let formatVersion = 1

    static var contentType: UTType {
        UTType(filenameExtension: fileExtension) ?? .zip
    }

    struct Manifest: Codable, Equatable {
        var format: Int
        /// `"dev"` or `"prod"` — which identity created the archive (not a hard restore gate).
        var source: String
        var createdAt: String
    }

    enum SnapshotError: Error, LocalizedError, Equatable {
        case missingStateJSON
        case invalidManifest
        case undecodableState
        case noCollections
        case zipFailed(String)
        case stagingFailed
        case rollbackFailed(backupPath: String)
        case unsafeEntry(String)
        case archiveTooLarge

        var errorDescription: String? {
            switch self {
            case .missingStateJSON:
                return "The snapshot has no state.json."
            case .invalidManifest:
                return "The snapshot manifest is missing or unsupported."
            case .undecodableState:
                return "The snapshot’s state.json could not be read."
            case .noCollections:
                return "The snapshot has no collections this version can read."
            case .zipFailed(let detail):
                let trimmed = detail.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? "Could not read or write the snapshot archive." : trimmed
            case .stagingFailed:
                return "Could not replace the on-disk library."
            case .rollbackFailed(let backupPath):
                return "The restore failed and the previous library could not be put back. "
                    + "Its files are kept in \(backupPath)."
            case .unsafeEntry(let name):
                return "The snapshot contains a link or special file (\(name)) and was not restored."
            case .archiveTooLarge:
                return "The snapshot is too large to restore."
            }
        }
    }

    static func isSnapshotURL(_ url: URL) -> Bool {
        url.hasPathExtension(.scatterlib)
    }

    /// Sole dropped/pasted file when it is a `.scatterlib`; otherwise `nil`.
    static func soleSnapshotURL(in contents: PasteboardContents) -> URL? {
        guard contents.items.count == 1,
              let url = contents.items.first?.url,
              url.isFileURL,
              isSnapshotURL(url)
        else { return nil }
        return url
    }

    static func defaultFileName(date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        let stamp = formatter.string(from: date)
        let base = AppIdentity.isDevelopmentBuild ? "Scatter-Dev" : "Scatter"
        return "\(base)-snapshot-\(stamp).\(fileExtension)"
    }

    /// Zip `supportDirectory` into `destination` (must end in `.scatterlib` or will be written as given).
    static func export(from supportDirectory: URL, to destination: URL) throws {
        let fm = FileManager.default
        let staging = try temporaryDirectory(prefix: "scatter-snap-export-")
        defer { try? fm.removeItem(at: staging) }

        let manifest = Manifest(
            format: formatVersion,
            source: AppIdentity.isDevelopmentBuild ? "dev" : "prod",
            createdAt: ISO8601DateFormatter().string(from: Date())
        )
        let manifestData = try JSONEncoder().encode(manifest)
        try manifestData.write(to: staging.appendingPathComponent("manifest.json"), options: [.atomic])

        let stateSrc = supportDirectory.appendingPathComponent("state.json")
        guard fm.fileExists(atPath: stateSrc.path) else {
            throw SnapshotError.missingStateJSON
        }
        try fm.copyItem(at: stateSrc, to: staging.appendingPathComponent("state.json"))

        try copySidecarDirectory(named: "icons", from: supportDirectory, to: staging)
        try copySidecarDirectory(named: "pasted-images", from: supportDirectory, to: staging)

        let zipURL = staging.deletingLastPathComponent()
            .appendingPathComponent("\(UUID().uuidString).\(fileExtension)")
        defer { try? fm.removeItem(at: zipURL) }
        try zipContents(of: staging, to: zipURL)

        guard fm.fileExists(atPath: destination.path) else {
            try fm.copyItem(at: zipURL, to: destination)
            return
        }
        // Replace, not delete-then-copy: a failed write must leave the existing snapshot intact.
        // The replacement has to sit on the destination's volume.
        let replacementDir = try fm.url(
            for: .itemReplacementDirectory,
            in: .userDomainMask,
            appropriateFor: destination,
            create: true
        )
        defer { try? fm.removeItem(at: replacementDir) }
        let staged = replacementDir.appendingPathComponent(destination.lastPathComponent)
        try fm.copyItem(at: zipURL, to: staged)
        _ = try fm.replaceItemAt(destination, withItemAt: staged)
    }

    /// A validated archive unpacked into temp, ready for `install`. Call `discard()` when done.
    struct PreparedRestore: Sendable {
        fileprivate let unpack: URL
        fileprivate let incoming: URL

        func discard() {
            try? FileManager.default.removeItem(at: unpack)
            try? FileManager.default.removeItem(at: incoming)
        }
    }

    /// `prepareRestore` + `install` in one call.
    static func restore(from snapshotURL: URL, into supportDirectory: URL) throws {
        let prepared = try prepareRestore(from: snapshotURL)
        defer { prepared.discard() }
        try install(prepared, into: supportDirectory)
    }

    /// Unzip and validate the archive and stage its files in temp. Never touches the live library,
    /// so it may run off the main thread (the slow part for a large library).
    static func prepareRestore(from snapshotURL: URL) throws -> PreparedRestore {
        let fm = FileManager.default
        let unpack = try temporaryDirectory(prefix: "scatter-snap-unpack-")
        let incoming: URL
        do {
            incoming = try temporaryDirectory(prefix: "scatter-snap-incoming-")
        } catch {
            try? fm.removeItem(at: unpack)
            throw error
        }
        let prepared = PreparedRestore(unpack: unpack, incoming: incoming)
        do {
            try rejectOversizedArchive(snapshotURL)
            try unzip(snapshotURL, to: unpack)
            try rejectUnsafeEntries(in: unpack)
            let root = try resolvedArchiveRoot(in: unpack)
            try validateArchive(at: root)
            try fm.copyItem(
                at: root.appendingPathComponent("state.json"),
                to: incoming.appendingPathComponent("state.json")
            )
            try copySidecarDirectory(named: "icons", from: root, to: incoming)
            try copySidecarDirectory(named: "pasted-images", from: root, to: incoming)
        } catch {
            prepared.discard()
            throw error
        }
        return prepared
    }

    /// Stage-swap `state.json` / `icons` / `pasted-images` under `supportDirectory`.
    /// Leaves `state.json.bak*` untouched. On failure, attempts to leave the previous library intact.
    static func install(_ prepared: PreparedRestore, into supportDirectory: URL) throws {
        let fm = FileManager.default
        let incoming = prepared.incoming
        try fm.createDirectory(at: supportDirectory, withIntermediateDirectories: true)

        // Beside the live files so moves are same-volume renames and a kept backup outlives temp cleanup.
        let backup = supportDirectory
            .appendingPathComponent(".restore-backup-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: backup, withIntermediateDirectories: true)
        var keepBackup = false
        defer {
            if !keepBackup { try? fm.removeItem(at: backup) }
        }

        var movedAside: [String] = []
        var installed: [String] = []
        do {
            try moveAsideLiveLibrary(from: supportDirectory, into: backup, moved: &movedAside)
            try installIncoming(from: incoming, into: supportDirectory, installed: &installed)
        } catch let restoreError {
            do {
                try rollBack(
                    installed: installed,
                    movedAside: movedAside,
                    backup: backup,
                    support: supportDirectory
                )
            } catch {
                keepBackup = true
                throw SnapshotError.rollbackFailed(backupPath: backup.path)
            }
            throw restoreError
        }
    }

    // MARK: - Private

    private static func temporaryDirectory(prefix: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func copySidecarDirectory(
        named name: String,
        from sourceParent: URL,
        to destinationParent: URL
    ) throws {
        let fm = FileManager.default
        let source = sourceParent.appendingPathComponent(name, isDirectory: true)
        guard fm.fileExists(atPath: source.path) else { return }
        let destination = destinationParent.appendingPathComponent(name, isDirectory: true)
        if fm.fileExists(atPath: destination.path) {
            try fm.removeItem(at: destination)
        }
        try fm.copyItem(at: source, to: destination)
    }

    /// Caps applied from the zip listing before unpacking, so a zip bomb never fills the disk.
    static let maxRestoreEntries = 20_000
    static let maxRestoreUncompressedBytes: Int64 = 1_073_741_824

    static func archiveFitsRestoreLimits(
        entryCount: Int,
        uncompressedBytes: Int64,
        maxEntries: Int = maxRestoreEntries,
        maxBytes: Int64 = maxRestoreUncompressedBytes
    ) -> Bool {
        entryCount <= maxEntries && uncompressedBytes <= maxBytes
    }

    /// Read uncompressed sizes from `unzip -l` and refuse archives over the restore caps.
    private static func rejectOversizedArchive(_ archive: URL) throws {
        let listing = try unzipListing(archive)
        guard archiveFitsRestoreLimits(entryCount: listing.entries, uncompressedBytes: listing.bytes) else {
            throw SnapshotError.archiveTooLarge
        }
    }

    static func unzipListing(_ archive: URL) throws -> (entries: Int, bytes: Int64) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-l", archive.path]
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            throw SnapshotError.zipFailed(error.localizedDescription)
        }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0, let text = String(data: data, encoding: .utf8) else {
            throw SnapshotError.zipFailed("Could not list the snapshot archive.")
        }
        var entries = 0
        var bytes: Int64 = 0
        for line in text.split(whereSeparator: \.isNewline) {
            let fields = line.split(whereSeparator: \.isWhitespace)
            // unzip -l rows: Length Date Time Name. Skip the header, separators, and
            // the footer (`N files`), whose second field is not a date.
            guard fields.count >= 4,
                  let size = Int64(fields[0]),
                  fields[1].contains("-") || fields[1].contains("/")
            else { continue }
            entries += 1
            bytes += size
        }
        return (entries, bytes)
    }

    /// `unzip` recreates symlinks that stay inside the archive, and `copyItem` / `moveItem` carry
    /// them into Application Support, where prune and paste recycling would follow them. Only plain
    /// files and folders may come in.
    private static func rejectUnsafeEntries(in unpack: URL) throws {
        let keys: [URLResourceKey] = [.isSymbolicLinkKey, .isRegularFileKey, .isDirectoryKey]
        var enumerationFailed = false
        guard let enumerator = FileManager.default.enumerator(
            at: unpack,
            includingPropertiesForKeys: keys,
            options: [],
            errorHandler: { _, _ in
                enumerationFailed = true
                return false
            }
        ) else {
            throw SnapshotError.stagingFailed
        }
        for case let url as URL in enumerator {
            let values = try url.resourceValues(forKeys: Set(keys))
            let isPlain = values.isSymbolicLink != true
                && (values.isRegularFile == true || values.isDirectory == true)
            guard isPlain else {
                throw SnapshotError.unsafeEntry(url.lastPathComponent)
            }
        }
        if enumerationFailed {
            throw SnapshotError.stagingFailed
        }
    }

    private static func resolvedArchiveRoot(in unpack: URL) throws -> URL {
        let fm = FileManager.default
        let direct = unpack.appendingPathComponent("state.json")
        if fm.fileExists(atPath: direct.path) {
            return unpack
        }
        let children = try fm.contentsOfDirectory(
            at: unpack,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )
        let dirs = children.filter {
            (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        }
        if dirs.count == 1 {
            let nested = dirs[0].appendingPathComponent("state.json")
            if fm.fileExists(atPath: nested.path) {
                return dirs[0]
            }
        }
        throw SnapshotError.missingStateJSON
    }

    private static func validateArchive(at root: URL) throws {
        let fm = FileManager.default
        let stateURL = root.appendingPathComponent("state.json")
        guard fm.fileExists(atPath: stateURL.path) else {
            throw SnapshotError.missingStateJSON
        }
        let data = try Data(contentsOf: stateURL)
        guard let state = try? JSONDecoder().decode(AppState.self, from: data) else {
            throw SnapshotError.undecodableState
        }
        // Lossy decode turns `{}` or all-unreadable collections into an empty layout, which the
        // reload would silently replace with the starter seed after discarding the live library.
        guard !state.collections.isEmpty else {
            throw SnapshotError.noCollections
        }

        let manifestURL = root.appendingPathComponent("manifest.json")
        guard fm.fileExists(atPath: manifestURL.path) else {
            throw SnapshotError.invalidManifest
        }
        let manifestData = try Data(contentsOf: manifestURL)
        guard let manifest = try? JSONDecoder().decode(Manifest.self, from: manifestData),
              manifest.format == formatVersion
        else {
            throw SnapshotError.invalidManifest
        }
    }

    private static let libraryEntryNames = ["state.json", "icons", "pasted-images"]

    private static func moveAsideLiveLibrary(from support: URL, into backup: URL, moved: inout [String]) throws {
        let fm = FileManager.default
        for name in libraryEntryNames {
            let src = support.appendingPathComponent(name)
            guard fm.fileExists(atPath: src.path) else { continue }
            try fm.moveItem(at: src, to: backup.appendingPathComponent(name))
            moved.append(name)
        }
    }

    /// Runs only after every live entry was moved aside, so `support` holds no originals here.
    private static func installIncoming(from incoming: URL, into support: URL, installed: inout [String]) throws {
        let fm = FileManager.default
        for name in libraryEntryNames {
            let src = incoming.appendingPathComponent(name)
            guard fm.fileExists(atPath: src.path) else { continue }
            let dest = support.appendingPathComponent(name)
            if fm.fileExists(atPath: dest.path) {
                try fm.removeItem(at: dest)
            }
            try fm.moveItem(at: src, to: dest)
            installed.append(name)
        }
        guard fm.fileExists(atPath: support.appendingPathComponent("state.json").path) else {
            throw SnapshotError.stagingFailed
        }
    }

    /// Undo a partial restore: drop installed entries, then move the moved-aside originals back.
    /// Entries that were never moved aside are still the originals and stay untouched.
    private static func rollBack(installed: [String], movedAside: [String], backup: URL, support: URL) throws {
        let fm = FileManager.default
        for name in installed {
            let url = support.appendingPathComponent(name)
            if fm.fileExists(atPath: url.path) {
                try fm.removeItem(at: url)
            }
        }
        for name in movedAside {
            try fm.moveItem(at: backup.appendingPathComponent(name), to: support.appendingPathComponent(name))
        }
    }

    private static func zipContents(of directory: URL, to zipURL: URL) throws {
        // Flat archive root (no nested folder): zip from inside `directory`.
        var arguments = ["-r", "-X", "-q", zipURL.path]
        let fm = FileManager.default
        let names = try fm.contentsOfDirectory(atPath: directory.path)
        guard !names.isEmpty else {
            throw SnapshotError.missingStateJSON
        }
        arguments.append(contentsOf: names)
        try run("/usr/bin/zip", arguments: arguments, currentDirectory: directory)
    }

    private static func unzip(_ archive: URL, to directory: URL) throws {
        try run(
            "/usr/bin/unzip",
            arguments: ["-q", "-o", archive.path, "-d", directory.path],
            currentDirectory: nil
        )
    }

    private static func run(
        _ executable: String,
        arguments: [String],
        currentDirectory: URL?
    ) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.currentDirectoryURL = currentDirectory
        let err = Pipe()
        process.standardError = err
        process.standardOutput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            throw SnapshotError.zipFailed(error.localizedDescription)
        }
        // Drain before waiting: a child blocked on a full stderr pipe never exits.
        let errorData = err.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw SnapshotError.zipFailed(String(data: errorData, encoding: .utf8) ?? "")
        }
    }
}
