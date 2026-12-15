import Foundation

enum AppIdentity {
    static let displayName: String = {
        guard let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String, !name.isEmpty
        else { return "Scatter" }
        return name
    }()

    /// Stable product reverse-DNS (not the `.dev` bundle id). Private pasteboard / UTI types use this
    /// so Debug and Install builds share one drag identifier across identities.
    static let productReverseDNS = "com.kakabaev.scatter"

    static var applicationSupportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
                .appendingPathComponent("Library/Application Support", isDirectory: true)

        let folderName = isDevelopmentBuild ? "Scatter Dev" : "Scatter"

        return base.appendingPathComponent(folderName, isDirectory: true)
    }

    /// Xcode builds (`com.kakabaev.scatter.dev`), including Release and Profile.
    static let isDevelopmentBuild = Bundle.main.bundleIdentifier == "com.kakabaev.scatter.dev"
}
