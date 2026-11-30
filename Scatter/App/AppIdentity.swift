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

    /// Xcode builds (`com.kakabaev.scatter.dev`), including Release and Profile.
    static let isDevelopmentBuild = Bundle.main.bundleIdentifier == "com.kakabaev.scatter.dev"
}
