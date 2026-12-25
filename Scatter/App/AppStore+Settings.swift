import Foundation

extension AppStore {
    func updateSettings(_ update: (inout AppState.Settings) -> Void) {
        mutate {
            let before = $0.settings
            update(&$0.settings)
            // Appearance dimensions are whole points (prefs sliders step by 1), except empty-row factor (0.1).
            $0.settings.iconSize = TileMetrics.clampedIconSize($0.settings.iconSize)
            $0.settings.labelSize = TileMetrics.clampedLabelSize($0.settings.labelSize)
            $0.settings.titleLineLimit = TileMetrics.clampedTitleLineLimit($0.settings.titleLineLimit)
            $0.settings.gridSpacingHorizontal = SnapToGrid.clampedGridSpacing($0.settings.gridSpacingHorizontal)
            $0.settings.gridSpacingVertical = SnapToGrid.clampedGridSpacing($0.settings.gridSpacingVertical)
            $0.settings.emptyRowHeightFactor = SnapToGrid.clampedEmptyRowHeightFactor(
                $0.settings.emptyRowHeightFactor
            )
            $0.settings.sidebarWidth = $0.settings.sidebarWidth.rounded()
            $0.settings.windowWidth = WindowMetrics.clampedWidth($0.settings.windowWidth)
            $0.settings.windowHeight = WindowMetrics.clampedHeight($0.settings.windowHeight)
            // Icon / spacing / title-line / empty-row factor changes require recomputing absolute positions from grid coords.
            if before.iconSize != $0.settings.iconSize
                || before.labelSize != $0.settings.labelSize
                || before.titleLineLimit != $0.settings.titleLineLimit
                || before.gridSpacingHorizontal != $0.settings.gridSpacingHorizontal
                || before.gridSpacingVertical != $0.settings.gridSpacingVertical
                || before.emptyRowHeightFactor != $0.settings.emptyRowHeightFactor {
                for ci in $0.collections.indices {
                    SnapToGrid.applyCompressedPositions(
                        items: &$0.collections[ci].items,
                        settings: $0.settings
                    )
                }
            }
        }
    }

    /// Mirror ServiceManagement into `launchAtLogin`; never registers or unregisters.
    /// `.requiresApproval` counts as on (the user already opted in; System Settings has to allow it).
    func syncLaunchAtLoginFromSystem() {
        let systemOn = LoginItemManager.isRegistered
        if state.settings.launchAtLogin != systemOn {
            updateSettings { $0.launchAtLogin = systemOn }
        }
    }
}
