import AppKit
import QuickLookUI

/// Shared Quick Look panel for canvas Space preview (Finder-style timing).
/// AppKit drives the panel on the main thread; keep this off `@MainActor` so QL protocol
/// conformances stay compatible with Swift’s isolation checking.
final class QuickLookPreview: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    static let shared = QuickLookPreview()

    /// Delay after Space keyDown before the panel appears (no show on the initial press).
    static let holdThreshold: TimeInterval = 0.5
    /// After the panel appears, release within this window → sticky; hold past it → dismiss on keyUp.
    static let stickyCommitWindow: TimeInterval = 0.5

    private enum Presentation {
        case none
        /// Space down; measuring toward `holdThreshold`. Panel not shown yet.
        case armed
        /// Panel visible (non-key). Release now → sticky.
        case peekingCommit
        /// Panel visible (non-key). Held past commit window; dismiss on keyUp.
        case peekingUntilUp
        /// Kept after a qualifying release. Panel is key once settled.
        case sticky
    }

    private var fileURL: URL?
    private var presentation: Presentation = .none
    private var showWorkItem: DispatchWorkItem?
    private var commitWorkItem: DispatchWorkItem?
    private var ignoreSpaceInPanel = false

    /// Restores launcher key after the panel closes (set by `AppDelegate`).
    var onSessionEnd: (() -> Void)?

    var isVisible: Bool {
        QLPreviewPanel.shared()?.isVisible == true
    }

    var isSessionActive: Bool { presentation != .none }

    /// True from Space keyDown until keyUp for this press (armed or peeking).
    var isAwaitingSpaceKeyUp: Bool {
        switch presentation {
        case .armed, .peekingCommit, .peekingUntilUp: return true
        case .none, .sticky: return false
        }
    }

    var isSticky: Bool { presentation == .sticky }

    /// Space keyDown: start timers only — do not show yet.
    func beginSpacePress(fileURL url: URL) {
        cancelTimers()
        fileURL = url
        presentation = .armed
        ignoreSpaceInPanel = true

        let show = DispatchWorkItem { [weak self] in
            self?.revealAfterHoldThreshold()
        }
        showWorkItem = show
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.holdThreshold, execute: show)
    }

    /// Context menu: sticky panel immediately (no Space hold timing). Reloads if already sticky.
    func showSticky(fileURL url: URL) {
        cancelTimers()
        fileURL = url
        ignoreSpaceInPanel = false
        if presentation == .sticky, let panel = QLPreviewPanel.shared(), panel.isVisible {
            panel.reloadData()
            return
        }
        commitSticky()
    }

    /// Space keyUp: quick tap / commit-window release → sticky; late release → close.
    func handleSpaceKeyUp() {
        cancelTimers()
        switch presentation {
        case .armed:
            // Released before the panel was scheduled to appear → sticky preview.
            commitSticky()
        case .peekingCommit:
            // Released within the second interval → keep.
            commitSticky()
        case .peekingUntilUp:
            // Held through the commit window → peek until release.
            close()
        case .sticky, .none:
            break
        }
    }

    func close() {
        cancelTimers()
        guard let panel = QLPreviewPanel.shared(), panel.isVisible else {
            endSession(notify: false)
            return
        }
        panel.orderOut(nil)
        if isSessionActive {
            endSession(notify: true)
        }
    }

    // MARK: - Timers

    private func revealAfterHoldThreshold() {
        guard presentation == .armed else { return }
        presentation = .peekingCommit
        orderFrontIfNeeded(makeKey: false)

        let commit = DispatchWorkItem { [weak self] in
            guard let self, self.presentation == .peekingCommit else { return }
            self.presentation = .peekingUntilUp
        }
        commitWorkItem = commit
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.stickyCommitWindow, execute: commit)
    }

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
        showWorkItem?.cancel()
        showWorkItem = nil
        commitWorkItem?.cancel()
        commitWorkItem = nil
    }

    private func orderFrontIfNeeded(makeKey: Bool) {
        guard presentation == .peekingCommit
            || presentation == .peekingUntilUp
            || presentation == .sticky
        else { return }
        guard let panel = QLPreviewPanel.shared() else {
            endSession(notify: false)
            Feedback.somethingWentWrong()
            return
        }
        panel.dataSource = self
        panel.delegate = self
        panel.currentPreviewItemIndex = 0

        if makeKey {
            // Sticky mode should behave like a real Quick Look panel: activate first so
            // Escape and other keys route to the panel rather than the nonactivating launcher.
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
            panel.orderFrontRegardless()
            return
        }
        if panel.isVisible {
            panel.reloadData()
        } else {
            panel.orderFront(nil)
        }
        panel.orderFrontRegardless()
    }

    // MARK: - Called from `LauncherWindow` responder-chain hooks

    func attach(to panel: QLPreviewPanel) {
        panel.dataSource = self
        panel.delegate = self
        panel.currentPreviewItemIndex = 0
    }

    func detach(from panel: QLPreviewPanel) {
        panel.dataSource = nil
        panel.delegate = nil
        let shouldNotify = isSessionActive
        endSession(notify: shouldNotify)
    }

    private func endSession(notify: Bool) {
        cancelTimers()
        fileURL = nil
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
        if event.keyCode == 49, ignoreSpaceInPanel {
            return true
        }
        return false
    }
}
