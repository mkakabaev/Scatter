import AppKit

/// Transient non-blocking failure cue (empty paste, missing selection, QL unavailable, …).
enum Feedback {
    static func somethingWentWrong() {
        NSSound.beep()
    }
}
