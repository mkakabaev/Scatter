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
                ItemBackgroundColorWell(
                    color: selectedColor?.nsColor ?? .clear,
                    onChange: { color in
                        guard let color = ColorHex(color) else { return }
                        onChange(color)
                    }
                )
                .frame(width: 44, height: 24)
                .help("Choose color")
                .accessibilityLabel("Choose color")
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

/// Classic color well. `.minimal` / `.expanded` are the compact popover with “Show Colors”;
/// `.default` opens the shared Colors window (eyedropper lives there).
private struct ItemBackgroundColorWell: NSViewRepresentable {
    var color: NSColor
    var onChange: (NSColor) -> Void

    func makeNSView(context: Context) -> NSColorWell {
        let well = ActivatingColorWell(style: .default)
        well.color = color
        well.target = context.coordinator
        well.action = #selector(Coordinator.colorChanged(_:))
        context.coordinator.onChange = onChange
        return well
    }

    func updateNSView(_ well: NSColorWell, context: Context) {
        context.coordinator.onChange = onChange
        if ColorHex(well.color)?.rawValue != ColorHex(color)?.rawValue {
            well.color = color
        }
    }

    static func dismantleNSView(_ well: NSColorWell, coordinator: Coordinator) {
        if well.isActive {
            well.deactivate()
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    final class Coordinator: NSObject {
        var onChange: ((NSColor) -> Void)?

        @objc func colorChanged(_ sender: NSColorWell) {
            onChange?(sender.color)
        }
    }
}

/// The launcher is a nonactivating panel; the Colors window needs the app active to take key.
private final class ActivatingColorWell: NSColorWell {
    override func activate(_ exclusive: Bool) {
        NSApp.activate(ignoringOtherApps: true)
        NSColorPanel.shared.showsAlpha = true
        super.activate(exclusive)
        NSColorPanel.shared.makeKeyAndOrderFront(nil)
    }
}
