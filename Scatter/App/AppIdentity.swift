import Foundation

enum AppIdentity {
    /// `CFBundleName` (`PRODUCT_NAME`). Xcode builds are "Scatter Dev"; `scripts/install.sh` ships "Scatter".
    static let displayName: String = {
        guard
            let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String,
            !name.isEmpty
        else { return "Scatter" }
        return name
    }()

    /// Shared library for the installed app and dev builds. Quit one identity before launching the other.
    static let applicationSupportFolderName = "Scatter"

    /// Stable product reverse-DNS (not the `.dev` bundle id). Private pasteboard / UTI types use this
    /// so Debug and Install builds share one identifier — same idea as `applicationSupportFolderName`.
    static let productReverseDNS = "com.kakabaev.scatter"

    /// Private in-app item-drag pasteboard / UTI id (`ItemDragPasteboard`).
    static let internalItemDragTypeIdentifier = "\(productReverseDNS).internal-item"

    /// `~/Library/Application Support/Scatter` without force-unwrapping the system directory lookup.
    static var applicationSupportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
                .appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent(applicationSupportFolderName, isDirectory: true)
    }

    /// Xcode builds (`com.kakabaev.scatter.dev`), including Release and Profile.
    static let isDevelopmentBuild = Bundle.main.bundleIdentifier == "com.kakabaev.scatter.dev"
}
