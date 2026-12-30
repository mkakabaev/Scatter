import AppKit

/// Single place for open / reveal window-dismiss policy (Option keep-window, always dismiss, always keep)
/// and for applying `ItemOpener` outcomes to the store (stale bookmarks, launch gate, hide, alerts).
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
        let hideOnSuccess = !keepWindowOpen(policy)
        let plan: ItemOpener.OpenPlan
        switch ItemOpener.prepareOpen(item, withApplicationAt: applicationURL, settings: store.state.settings) {
        case .failure(let failure):
            report(failure, for: item, store: store)
            return
        case .success(let prepared):
            plan = prepared
        }

        store.refreshStaleBookmarks(
            for: item.id,
            itemBookmark: plan.refreshedItemBookmark,
            openWithBookmark: plan.refreshedOpenWithBookmark
        )
        // Gate before handing off to LS so focus steal never races the launch. Stay visible until
        // LS accepts — hiding an LSUIElement app first can abort or bounce-then-kill some targets.
        store.beginExternalLaunch()
        let itemName = item.displayName
        // LS can confirm seconds later (quarantine check); a hide + re-show since then wins.
        let showCount = store.mainWindowShowCount
        ItemOpener.launch(plan) { result in
            store.endExternalLaunch()
            switch result {
            case .success:
                if hideOnSuccess, store.mainWindowShowCount == showCount { store.hideMainWindow() }
                // After the hide, so the state write does not redraw a visible launcher.
                store.recordOpen(item.id)
            case .failure(let failure):
                store.reportOpenFailure(
                    itemName: itemName,
                    message: failure.message,
                    recoveryCommand: failure.recoveryCommand
                )
            }
        }
    }

    @MainActor
    static func reveal(
        _ item: LauncherItem,
        store: AppStore,
        policy: WindowPolicy = .respectOption
    ) {
        let hideOnSuccess = !keepWindowOpen(policy)
        let plan: ItemOpener.RevealPlan
        switch ItemOpener.prepareReveal(item) {
        case nil:
            return
        case .failure(let failure):
            report(failure, for: item, store: store)
            return
        case .success(let prepared):
            plan = prepared
        }

        store.refreshStaleBookmarks(for: item.id, itemBookmark: plan.refreshedItemBookmark, openWithBookmark: nil)
        // Nest the launch gate so Finder activation does not re-raise the launcher mid-handoff.
        store.beginExternalLaunch()
        ItemOpener.reveal(plan)
        if hideOnSuccess {
            store.hideMainWindow()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            store.endExternalLaunch()
        }
    }

    /// Pre-launch failure; raised after the triggering click, key, or menu action finishes handling.
    @MainActor
    private static func report(_ failure: ItemOpener.Failure, for item: LauncherItem, store: AppStore) {
        let itemID = item.id
        let itemName = item.displayName
        Task { @MainActor in
            if let target = failure.unavailableTarget {
                store.reportUnavailableItem(
                    itemID: itemID,
                    itemName: itemName,
                    message: failure.message,
                    target: target
                )
                return
            }
            store.reportOpenFailure(
                itemName: itemName,
                message: failure.message,
                recoveryCommand: failure.recoveryCommand
            )
        }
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
