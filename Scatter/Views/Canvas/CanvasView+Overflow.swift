import AppKit
import SwiftUI

extension CanvasView {
    /// Right / bottom edge hints when tiles are clipped by the window. Click fits the window
    /// to the tiles (grow or shrink).
    @ViewBuilder
    func overflowChevrons(canvasSize: CGSize) -> some View {
        let overflow = overflowEdges(canvasSize: canvasSize)
        // `.position` keeps hit targets button-sized (no full-canvas frame intercept).
        ZStack {
            if overflow.right {
                overflowChevronButton(systemName: "chevron.right", size: CGSize(width: 32, height: 28))
                    .position(x: canvasSize.width - 22, y: canvasSize.height / 2)
            }
            if overflow.bottom {
                overflowChevronButton(systemName: "chevron.down", size: CGSize(width: 36, height: 32))
                    .position(x: canvasSize.width / 2, y: canvasSize.height - 22)
            }
        }
        .frame(width: canvasSize.width, height: canvasSize.height)
    }

    private func overflowChevronButton(systemName: String, size: CGSize) -> some View {
        Button {
            fitWindowToContent()
        } label: {
            Image(systemName: systemName)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
                .frame(width: size.width, height: size.height)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.black.opacity(0.45))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                        )
                )
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .help("Resize window to fit all items")
    }

    private func overflowEdges(canvasSize: CGSize) -> (right: Bool, bottom: Bool) {
        let bounds = SnapToGrid.contentBounds(items: store.visibleItems, settings: store.state.settings)
        guard bounds != .null else { return (false, false) }
        let right = bounds.maxX > canvasSize.width + 0.5
        let bottom = bounds.maxY > canvasSize.height + 0.5
        guard right || bottom else { return (false, false) }
        // Only show a chevron when the window can still grow on that axis.
        let room = growRoom(for: canvasSize)
        return (right && room.width > 0.5, bottom && room.height > 0.5)
    }

    /// How much the canvas can still grow before hitting the screen’s visible frame.
    private func growRoom(for canvasSize: CGSize) -> CGSize {
        guard let window = LauncherWindow.shared,
              let screen = window.screen ?? NSScreen.main else {
            return CGSize(width: 10_000, height: 10_000)
        }
        let visible = screen.visibleFrame
        let contentW = window.contentView?.bounds.width ?? window.frame.width
        let contentH = window.contentView?.bounds.height ?? window.frame.height
        let chromeW = window.frame.width - contentW
        let chromeH = window.frame.height - contentH
        // Keep the window’s top-left fixed; remaining room is to the right and down.
        let maxContentW = max(0, visible.maxX - window.frame.minX - chromeW)
        let maxContentH = max(0, window.frame.maxY - visible.minY - chromeH)
        let sidebar = WindowMetrics.clampedSidebarWidth(
            store.state.settings.sidebarWidth,
            containerWidth: Double(contentW)
        )
        let maxCanvasW = max(0, maxContentW - sidebar - WindowMetrics.splitterThickness)
        return CGSize(
            width: max(0, maxCanvasW - canvasSize.width),
            height: max(0, maxContentH - contentH)
        )
    }

    /// Resize the main window so every visible tile fits: grow or shrink, clamped to the
    /// window minimum and the display. Empty canvas with no tiles fits to the minimum size.
    /// Chevron click and empty-canvas double-click share this.
    func fitWindowToContent() {
        resizeWindowToFitContent(allowShrink: true)
    }

    /// Expand the main window so every visible tile fits (clamped to the display).
    /// Used after a canvas drop that shifted items past the edge — never shrinks.
    func expandWindowToFitContent() {
        resizeWindowToFitContent(allowShrink: false)
    }

    private func resizeWindowToFitContent(allowShrink: Bool) {
        guard let window = LauncherWindow.shared else { return }
        let bounds = SnapToGrid.contentBounds(items: store.visibleItems, settings: store.state.settings)
        if bounds == .null && !allowShrink { return }

        let contentW = window.contentView?.bounds.width ?? window.frame.width
        let contentH = window.contentView?.bounds.height ?? window.frame.height
        let sidebar = WindowMetrics.clampedSidebarWidth(
            store.state.settings.sidebarWidth,
            containerWidth: Double(contentW)
        )

        // SwiftUI `.frame(minHeight:)` is measured in the title-bar-safe layout, so
        // `contentMinSize` is taller than `WindowMetrics.minHeight` under `.fullSizeContentView`.
        // Targeting the metrics min shrinks, then AppKit snaps back to `contentMinSize`.
        let minContent = CGSize(
            width: max(WindowMetrics.minWidth, window.contentMinSize.width),
            height: max(WindowMetrics.minHeight, window.contentMinSize.height)
        )

        var targetContent: CGSize
        if bounds == .null {
            targetContent = minContent
        } else {
            let neededCanvasW = bounds.maxX + Self.fitContentMargin
            let neededCanvasH = bounds.maxY + Self.fitContentMargin + Self.canvasTopInset
            targetContent = CGSize(
                width: sidebar + WindowMetrics.splitterThickness + neededCanvasW,
                height: neededCanvasH
            )
        }

        if !allowShrink {
            targetContent.width = max(contentW, targetContent.width)
            targetContent.height = max(contentH, targetContent.height)
        }

        targetContent.width = max(minContent.width, targetContent.width)
        targetContent.height = max(minContent.height, targetContent.height)

        if let screen = window.screen ?? NSScreen.main {
            let visible = screen.visibleFrame
            let chromeW = window.frame.width - contentW
            let chromeH = window.frame.height - contentH
            let maxContentW = max(minContent.width, visible.maxX - window.frame.minX - chromeW)
            let maxContentH = max(minContent.height, window.frame.maxY - visible.minY - chromeH)
            targetContent.width = min(targetContent.width, maxContentW)
            targetContent.height = min(targetContent.height, maxContentH)
        }

        let deltaW = targetContent.width - contentW
        let deltaH = targetContent.height - contentH
        guard abs(deltaW) > 0.5 || abs(deltaH) > 0.5 else { return }

        var frame = window.frame
        frame.size.width += deltaW
        frame.size.height += deltaH
        frame.origin.y -= deltaH // keep top edge fixed (AppKit y grows upward)
        window.setFrame(frame, display: true, animate: true)
    }
}
