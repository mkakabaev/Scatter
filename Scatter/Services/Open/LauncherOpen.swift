import AppKit

/// Single place for open / reveal window-dismiss policy (Option keep-window, always dismiss, always keep).
enum LauncherOpen {
    enum WindowPolicy {
        /// Keep the launcher open when Option is held (click / search).
        case respectOption
        /// Always hide after success (canvas Return open, context menus).
        case alwaysDismiss
        /// Never hide (Quick Access).
        case alwaysKeep
        case explicit(Bool)
    }

    @MainActor
    static func open(
        _ item: LauncherItem,
        store: AppStore,
        policy: WindowPolicy = .respectOption,
        applicationURL: URL? = nil
    ) {
        ItemOpener.open(
            item,
            withApplicationAt: applicationURL,
            settings: store.state.settings,
            keepWindowOpen: keepWindowOpen(policy),
            store: store
        )
    }

    @MainActor
    static func reveal(
        _ item: LauncherItem,
        store: AppStore,
        policy: WindowPolicy = .respectOption
    ) {
        ItemOpener.reveal(item, keepWindowOpen: keepWindowOpen(policy), store: store)
    }

    private static func keepWindowOpen(_ policy: WindowPolicy) -> Bool {
        switch policy {
        case .respectOption:
            return NSEvent.modifierFlags.contains(.option)
        case .alwaysDismiss:
            return false
        case .alwaysKeep:
            return true
        case .explicit(let value):
            return value
        }
    }
}
