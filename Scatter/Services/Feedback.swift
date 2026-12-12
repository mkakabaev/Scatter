import AppKit

/// Transient non-blocking failure cues and unexpected-failure reporting.
enum Feedback {
    /// Soft, expected “can’t do that” — beep, no log (empty paste, missing selection, QL unavailable, …).
    static func somethingWentWrong() {
        if Thread.isMainThread {
            NSSound.beep()
        } else {
            DispatchQueue.main.async { NSSound.beep() }
        }
    }

    /// Unexpected failure — always logs; set `userCue` when the user should also hear a beep.
    /// Skip `userCue` when an alert already covers the failure, or when the process is exiting.
    static func report(_ message: String, error: Error? = nil, userCue: Bool = false) {
        if let error {
            NSLog("%@ %@: %@", AppIdentity.displayName, message, String(describing: error))
        } else {
            NSLog("%@ %@", AppIdentity.displayName, message)
        }
        if userCue {
            somethingWentWrong()
        }
    }
}
