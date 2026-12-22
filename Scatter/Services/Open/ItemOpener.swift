import AppKit
import Darwin

/// Resolves, validates, and hands items to Launch Services / Finder. Store-free: callers apply
/// bookmark refreshes, the external-launch gate, window hiding, and alerts (`LauncherOpen`).
enum ItemOpener {
    struct Failure: Error, Equatable {
        let message: String
        var recoveryCommand: String? = nil
        /// Set when the item's own target is trashed / missing (alert offers Show in Trash / Locate… / Remove).
        var unavailableTarget: UnavailableTarget? = nil
    }

    enum UnavailableTarget: Equatable {
        case trashed(URL)
        case missing
    }

    typealias LaunchResult = Result<Void, Failure>

    /// Validated open; nothing has been handed to Launch Services yet.
    struct OpenPlan {
        let url: URL
        let isApp: Bool
        let openWithURL: URL?
        let refreshedItemBookmark: Data?
        let refreshedOpenWithBookmark: Data?
        let configuration: NSWorkspace.OpenConfiguration
        let injectsTimeZone: Bool
    }

    /// Validated reveal; Finder has not been asked yet.
    struct RevealPlan {
        let url: URL
        let refreshedItemBookmark: Data?
    }

    static let unresolvedLocationMessage = "The item’s location could not be resolved."

    /// Launch only — never modifies, updates, or deletes the target app/file/folder.
    /// `applicationURL` is a one-shot Open With; `nil` uses the saved Open With or the system default.
    static func prepareOpen(
        _ item: LauncherItem,
        withApplicationAt applicationURL: URL?,
        settings: AppState.Settings
    ) -> Result<OpenPlan, Failure> {
        guard let target = ItemURLResolver.resolveDetailed(item) else {
            return .failure(Failure(
                message: unresolvedLocationMessage,
                unavailableTarget: item.kind == .url ? nil : .missing
            ))
        }
        let url = target.url

        // Missing targets / Open With apps: do not call NSWorkspace — Launch Services often returns
        // a misleading error (blames the wrong side) and may also surface a Finder alert.
        if item.kind != .url, !FileManager.default.fileExists(atPath: url.path) {
            return .failure(Failure(message: item.kind.missingTargetMessage, unavailableTarget: .missing))
        }
        if item.kind != .url, ItemURLResolver.isInTrash(url) {
            return .failure(Failure(message: item.kind.trashedTargetMessage, unavailableTarget: .trashed(url)))
        }

        // Apps never use Open With — ignore any explicit helper URL.
        let wantsOpenWith = item.supportsOpenWith && (applicationURL != nil || item.hasOpenWith)
        let resolvedOpenWith: OpenWithResolver.Resolved?
        if !item.supportsOpenWith {
            resolvedOpenWith = nil
        } else if let applicationURL {
            resolvedOpenWith = OpenWithResolver.resolve(applicationAt: applicationURL)
        } else {
            resolvedOpenWith = OpenWithResolver.resolve(for: item)
        }
        if wantsOpenWith, resolvedOpenWith == nil {
            return .failure(Failure(message: missingOpenWithMessage(applicationURL: applicationURL)))
        }

        return .success(OpenPlan(
            url: url,
            isApp: item.kind == .app,
            openWithURL: resolvedOpenWith?.url,
            refreshedItemBookmark: target.refreshedBookmarkData,
            refreshedOpenWithBookmark: resolvedOpenWith?.refreshedBookmarkData,
            configuration: openConfiguration(item: item, settings: settings),
            injectsTimeZone: item.applyTimeZone
                && !launchEnvironment(timeZoneIdentifier: settings.timeZoneIdentifier).isEmpty
        ))
    }

