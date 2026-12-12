import Foundation
import ServiceManagement

enum LoginItemManager {
    /// Current system registration (read-only — never registers on cold launch).
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    /// True when ServiceManagement already has this app (enabled or waiting for Login Items approval).
    private static var isRegistered: Bool {
        switch SMAppService.mainApp.status {
        case .enabled, .requiresApproval:
            return true
        default:
            return false
        }
    }

    /// Registers the login item when ServiceManagement has no record of this bundle. No-op when already registered.
    @discardableResult
    static func registerIfNeeded() -> Bool {
        if isRegistered { return true }
        return setEnabled(true)
    }

    /// Registers or unregisters the login item. Returns `false` on failure (caller should revert UI preference).
    @discardableResult
    static func setEnabled(_ enabled: Bool) -> Bool {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            return true
        } catch {
            Feedback.report("login item error", error: error, userCue: true)
            return false
        }
    }
}
