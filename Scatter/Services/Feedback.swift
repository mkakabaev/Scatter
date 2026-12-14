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

    /// Dock “drag to trash” cue when an external item drag ends with `.delete`.
    /// Dock often stays silent for third-party sources; play Finder’s system AIF ourselves.
    static func draggedToTrash() {
        playOnMain {
            guard uiSoundEffectsEnabled else { return }
            guard let sound = NSSound(contentsOf: trashDragSoundURL, byReference: true) else { return }
            retainedSound = sound
            sound.play()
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

    // MARK: - Private

    /// Retained while playing — `NSSound` stops if released mid-play.
    /// Touched only from `playOnMain` (main-queue serialized).
    nonisolated(unsafe) private static var retainedSound: NSSound?

    private static let trashDragSoundURL = URL(
        fileURLWithPath:
            "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/dock/drag to trash.aif"
    )

    /// Matches System Settings → Sound → “Play user interface sound effects” (default on).
    private static var uiSoundEffectsEnabled: Bool {
        let global = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)
        if let value = global?["com.apple.sound.uiaudio.enabled"] as? Bool {
            return value
        }
        return true
    }

    private static func playOnMain(_ body: @escaping @Sendable () -> Void) {
        if Thread.isMainThread {
            body()
        } else {
            DispatchQueue.main.async(execute: body)
        }
    }
}
