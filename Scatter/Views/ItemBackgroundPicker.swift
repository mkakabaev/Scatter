import AppKit
import SwiftUI

struct ItemBackgroundPicker: View {
    let selectedColor: HexColor?
    /// Matches canvas `backgroundColor.nsColor.isLightBackground` (same as gear / drag grid).
    var canvasIsLight: Bool
    var onChange: (HexColor?) -> Void
    var onPickPreset: () -> Void

    private let columns = Array(repeating: GridItem(.fixed(28), spacing: 8), count: 5)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("Background")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(labelColor)
                Spacer(minLength: 0)
                ColorPicker(
                    "Choose color",
                    selection: Binding(
                        get: { selectedColor?.color ?? .clear },
                        set: { newColor in
                            guard let color = HexColor(NSColor(newColor)) else { return }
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
                ForEach(BackgroundSwatch.allCases) { swatch in
                    swatchButton(color: swatch.color, name: swatch.name)
                }
            }
        }
        .padding(12)
        .frame(width: Self.width, height: Self.height, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(panelFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(borderColor, lineWidth: 1)
        )
        .shadow(color: shadowColor, radius: 16, y: 6)
    }

    private var labelColor: Color {
        canvasIsLight ? Color.black.opacity(0.85) : Color.white.opacity(0.9)
    }

    private var panelFill: Color {
        canvasIsLight
            ? Color(white: 0.94, opacity: 0.98)
            : Color(white: 0.22, opacity: 0.98)
    }

    private var borderColor: Color {
        canvasIsLight ? Color.black.opacity(0.12) : Color.white.opacity(0.14)
    }

    private var shadowColor: Color {
        .black.opacity(canvasIsLight ? 0.22 : 0.4)
    }

    private var chromeStroke: Color {
        canvasIsLight ? Color.black.opacity(0.55) : Color.white.opacity(0.75)
    }

    private var selectionStroke: Color {
        canvasIsLight ? Color.black.opacity(0.85) : Color.white
    }

    static let width: CGFloat = 196
    static let height: CGFloat = 128

    /// Named presets dark enough that the white item title stays readable on the tile.
    private enum BackgroundSwatch: String, CaseIterable, Identifiable {
        case red, orange, gold, green, teal, blue, purple, pink, slate

        var id: String { rawValue }

        var name: String {
            switch self {
            case .red: return "Red"
            case .orange: return "Orange"
            case .gold: return "Gold"
            case .green: return "Green"
            case .teal: return "Teal"
            case .blue: return "Blue"
            case .purple: return "Purple"
            case .pink: return "Pink"
            case .slate: return "Slate"
            }
        }

        var color: HexColor {
            switch self {
            case .red: return HexColor(rawValue: "#9E2B2B")!
            case .orange: return HexColor(rawValue: "#A85B12")!
            case .gold: return HexColor(rawValue: "#7A5E12")!
            case .green: return HexColor(rawValue: "#1E7A45")!
            case .teal: return HexColor(rawValue: "#0E6E74")!
            case .blue: return HexColor(rawValue: "#2458A6")!
            case .purple: return HexColor(rawValue: "#5C3D8A")!
            case .pink: return HexColor(rawValue: "#9A3D66")!
            case .slate: return HexColor(rawValue: "#4A5160")!
            }
        }
    }

    private func swatchButton(color: HexColor?, name: String) -> some View {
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
                        .stroke(chromeStroke, lineWidth: 1.5)
                    Capsule()
                        .fill(chromeStroke)
                        .frame(width: 18, height: 1.5)
                        .rotationEffect(.degrees(-45))
                }
            }
            .frame(width: 22, height: 22)
            .padding(3)
            .overlay(
                Circle()
                    .stroke(on ? selectionStroke : Color.clear, lineWidth: 2)
            )
            .frame(width: 28, height: 28)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
    }

    private func isOn(_ color: HexColor?) -> Bool {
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
