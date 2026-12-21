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
        let base = testApplicationSupportBase
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
                .appendingPathComponent("Library/Application Support", isDirectory: true)

        let folderName = isDevelopmentBuild ? "Scatter Dev" : "Scatter"

        return base.appendingPathComponent(folderName, isDirectory: true)
    }

    /// Unit tests run inside the dev app (test host), which bootstraps its library before any test
    /// starts. Give that process a throwaway `…/Application Support` so neither the host launch nor
    /// the tests read, prune, or write the real `Scatter Dev` library.
    private static let testApplicationSupportBase: URL? = {
        let environment = ProcessInfo.processInfo.environment
        guard environment["XCTestConfigurationFilePath"] != nil
            || environment["XCTestBundlePath"] != nil
            || environment["XCTestSessionIdentifier"] != nil else { return nil }
        return FileManager.default.temporaryDirectory
            .appendingPathComponent("scatter-tests-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
            .appendingPathComponent("Application Support", isDirectory: true)
    }()

    /// Xcode builds (`com.kakabaev.scatter.dev`), including Release and Profile.
    static let isDevelopmentBuild = Bundle.main.bundleIdentifier == "com.kakabaev.scatter.dev"
}
