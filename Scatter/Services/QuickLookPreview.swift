import AppKit
import QuickLookUI

/// Shared Quick Look panel for canvas Space preview (Finder-style timing).
/// Kept off `@MainActor` so QL protocol conformances stay nonisolated; AppKit invokes
/// this type on the main thread, so panel access uses `MainActor.assumeIsolated`.
final class QuickLookPreview: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate, @unchecked Sendable {
    static let shared = QuickLookPreview()

    /// After Space keyDown shows the panel, release within this window → sticky; hold past it → dismiss on keyUp.
    /// Finder’s threshold is undocumented; 0.5s matches prior Scatter timing.
    private static let stickyCommitWindow: TimeInterval = 0.5

    private enum Presentation {
        case none
        /// Panel visible (non-key) right after Space keyDown. Release now → sticky.
        case peekingCommit
        /// Panel visible (non-key). Held past commit window; dismiss on keyUp.
        case peekingUntilUp
        /// Kept after a qualifying release. Panel is key once settled.
        case sticky
    }

    private var fileURL: URL?
    /// Optional teardown for the current preview file (e.g. temp `.webloc` folder).
    private var sessionCleanup: (() -> Void)?
    private var presentation: Presentation = .none
    private var commitWorkItem: DispatchWorkItem?
    private var ignoreSpaceInPanel = false
    /// `orderOut` fades: the panel stays `isVisible` until QL's own completion releases its controller
    /// and orders it out. That completion would take down a session opened meanwhile, so a new session
    /// waits for it (`presentAfterFadeOut`). Cleared by the next presentation.
    private var isFadingOut = false
    private var fadeOutWait: DispatchWorkItem?
    private static let fadeOutPollInterval: TimeInterval = 0.02
    /// Present anyway past this, in case QL never finishes the fade.
    private static let fadeOutTimeout: TimeInterval = 1

    /// Restores launcher key after the panel closes (set by `AppDelegate`).
    var onSessionEnd: (() -> Void)?

    var isVisible: Bool {
        MainActor.assumeIsolated {
            QLPreviewPanel.shared()?.isVisible == true
        }
    }

    var isSessionActive: Bool { presentation != .none }

    /// True from Space keyDown until keyUp for this press (peeking).
    var isAwaitingSpaceKeyUp: Bool {
        switch presentation {
        case .peekingCommit, .peekingUntilUp: return true
        case .none, .sticky: return false
        }
    }

    var isSticky: Bool { presentation == .sticky }

