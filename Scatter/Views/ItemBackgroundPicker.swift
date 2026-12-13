import AppKit
import SwiftUI

struct ItemBackgroundPicker: View {
    let selectedColor: ColorHex?
    var onChange: (ColorHex?) -> Void
    var onPickPreset: () -> Void

    private let columns = Array(repeating: GridItem(.fixed(28), spacing: 8), count: 5)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("Background")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
                Spacer(minLength: 0)
                ColorPicker(
                    "Choose color",
                    selection: Binding(
                        get: { selectedColor?.color ?? .clear },
                        set: { newColor in
                            guard let color = ColorHex(NSColor(newColor)) else { return }
                            onChange(color)
                        }
                    ),
                    supportsOpacity: true
                )
                .labelsHidden()
                .help("Choose color")
                .simultaneousGesture(TapGesture().onEnded {
                    ItemColorPanel.prepareActivation()
                })
            }

            LazyVGrid(columns: columns, spacing: 8) {
                swatchButton(color: nil, name: "None")
                ForEach(LauncherItem.BackgroundSwatch.allCases) { swatch in
                    swatchButton(color: swatch.color, name: swatch.name)
                }
            }
        }
        .padding(12)
        .frame(width: Self.width, height: Self.height, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: NSColor(calibratedWhite: 0.22, alpha: 0.98)))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.white.opacity(0.14), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.4), radius: 16, y: 6)
    }

    static let width: CGFloat = 196
    static let height: CGFloat = 128

    private func swatchButton(color: ColorHex?, name: String) -> some View {
        let on = isOn(color)
        return Button {
            onChange(color)
            onPickPreset()
        } label: {
            ZStack {
                if let color {
                    Circle()
                        .fill(color.color)
                } else {
                    Circle()
                        .stroke(Color.white.opacity(0.75), lineWidth: 1.5)
                    Image(systemName: "circle.slash")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.85))
                }
            }
            .frame(width: 22, height: 22)
            .padding(3)
            .overlay(
                Circle()
                    .stroke(on ? Color.white : Color.clear, lineWidth: 2)
            )
            .frame(width: 28, height: 28)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
    }

    private func isOn(_ color: ColorHex?) -> Bool {
        color == selectedColor
    }
}

/// Lets SwiftUI `ColorPicker` (same well as Settings) open Colors from the nonactivating launcher:
/// key a 1×1 activating host first, then `ColorPicker` owns the shared panel.
@MainActor
enum ItemColorPanel {
    static var isPresenting: Bool {
        NSColorPanel.shared.isVisible || host?.isVisible == true
    }

    static func prepareActivation() {
        NSColorPanel.shared.showsAlpha = true
        NSColorPanel.shared.hidesOnDeactivate = false
        let host = activatingHost()
        if let launcher = NSApp.windows.first(where: { $0 is LauncherWindow && $0.isVisible }) {
            host.level = max(launcher.level + 1, host.level)
            host.setFrameOrigin(launcher.frame.origin)
        }
        host.collectionBehavior.insert(.moveToActiveSpace)
        host.makeKeyAndOrderFront(nil)
        host.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
        if let launcher = NSApp.windows.first(where: { $0 is LauncherWindow && $0.isVisible }) {
            host.order(.below, relativeTo: launcher.windowNumber)
        }
    }

    static func dismiss() {
        if NSColorPanel.shared.isVisible {
            NSColorPanel.shared.close()
        }
        host?.orderOut(nil)
    }

    private static var host: NSWindow?
    private static var closeObserver: NSObjectProtocol?

    private static func activatingHost() -> NSWindow {
        if let host { return host }
        let window = HostWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1, height: 1),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.backgroundColor = .clear
        window.isOpaque = false
        window.collectionBehavior = [.transient, .ignoresCycle, .moveToActiveSpace]
        host = window
        closeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: NSColorPanel.shared,
            queue: .main
        ) { _ in
            Task { @MainActor in
                Self.host?.orderOut(nil)
            }
        }
        return window
    }

    private final class HostWindow: NSWindow {
        override var canBecomeKey: Bool { true }
    }
}
