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

    /// Application Support folder: installed app → `Scatter`; Xcode/dev → `Scatter Dev`.
    /// Separate libraries so Dev and Install can run side by side (no shared `state.json`).
    private static var applicationSupportFolderName: String {
        isDevelopmentBuild ? "Scatter Dev" : "Scatter"
    }

    /// Stable product reverse-DNS (not the `.dev` bundle id). Private pasteboard / UTI types use this
    /// so Debug and Install builds share one drag identifier across identities.
    private static let productReverseDNS = "com.kakabaev.scatter"

    /// Private in-app item-drag pasteboard / UTI id (`ItemDragPasteboard`).
    static let internalItemDragTypeIdentifier = "\(productReverseDNS).internal-item"

    /// `~/Library/Application Support/<applicationSupportFolderName>` without force-unwrapping
    /// the system directory lookup.
    static var applicationSupportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
                .appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent(applicationSupportFolderName, isDirectory: true)
    }

    /// Xcode builds (`com.kakabaev.scatter.dev`), including Release and Profile.
    static let isDevelopmentBuild = Bundle.main.bundleIdentifier == "com.kakabaev.scatter.dev"
}