    /// `completion` runs once on the main actor: success when LS / `open` accepted the launch.
    @MainActor
    static func launch(_ plan: OpenPlan, completion: @escaping @MainActor @Sendable (LaunchResult) -> Void) {
        let finish: @Sendable (LaunchResult) -> Void = { result in
            Task { @MainActor in completion(result) }
        }
        if let openWithURL = plan.openWithURL {
            NSWorkspace.shared.open([plan.url], withApplicationAt: openWithURL, configuration: plan.configuration) { _, error in
                finish(launchResult(error))
            }
        } else if plan.isApp {
            launchApp(
                at: plan.url,
                configuration: plan.configuration,
                injectsTimeZone: plan.injectsTimeZone,
                finish: finish
            )
        } else {
            NSWorkspace.shared.open(plan.url, configuration: plan.configuration) { _, error in
                finish(launchResult(error))
            }
        }
    }

    private static func launchResult(_ error: Error?) -> LaunchResult {
        if let error { return .failure(Failure(message: error.localizedDescription)) }
        return .success(())
    }

    /// Apps without TZ use `/usr/bin/open` (Finder’s launcher). TZ needs `OpenConfiguration.environment`, so that path stays on NSWorkspace.
    private static func launchApp(
        at url: URL,
        configuration: NSWorkspace.OpenConfiguration,
        injectsTimeZone: Bool,
        finish: @escaping @Sendable (LaunchResult) -> Void
    ) {
        if injectsTimeZone {
            NSWorkspace.shared.open(url, configuration: configuration) { app, error in
                if let error {
                    finish(.failure(appLaunchFailure(bundleURL: url, fallbackMessage: error.localizedDescription)))
                    return
                }
                finishAcceptedAppLaunch(bundleURL: url, launched: app, finish: finish)
            }
            return
        }

        openAppViaOpenCommand(url: url, finish: finish)
    }

