import Foundation
import UniformTypeIdentifiers

/// Whether a dropped/pasted/Add… file is worth the Default vs Open With {workspace app} dialog.
///
/// Folders always qualify (call site). Files: extension allowlist → UTI → light content sniff.
/// False negatives are fine (Default still works; context Open With can bind later).
enum EditorOpenableDetector {
    /// Bytes read for the extensionless / unknown-UTI sniff.
    private static let sniffByteCount = 4096

    /// Lowercased path extensions that typically open in a code/text editor.
    /// Keep curated and editor-oriented; do not grow into a general “any document” list.
    private static let textExtensions: Set<String> = [
        // Source
        "c", "cc", "cpp", "cxx", "h", "hh", "hpp", "hxx", "m", "mm",
        "swift", "kt", "kts", "java", "cs", "fs", "fsx", "go", "rs",
        "py", "pyi", "rb", "php", "pl", "pm", "r", "scala", "sc",
        "groovy", "dart", "lua", "zig", "nim", "ex", "exs", "erl", "hrl",
        "clj", "cljs", "cljc", "hs", "lhs", "ml", "mli", "v", "sv",
        // Web / markup
        "html", "htm", "xhtml", "css", "scss", "sass", "less",
        "js", "jsx", "mjs", "cjs", "ts", "tsx", "mts", "cts",
        "vue", "svelte", "astro",
        "md", "mdx", "markdown", "rst", "adoc", "asciidoc",
        "xml", "xsl", "xsd", "svg", "plist",
        // Data / config
        "json", "jsonc", "json5", "jsonl", "yaml", "yml", "toml", "ini", "cfg", "conf",
        "env", "properties", "editorconfig",
        "graphql", "gql", "proto", "sql", "prisma",
        // Shell / scripts
        "sh", "bash", "zsh", "fish", "ps1", "psm1", "bat", "cmd",
        "command", "tool",
        // Text / misc editor
        "txt", "text", "log", "csv", "tsv", "rtf",
        "gitignore", "gitattributes", "gitmodules",
        "dockerfile", "containerfile",
        "makefile", "cmake", "gradle", "sbt",
        "ipynb",
        // Lock / package manifests often edited
        "lock", "npmrc", "nvmrc", "eslintrc", "prettierrc", "babelrc",
    ]

    /// Extensionless basenames (lowercased) treated as editor-openable.
    private static let textBasenames: Set<String> = [
        "dockerfile", "containerfile", "makefile", "gnumakefile",
        "jenkinsfile", "vagrantfile", "gemfile", "rakefile", "podfile",
        "procfile", "brewfile", "justfile",
        ".gitignore", ".gitattributes", ".gitmodules",
        ".editorconfig", ".env", ".npmrc", ".nvmrc",
        ".eslintrc", ".prettierrc", ".babelrc",
    ]

    /// UTIs that imply a text/source document worth the workspace Open With prompt.
    private static let textConformingTypes: [UTType] = [
        .plainText,
        .utf8PlainText,
        .utf16PlainText,
        .text,
        .sourceCode,
        .script,
        .shellScript,
        .json,
        .xml,
        .yaml,
        .propertyList,
        .html,
        .commaSeparatedText,
        .tabSeparatedText,
        .log,
    ]

    /// `true` when `item` should join `openChoiceIDs` (caller still gates workspace handler /
    /// `offersOpenWithOnDrop` / non-`*.code-workspace`). Folders always; files via heuristics.
    static func shouldOfferWorkspaceOpenWith(for item: LauncherItem) -> Bool {
        switch item.kind {
        case .folder:
            return true
        case .file:
            guard let url = ItemURLResolver.resolve(item) else {
                // Unresolved path: keep prior prompt behavior for files that still got this far.
                return looksEditorOpenableByName(item.displayName)
            }
            return looksEditorOpenable(at: url)
        case .app, .url:
            return false
        }
    }

    private static func looksEditorOpenable(at url: URL) -> Bool {
        let name = url.lastPathComponent
        if looksEditorOpenableByName(name) {
            return true
        }
        if let type = contentType(of: url), conformsToTextFamily(type) {
            return true
        }
        // Extension already decided “no” only when it was non-empty and not allowlisted.
        // Sniff when extensionless or basename-only unknown (extension empty).
        let ext = (name as NSString).pathExtension.lowercased()
        if !ext.isEmpty {
            return false
        }
        return looksLikeTextContent(at: url)
    }

    // MARK: - Name / extension

    private static func looksEditorOpenableByName(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let lower = trimmed.lowercased()
        if textBasenames.contains(lower) {
            return true
        }
        let ext = (trimmed as NSString).pathExtension.lowercased()
        if !ext.isEmpty, textExtensions.contains(ext) {
            return true
        }
        // "Makefile" / "Dockerfile" with no extension already covered by basenames.
        return false
    }

    // MARK: - UTI

    private static func contentType(of url: URL) -> UTType? {
        let values = try? url.resourceValues(forKeys: [.contentTypeKey])
        return values?.contentType
    }

    private static func conformsToTextFamily(_ type: UTType) -> Bool {
        for candidate in textConformingTypes {
            if type.conforms(to: candidate) {
                return true
            }
        }
        // Some dynamic UTIs only advertise public.data + a text-ish tag.
        if type.conforms(to: .content),
           let mime = type.preferredMIMEType,
           mime.hasPrefix("text/") {
            return true
        }
        return false
    }

    // MARK: - Content sniff

    /// Extensionless files only: reject NUL; accept valid UTF-8 / UTF-16-ish printable ratio.
    private static func looksLikeTextContent(at url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let data: Data
        do {
            if let chunk = try handle.read(upToCount: sniffByteCount) {
                data = chunk
            } else {
                // Empty file — treat as text (harmless prompt).
                return true
            }
        } catch {
            return false
        }
        if data.isEmpty { return true }
        if data.contains(0) { return false }

        if String(data: data, encoding: .utf8) != nil {
            return true
        }
        // High ratio of printable ASCII / common whitespace → likely text in another encoding.
        var printable = 0
        for byte in data {
            switch byte {
            case 9, 10, 13: printable += 1
            case 32...126: printable += 1
            default: break
            }
        }
        return Double(printable) / Double(data.count) >= 0.85
    }
}
