import SwiftUI
import AppKit

struct MainWindowView: View {
    @Environment(AppStore.self) var store
    @Environment(\.colorScheme) private var colorScheme
    /// Isolated from `AppStore` so drag session chrome does not redraw every subscriber.
    @State private var itemDragSession = ItemDragSessionController()
    @State private var renameText: String = ""
    /// New identity each Rename… so the alert `TextField` is recreated.
    /// Clear-on-dismiss alone fails: `""` → name runs before the field is on-screen, so SwiftUI
    /// reuses an empty AppKit field on the 2nd+ present when the bound string is unchanged.
    @State private var renameFieldID = UUID()
    /// Collection the Rename… context menu was opened on. Not the active selection.
    @State private var renameCollectionID: UUID?
    @State private var newCollectionName = ""
    @State private var showNewCollection = false
    /// Collection waiting on the Delete confirmation. Only set when it has items.
    @State private var deleteCollectionID: UUID?
    /// Live splitter width while dragging. Nil uses the saved preference.
    @State private var sidebarWidthOverride: Double?

    var body: some View {
        ZStack(alignment: .topTrailing) {
            store.state.settings.backgroundColor.color

            GeometryReader { geo in
                let width = sidebarWidth(in: geo.size.width)
                HStack(spacing: 0) {
                    CollectionSidebar(
                        onRequestNew: { showNewCollection = true },
                        onRequestRename: { collection in
                            renameText = collection.name
                            renameFieldID = UUID()
                            renameCollectionID = collection.id
                        },
                        onRequestDelete: { collection in
                            // Nothing to lose in an empty collection; anything else asks first (no undo).
                            if collection.items.isEmpty {
                                store.deleteCollection(collection.id)
                            } else {
                                deleteCollectionID = collection.id
                            }
                        }
                    )
                    .frame(width: width)

                    SidebarSplitter(
                        width: width,
                        containerWidth: geo.size.width,
                        onChange: { sidebarWidthOverride = $0 },
                        onEnd: { final in
                            store.updateSettings { $0.sidebarWidth = final }
                            sidebarWidthOverride = nil
                        }
                    )
                    .frame(width: CGFloat(WindowMetrics.splitterThickness))
                    .frame(maxHeight: .infinity)
                    .surfacePainted(store.state.settings.sidebarColor)

                    if store.canvasViewMode == .names {
                        NameListView()
                    } else {
                        CanvasView()
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }

            // Flush with window top-trailing (opposite traffic lights).
            HStack(spacing: 2) {
                canvasModeButton(.grid, systemName: "square.grid.2x2", help: "Grid")
                canvasModeButton(.names, systemName: "list.bullet", help: "List")
                LauncherToolbarButton(
                    systemName: "gearshape",
                    iconSize: 12,
                    help: "Settings",
                    action: { store.requestSettings() }
                )
            }
            .padding(.top, 6)
            .padding(.trailing, 8)
            .opacity(store.isSearching ? 0.35 : 1)

            if let session = store.searchSession {
                // No opacity transition on the overlay: animating an NSTextField
                // (field editor) on first focus flashes a small frosted “ghost” window.
                SearchOverlayView(session: session)
                    .zIndex(10)
            }

            if Surface.usesTransparentChrome(for: store.state.settings.backgroundColor) {
                TransparentWindowFrame()
                    .zIndex(20)
            }
        }
        .environment(\.surface, Surface.root(store.state.settings.backgroundColor, colorScheme: colorScheme))
        .environment(itemDragSession)
        .ignoresSafeArea(edges: .top)
        .frame(minWidth: WindowMetrics.minWidth, minHeight: WindowMetrics.minHeight)
        .background(KeyMonitor(handler: handleKey))
        .background(
            CollectionWheelMonitor(
                isEnabled: canSwitchCollectionByWheel,
                onStep: { store.selectAdjacentCollection(delta: $0) }
            )
        )
        .alert(
            store.mainWindowAlert?.title ?? "",
            isPresented: Binding(
                get: { store.mainWindowAlert != nil },
                set: { if !$0 {
                    // Hide must not acknowledge a load / save failure — re-present on the next show.
                    if !store.isMainWindowVisible {
                        switch store.mainWindowAlert {
                        case .loadFailure, .saveFailure: return
                        default: break
                        }
                    }
                    store.clearMainWindowAlert()
                } }
            ),
            presenting: store.mainWindowAlert
        ) { alert in
            if case .unavailableItem(let itemID, _, _, let target) = alert {
                unavailableItemButtons(itemID: itemID, target: target)
            } else {
                Button("OK", role: .cancel) { store.clearMainWindowAlert() }
            }
            if let command = alert.recoveryCommand {
                Button("Copy Command") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(command, forType: .string)
                    store.clearMainWindowAlert()
                }
            }
        } message: { alert in
            Text(alert.message)
        }
        .alert("New Collection", isPresented: $showNewCollection) {
            TextField("Name", text: $newCollectionName)
            Button("Cancel", role: .cancel) { newCollectionName = "" }
            Button("Create") {
                let name = newCollectionName.trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty { store.addCollection(named: name) }
                newCollectionName = ""
            }
        }
        .alert("Rename Collection", isPresented: Binding(
            get: { renameCollectionID != nil },
            set: { if !$0 { renameCollectionID = nil } }
        )) {
            TextField("Name", text: $renameText)
                .id(renameFieldID)
            Button("Cancel", role: .cancel) { renameCollectionID = nil }
            Button("Rename") {
                if let id = renameCollectionID {
                    let name = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !name.isEmpty { store.renameCollection(id, to: name) }
                }
                renameCollectionID = nil
            }
        }
        .alert(
            deleteCollectionTitle,
            isPresented: Binding(
                get: { deleteCollectionID != nil },
                set: { if !$0 { deleteCollectionID = nil } }
            )
        ) {
            Button("Cancel", role: .cancel) { deleteCollectionID = nil }
            Button("Delete", role: .destructive) {
                if let id = deleteCollectionID {
                    store.deleteCollection(id)
                }
                deleteCollectionID = nil
            }
        } message: {
            Text(deleteCollectionMessage)
        }
        .onChange(of: showNewCollection) { _, _ in syncCollectionAlertFlag() }
        .onChange(of: renameCollectionID) { _, _ in syncCollectionAlertFlag() }
        .onChange(of: deleteCollectionID) { _, _ in syncCollectionAlertFlag() }
        .onChange(of: store.dismissViewModalsRequestID) { _, _ in
            showNewCollection = false
            newCollectionName = ""
            renameCollectionID = nil
            deleteCollectionID = nil
        }
        .onChange(of: store.isMainWindowVisible) { _, visible in
            if !visible { itemDragSession.clearHoverCollection() }
        }
        .onChange(of: store.selectedCollection?.id) { _, _ in
            itemDragSession.clearHoverCollection()
        }
        .onChange(of: store.sortedCollections.map(\.id)) { _, ids in
            itemDragSession.pruneHoverCollection(validIDs: Set(ids))
        }
        // Accept keyboard focus for type-to-search / arrows; no system focus ring
        // (that blue rect flashes around the content, especially during live resize).
        .focusable()
        .focusEffectDisabled()
    }

    @ViewBuilder
    private func unavailableItemButtons(itemID: UUID, target: ItemOpener.UnavailableTarget) -> some View {
        switch target {
        case .trashed:
            Button("Show in Trash") {
                store.clearMainWindowAlert()
                if let item = store.findItem(itemID) {
                    LauncherOpen.reveal(item, store: store)
                }
            }
        case .missing:
            Button("Locate…") {
                store.clearMainWindowAlert()
                // Run the panel after the alert has dismissed.
                DispatchQueue.main.async {
                    guard store.isMainWindowVisible,
                          let item = store.findItem(itemID),
                          let url = LocateItemPanel.run(for: item) else { return }
                    store.relinkItem(itemID, to: url)
                }
            }
        }
        Button("Remove from \(AppIdentity.displayName)", role: .destructive) {
            store.clearMainWindowAlert()
            store.removeItem(itemID)
        }
        Button("Cancel", role: .cancel) { store.clearMainWindowAlert() }
    }

    private func syncCollectionAlertFlag() {
        store.setBlockingModal(
            .collectionAlert,
            active: showNewCollection || renameCollectionID != nil || deleteCollectionID != nil
        )
    }

    private var collectionPendingDelete: AppState.Collection? {
        guard let id = deleteCollectionID else { return nil }
        return store.state.collections.first { $0.id == id }
    }

    private var deleteCollectionTitle: String {
        guard let collection = collectionPendingDelete else { return "Delete Collection?" }
        return "Delete “\(collection.name)”?"
    }

    private var deleteCollectionMessage: String {
        let count = collectionPendingDelete?.items.count ?? 0
        let items = count == 1 ? "Its 1 item" : "Its \(count) items"
        return "\(items) will be removed from \(AppIdentity.displayName). This can’t be undone."
    }

    private func sidebarWidth(in containerWidth: CGFloat) -> CGFloat {
        let stored = sidebarWidthOverride ?? store.state.settings.sidebarWidth
        return CGFloat(WindowMetrics.clampedSidebarWidth(stored, containerWidth: Double(containerWidth)))
    }

    private func canvasModeButton(_ mode: CanvasViewMode, systemName: String, help: String) -> some View {
        LauncherToolbarButton(
            systemName: systemName,
            help: help,
            isSelected: store.canvasViewMode == mode,
            action: { store.setCanvasViewMode(mode) }
        )
    }
}

private struct LauncherToolbarButton: View {
    let systemName: String
    var iconSize: CGFloat = 11
    let help: String
    var isSelected = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(.surfacePrimary)
                .frame(width: 22, height: 22)
                .background {
                    if isSelected {
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(.surfaceToolbarSelection)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct TransparentWindowFrame: View {
    var body: some View {
        RoundedRectangle(cornerRadius: WindowMetrics.cornerRadius, style: .continuous)
            .strokeBorder(SurfacePalette.transparentGray, lineWidth: 1)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
