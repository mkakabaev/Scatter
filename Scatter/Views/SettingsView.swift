import SwiftUI
import AppKit
import KeyboardShortcuts

struct SettingsView: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        Form {
            Section("General") {
                Toggle(
                    "Launch at login",
                    isOn: Binding(
                        get: { store.state.settings.launchAtLogin },
                        set: { enabled in
                            let previous = store.state.settings.launchAtLogin
                            store.updateSettings { $0.launchAtLogin = enabled }
                            if !LoginItemManager.setEnabled(enabled) {
                                store.updateSettings { $0.launchAtLogin = previous }
                            }
                        }
                    )
                )
                .onAppear {
                    // Preference mirrors system status; never register/unregister here (toggle only).
                    syncLaunchAtLoginFromSystem()
                }
                if LoginItemManager.requiresApproval {
                    Text("Waiting for approval in System Settings → General → Login Items & Extensions.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Picker(
                    "Time zone",
                    selection: Binding(
                        get: { timeZoneSelection },
                        set: { identifier in
                            store.updateSettings {
                                $0.timeZoneIdentifier = identifier.isEmpty ? nil : identifier
                            }
                        }
                    )
                ) {
                    Text("System (\(TimeZone.current.identifier))").tag("")
                    ForEach(Self.timeZoneIDs, id: \.self) { identifier in
                        Text(timeZoneTitle(identifier)).tag(identifier)
                    }
                }
                Text("System follows this Mac. A chosen zone is injected into the app environment (including XPC helpers) only for items with Time Zone checked in the context menu, when a new instance starts.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Hotkey") {
                KeyboardShortcuts.Recorder("Toggle \(AppIdentity.displayName)", name: .toggleApp)
            }

            Section("Appearance") {
                ColorPicker(
                    "Background",
                    selection: Binding(
                        get: { store.state.settings.backgroundColor.color },
                        set: { newColor in
                            guard let color = ColorHex(NSColor(newColor)) else { return }
                            store.updateSettings { $0.backgroundColor = color }
                        }
                    ),
                    supportsOpacity: true
                )
                appearanceSlider(
                    title: "Icon size",
                    value: store.state.settings.iconSize,
                    range: TileMetrics.minIconSize...TileMetrics.maxIconSize
                ) { value in
                    store.updateSettings { $0.iconSize = value.rounded() }
                }
                appearanceSlider(
                    title: "Title size",
                    value: store.state.settings.labelSize,
                    range: TileMetrics.minLabelSize...TileMetrics.maxLabelSize
                ) { value in
                    store.updateSettings { $0.labelSize = value.rounded() }
                }
                appearanceSlider(
                    title: "Title lines",
                    value: Double(store.state.settings.titleLineLimit),
                    range: Double(TileMetrics.minTitleLineLimit)...Double(TileMetrics.maxTitleLineLimit)
                ) { value in
                    store.updateSettings {
                        $0.titleLineLimit = TileMetrics.clampedTitleLineLimit(Int(value.rounded()))
                    }
                }
                appearanceSlider(
                    title: "Column spacing",
                    value: store.state.settings.gridSpacingHorizontal,
                    range: 0...48
                ) { value in
                    store.updateSettings { $0.gridSpacingHorizontal = value.rounded() }
                }
                appearanceSlider(
                    title: "Row spacing",
                    value: store.state.settings.gridSpacingVertical,
                    range: 0...48
                ) { value in
                    store.updateSettings { $0.gridSpacingVertical = value.rounded() }
                }
                appearanceSlider(
                    title: "Empty row height",
                    value: store.state.settings.emptyRowHeightFactor,
                    range: SnapToGrid.minEmptyRowHeightFactor...SnapToGrid.maxEmptyRowHeightFactor,
                    valueLabel: { String(format: "%.1f", $0) }
                ) { value in
                    store.updateSettings {
                        $0.emptyRowHeightFactor = SnapToGrid.clampedEmptyRowHeightFactor(value)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 620)
        .padding()
    }

    /// Fixed label column so every slider track shares the same width.
    private func appearanceSlider(
        title: String,
        value: Double,
        range: ClosedRange<Double>,
        valueLabel: ((Double) -> String)? = nil,
        onChange: @escaping (Double) -> Void
    ) -> some View {
        HStack {
            Text(title)
                .frame(width: 140, alignment: .leading)
            Slider(
                value: Binding(
                    get: { value },
                    set: onChange
                ),
                in: range
            )
            Text(valueLabel?(value) ?? "\(Int(value))")
                .monospacedDigit()
                .frame(width: 36, alignment: .trailing)
        }
    }

    /// Mirror ServiceManagement into the preference. `.requiresApproval` keeps the toggle on
    /// (user already opted in) instead of looking “off” until System Settings allows the item.
    private func syncLaunchAtLoginFromSystem() {
        switch LoginItemManager.status {
        case .enabled, .requiresApproval:
            if !store.state.settings.launchAtLogin {
                store.updateSettings { $0.launchAtLogin = true }
            }
        case .notRegistered, .notFound:
            if store.state.settings.launchAtLogin {
                store.updateSettings { $0.launchAtLogin = false }
            }
        @unknown default:
            let systemOn = LoginItemManager.isEnabled
            if store.state.settings.launchAtLogin != systemOn {
                store.updateSettings { $0.launchAtLogin = systemOn }
            }
        }
    }

    /// `""` is the system zone (inject nothing).
    private var timeZoneSelection: String {
        guard let identifier = store.state.settings.timeZoneIdentifier,
              Self.timeZoneIDSet.contains(identifier) else { return "" }
        return identifier
    }

    private static let timeZoneIDs = TimeZone.knownTimeZoneIdentifiers.sorted()
    private static let timeZoneIDSet = Set(timeZoneIDs)

    private func timeZoneTitle(_ identifier: String) -> String {
        let name = identifier.replacingOccurrences(of: "_", with: " ")
        guard let zone = TimeZone(identifier: identifier) else { return name }
        let seconds = zone.secondsFromGMT()
        let sign = seconds >= 0 ? "+" : "-"
        let absolute = abs(seconds)
        return String(format: "%@ (GMT%@%d:%02d)", name, sign, absolute / 3600, (absolute / 60) % 60)
    }
}
