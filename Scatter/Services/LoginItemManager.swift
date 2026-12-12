import Foundation
import ServiceManagement

enum LoginItemManager {
    /// Current ServiceManagement status (read-only — never registers on cold launch).
    static var status: SMAppService.Status {
        SMAppService.mainApp.status
    }

    /// True when the login item is fully enabled (not merely awaiting approval).
    static var isEnabled: Bool {
        status == .enabled
    }

    /// Registered but waiting for the user to allow Scatter in System Settings → Login Items.
    static var requiresApproval: Bool {
        status == .requiresApproval
    }

    /// True when ServiceManagement already has this app (enabled or waiting for Login Items approval).
    private static var isRegistered: Bool {
        switch status {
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