    /// Space keyDown: show non-key peek immediately and start the sticky-commit timer.
    /// Pass `cleanup` when the preview file is owned (e.g. temp `.webloc`); runs on session end.
    func beginSpacePress(fileURL url: URL, cleanup: (() -> Void)? = nil) {
        cancelTimers()
        replacePreviewFile(url, cleanup: cleanup)
        presentation = .peekingCommit
        ignoreSpaceInPanel = true
        orderFrontIfNeeded(makeKey: false)

        let commit = DispatchWorkItem { [weak self] in
            guard let self, self.presentation == .peekingCommit else { return }
            self.presentation = .peekingUntilUp
        }
        commitWorkItem = commit
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.stickyCommitWindow, execute: commit)
    }

    /// Swap the previewed file while the session stays in its current peek / sticky state.
    /// Pass `cleanup` when the preview file is owned (e.g. temp `.webloc`); runs on the next swap or session end.
    func reloadVisiblePreview(fileURL url: URL, cleanup: (() -> Void)? = nil) {
        guard isSessionActive else {
            cleanup?()
            return
        }
        replacePreviewFile(url, cleanup: cleanup)
        let reloaded = MainActor.assumeIsolated { () -> Bool in
            guard !isFadingOut, let panel = QLPreviewPanel.shared(), panel.isVisible else { return false }
            panel.reloadData()
            return true
        }
        if !reloaded {
            orderFrontIfNeeded(makeKey: presentation == .sticky)
        }
    }

    /// Context menu: sticky panel immediately (no Space hold timing). Reloads if already sticky.
    /// Pass `cleanup` when the preview file is owned (e.g. temp `.webloc`); runs on session end.
    func showSticky(fileURL url: URL, cleanup: (() -> Void)? = nil) {
        cancelTimers()
        replacePreviewFile(url, cleanup: cleanup)
        ignoreSpaceInPanel = false
        if presentation == .sticky {
            let reloaded = MainActor.assumeIsolated { () -> Bool in
                guard !isFadingOut, let panel = QLPreviewPanel.shared(), panel.isVisible else { return false }
                panel.reloadData()
                return true
            }
            if reloaded { return }
        }
        commitSticky()
    }

    /// Space keyUp: release within commit window → sticky; late release → close.
    func handleSpaceKeyUp() {
        cancelTimers()
        switch presentation {
        case .peekingCommit:
            commitSticky()
        case .peekingUntilUp:
            close()
        case .sticky, .none:
            break
        }
    }

    func close() {
        cancelTimers()
        let orderedOut = MainActor.assumeIsolated { () -> Bool in
            guard let panel = QLPreviewPanel.shared(), panel.isVisible else { return false }
            // Already on its way out — a second `orderOut` would only restart the fade.
            if !isFadingOut {
                isFadingOut = true
                panel.orderOut(nil)
            }
            return true
        }
        if isSessionActive {
            endSession(notify: true)
        } else if !orderedOut {
            endSession(notify: false)
        }
    }

    // MARK: - Sticky

    private func commitSticky() {
        presentation = .sticky
        ignoreSpaceInPanel = true
        orderFrontIfNeeded(makeKey: false)
        // Become key only after Space keyUp has drained — deferred makeKey avoids AppDelegate
        // raise paths fighting the press while `isSessionActive`.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.presentation == .sticky else { return }
            self.orderFrontIfNeeded(makeKey: true)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.presentation == .sticky else { return }
                self.ignoreSpaceInPanel = false
            }
        }
    }

    private func cancelTimers() {
        commitWorkItem?.cancel()
        commitWorkItem = nil
    }

    /// Shows the current session once the previous panel's fade-out is over.
    private func presentAfterFadeOut(deadline: Date) {
        fadeOutWait?.cancel()
        let wait = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.fadeOutWait = nil
            guard self.isSessionActive else { return }
            if self.isVisible, Date() < deadline {
                self.presentAfterFadeOut(deadline: deadline)
                return
            }
            self.isFadingOut = false
            self.orderFrontIfNeeded(makeKey: self.presentation == .sticky)
        }
        fadeOutWait = wait
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.fadeOutPollInterval, execute: wait)
    }

    private func replacePreviewFile(_ url: URL, cleanup: (() -> Void)?) {
        runSessionCleanup()
        fileURL = url
        sessionCleanup = cleanup
    }

    private func runSessionCleanup() {
        let cleanup = sessionCleanup
        sessionCleanup = nil
        cleanup?()
    }

    private func orderFrontIfNeeded(makeKey: Bool) {
        guard presentation == .peekingCommit
            || presentation == .peekingUntilUp
            || presentation == .sticky
        else { return }
        if isFadingOut {
            if isVisible {
                if fadeOutWait == nil {
                    presentAfterFadeOut(deadline: Date().addingTimeInterval(Self.fadeOutTimeout))
                }
                return
            }
            isFadingOut = false
        }
        let presented = MainActor.assumeIsolated { () -> Bool in
            guard let panel = QLPreviewPanel.shared() else { return false }
            panel.dataSource = self
            panel.delegate = self
            panel.currentPreviewItemIndex = 0

            if makeKey {
                // Sticky mode should behave like a real Quick Look panel: activate first so
                // Escape and other keys route to the panel rather than the nonactivating launcher.
                NSApp.activate(ignoringOtherApps: true)
                panel.makeKeyAndOrderFront(nil)
                panel.orderFrontRegardless()
                return true
            }
            if panel.isVisible {
                panel.reloadData()
            } else {
                panel.orderFront(nil)
            }
            panel.orderFrontRegardless()
            return true
        }
        guard presented else {
            endSession(notify: false)
            Feedback.somethingWentWrong()
            return
        }
    }

    // MARK: - Called from `LauncherWindow` responder-chain hooks

    func attach(to panel: QLPreviewPanel) {
        MainActor.assumeIsolated {
            panel.dataSource = self
            panel.delegate = self
            panel.currentPreviewItemIndex = 0
        }
    }

    func detach(from panel: QLPreviewPanel) {
        MainActor.assumeIsolated {
            panel.dataSource = nil
            panel.delegate = nil
        }
        // The previous session's fade finishing — not the end of the one waiting to be shown.
        if isFadingOut, isSessionActive { return }
        let shouldNotify = isSessionActive
        endSession(notify: shouldNotify)
    }

    private func endSession(notify: Bool) {
        cancelTimers()
        fadeOutWait?.cancel()
        fadeOutWait = nil
        fileURL = nil
        runSessionCleanup()
        ignoreSpaceInPanel = false
        guard presentation != .none else { return }
        presentation = .none
        if notify {
            onSessionEnd?()
        }
    }

    // MARK: - QLPreviewPanelDataSource

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        fileURL == nil ? 0 : 1
    }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        fileURL as NSURL?
    }

    // MARK: - QLPreviewPanelDelegate

    func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        guard event.keyCode == KeyCode.space.rawValue else { return false }
        // Peek arm / deferred makeKey: swallow so QL does not fight the press.
        if ignoreSpaceInPanel { return true }
        // Sticky close is owned by `AppStore.handleSpacePreviewKeyDown` (local key monitor).
        // Consume here so QL does not also toggle/dismiss on the same Space.
        if presentation == .sticky, event.type == .keyDown {
            return true
        }
        return false
    }
}