    /// Spawn `/usr/bin/open` so the target is not launched as a subordinate of our LSUIElement process.
    private static func openAppViaOpenCommand(url: URL, finish: @escaping @Sendable (LaunchResult) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            process.arguments = [url.path]
            do {
                try process.run()
                process.waitUntilExit()
                if process.terminationStatus != 0 {
                    finish(.failure(appLaunchFailure(
                        bundleURL: url,
                        fallbackMessage: "“open” failed with status \(process.terminationStatus)."
                    )))
                    return
                }
                finishAcceptedAppLaunch(bundleURL: url, launched: nil, finish: finish)
            } catch {
                finish(.failure(appLaunchFailure(bundleURL: url, fallbackMessage: error.localizedDescription)))
            }
        }
    }

    /// Launch Services / `open` accepted the launch. That is success, the same as Finder: applets and
    /// launcher stubs exit at once by design, and an app may already be running from another path.
    /// Only a bundle still under an unapproved quarantine gets the stay-alive check, because
    /// Gatekeeper can accept that launch and then kill the process.
    private static func finishAcceptedAppLaunch(
        bundleURL: URL,
        launched: NSRunningApplication?,
        finish: @escaping @Sendable (LaunchResult) -> Void
    ) {
        guard hasUnapprovedQuarantine(at: bundleURL) else {
            finish(.success(()))
            return
        }
        confirmAppStillRunning(bundleURL: bundleURL, launched: launched, finish: finish)
    }

    /// How long to wait for a cold-start app to appear in `NSRunningApplication`.
    private static let appLaunchAppearBudget: TimeInterval = 3.0
    /// After first sighting, re-check so bounce-then-die (Gatekeeper) still fails.
    private static let appLaunchStabilityDelay: TimeInterval = 0.75
    private static let appLaunchPollInterval: TimeInterval = 0.2

    /// A quarantined launch often completes with `error == nil` before Gatekeeper kills the process.
    /// Poll until the app appears (slow cold starts) then confirm it stays up briefly.
    private static func confirmAppStillRunning(
        bundleURL: URL,
        launched: NSRunningApplication?,
        finish: @escaping @Sendable (LaunchResult) -> Void
    ) {
        let started = Date()
        @Sendable func isRunning() -> Bool {
            if let launched, !launched.isTerminated { return true }
            // Exact bundle path — not bundle ID — so another already-running copy does not
            // mask a quarantined launch that died.
            return isApplicationRunning(at: bundleURL)
        }

        @Sendable func finishSuccess() {
            finish(.success(()))
        }

        @Sendable func finishFailure() {
            finish(.failure(appLaunchFailure(
                bundleURL: bundleURL,
                fallbackMessage: "The application quit immediately after launching."
            )))
        }

        @Sendable func scheduleStabilityCheck() {
            DispatchQueue.main.asyncAfter(deadline: .now() + appLaunchStabilityDelay) {
                if isRunning() {
                    finishSuccess()
                } else {
                    finishFailure()
                }
            }
        }

        @Sendable func pollForAppearance() {
            DispatchQueue.main.asyncAfter(deadline: .now() + appLaunchPollInterval) {
                if isRunning() {
                    scheduleStabilityCheck()
                } else if Date().timeIntervalSince(started) >= appLaunchAppearBudget {
                    finishFailure()
                } else {
                    pollForAppearance()
                }
            }
        }

        if isRunning() {
            scheduleStabilityCheck()
        } else {
            pollForAppearance()
        }
    }

    private static func appLaunchFailure(bundleURL: URL, fallbackMessage: String) -> Failure {
        guard hasUnapprovedQuarantine(at: bundleURL) else {
            return Failure(message: fallbackMessage)
        }
        // Quarantine often lives on Contents/MacOS/executable, not the .app root — clear recursively.
        let clearCommand = "xattr -cr \(shellSingleQuoted(bundleURL.path))"
        return Failure(
            message: """
            \(fallbackMessage)

            A quarantine flag that macOS has not approved (\(quarantineAttributeName)) was found inside the app bundle (not only on the .app icon).

            Clear it recursively in Terminal (\(AppIdentity.displayName) will not modify other apps), then try again:

            \(clearCommand)
            """,
            recoveryCommand: clearCommand
        )
    }

    /// The only attribute treated as launch-blocking. `com.apple.provenance` and an approved
    /// quarantine sit on apps that launch normally, so neither is blamed for a failure.
    private static let quarantineAttributeName = "com.apple.quarantine"
    /// Bit in the leading hex flags of the quarantine value, set once Gatekeeper has approved the app.
    private static let quarantineApprovedFlag: UInt32 = 0x0040

    /// Check the bundle root and common nested paths — Finder may clear only the root flag.
    /// A flags field that does not parse counts as unapproved.
    private static func hasUnapprovedQuarantine(at url: URL) -> Bool {
        var candidates = [
            url,
            url.appendingPathComponent("Contents", isDirectory: true),
            url.appendingPathComponent("Contents/MacOS", isDirectory: true),
        ]
        if let executable = Bundle(url: url)?.executableURL {
            candidates.append(executable)
        }
        return candidates.contains { candidate in
            guard let value = extendedAttributeValue(named: quarantineAttributeName, at: candidate) else {
                return false
            }
            // Value is `flags;timestamp;agent;uuid` with `flags` in hex.
            let flagsField = value.split(separator: ";", omittingEmptySubsequences: false).first ?? ""
            guard let flags = UInt32(flagsField, radix: 16) else { return true }
            return flags & quarantineApprovedFlag == 0
        }
    }

    /// `nil` when the attribute is absent or unreadable.
    private static func extendedAttributeValue(named name: String, at url: URL) -> String? {
        url.withUnsafeFileSystemRepresentation { path in
            guard let path else { return nil }
            let size = getxattr(path, name, nil, 0, 0, 0)
            guard size > 0 else { return nil }
            var buffer = [UInt8](repeating: 0, count: size)
            let read = getxattr(path, name, &buffer, buffer.count, 0, 0)
            guard read > 0 else { return nil }
            return String(decoding: buffer[..<read], as: UTF8.self)
        }
    }

    private static func shellSingleQuoted(_ string: String) -> String {
        "'\(string.replacingOccurrences(of: "'", with: "'\\''"))'"
    }

    private static func isApplicationRunning(at bundleURL: URL) -> Bool {
        // Compare paths, not URL equality: `file:///…/App.app` vs `…/App.app/` (directory
        // trailing slash) are unequal as URLs. Symlink/alias apps like Safari are stored
        // without the slash, while `NSRunningApplication.bundleURL` includes it.
        let target = bundleURL.resolvingSymlinksInPath().standardizedFileURL.path
        return NSWorkspace.shared.runningApplications.contains { app in
            guard let running = app.bundleURL?.resolvingSymlinksInPath().standardizedFileURL.path else {
                return false
            }
            return running == target
        }
    }

    /// Time zone env for a new app instance. Empty when the preference is system / unset / unknown.
    /// Sets `TZ` for the main process (CF / `tzset`) and `__XPC_TZ` so XPC services (e.g. WebKit)
    /// inherit `TZ` after libxpc strips the `__XPC_` prefix.
    static func launchEnvironment(timeZoneIdentifier: String?) -> [String: String] {
        guard let timeZoneIdentifier, TimeZone(identifier: timeZoneIdentifier) != nil else { return [:] }
        return [
            "TZ": timeZoneIdentifier,
            "__XPC_TZ": timeZoneIdentifier,
        ]
    }

    static func missingOpenWithMessage(applicationURL: URL?) -> String {
        // One-shot path may be missing on disk but the path still yields a label.
        if let applicationURL {
            return "“\(FileDisplayName.of(applicationURL))” could not be found."
        }
        return "The Open With application could not be found."
    }

    static func openConfiguration(item: LauncherItem, settings: AppState.Settings) -> NSWorkspace.OpenConfiguration {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        // Allow Gatekeeper / consent UI when needed (Finder shows these; silent openApplication often will not).
        configuration.promptsUserIfNeeded = true
        guard item.applyTimeZone else { return configuration }
        let tz = launchEnvironment(timeZoneIdentifier: settings.timeZoneIdentifier)
        guard !tz.isEmpty else { return configuration }
        // `OpenConfiguration.environment` replaces inheritance when non-nil — merge onto the
        // current process environment so PATH/HOME/etc. survive, then overlay TZ / __XPC_TZ.
        var environment = inheritableEnvironment(ProcessInfo.processInfo.environment)
        for (key, value) in tz {
            environment[key] = value
        }
        configuration.environment = environment
        return configuration
    }

    /// Scatter's own environment minus keys that describe Scatter's process rather than the user's
    /// session: its bundle / launchd identity, and Xcode's dylib injection (`DYLD_*`, also XPC-forwarded).
    static func inheritableEnvironment(_ environment: [String: String]) -> [String: String] {
        environment.filter { key, _ in
            key != "__CFBundleIdentifier"
                && key != "XPC_SERVICE_NAME"
                && !key.hasPrefix("DYLD_")
                && !key.hasPrefix("__XPC_DYLD_")
        }
    }

    /// `nil` for URL items (nothing on disk to reveal).
    static func prepareReveal(_ item: LauncherItem) -> Result<RevealPlan, Failure>? {
        guard item.kind != .url else { return nil }
        guard let target = ItemURLResolver.resolveDetailed(item) else {
            return .failure(Failure(message: unresolvedLocationMessage, unavailableTarget: .missing))
        }
        guard FileManager.default.fileExists(atPath: target.url.path) else {
            return .failure(Failure(message: item.kind.missingTargetMessage, unavailableTarget: .missing))
        }
        return .success(RevealPlan(url: target.url, refreshedItemBookmark: target.refreshedBookmarkData))
    }

    @MainActor
    static func reveal(_ plan: RevealPlan) {
        NSWorkspace.shared.activateFileViewerSelecting([plan.url])
    }
}
