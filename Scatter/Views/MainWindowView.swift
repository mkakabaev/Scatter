import SwiftUI
import AppKit

struct MainWindowView: View {
    @EnvironmentObject var store: AppStore
    /// Isolated from `AppStore` so drag session chrome does not redraw every subscriber.
    @StateObject private var itemDragSession = ItemDragSessionController()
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
                        edgeSurface: store.state.settings.sidebarColor.nsColor
                            .compositing(over: store.state.settings.backgroundColor.nsColor),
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

                    CanvasView()
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }

            // Flush with window top-trailing (opposite traffic lights).
            Button {
                store.requestSettings()
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(store.state.settings.backgroundColor.nsColor.primaryContentColor)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Settings")
            .padding(.top, 6)
            .padding(.trailing, 8)
            .opacity(store.isSearching ? 0.35 : 1)

            if store.isSearching {
                // No opacity transition on the overlay: animating an NSTextField
                // (field editor) on first focus flashes a small frosted “ghost” window.
                SearchOverlayView()
                    .zIndex(10)
            }
        }
        .environmentObject(itemDragSession)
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
            store.openFailure.map { "Couldn’t Open \($0.itemName)" } ?? "Couldn’t Open Item",
            isPresented: Binding(
                get: { store.openFailure != nil },
                set: { if !$0 { store.clearOpenFailure() } }
            )
        ) {
            Button("OK", role: .cancel) { store.clearOpenFailure() }
            if let command = store.openFailure?.recoveryCommand {
                Button("Copy Command") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(command, forType: .string)
                    store.clearOpenFailure()
                }
            }
        } message: {
            Text(store.openFailure?.message ?? "")
        }
        .alert(
            "Couldn’t Save Layout",
            isPresented: Binding(
                get: { store.saveFailureMessage != nil },
                set: { if !$0 { store.clearSaveFailure() } }
            )
        ) {
            Button("OK", role: .cancel) { store.clearSaveFailure() }
        } message: {
            Text(store.saveFailureMessage ?? "")
        }
        .alert(
            "Couldn’t Load Layout",
            isPresented: Binding(
                get: { store.loadFailureMessage != nil },
                set: { if !$0 { store.clearLoadFailure() } }
            )
        ) {
            Button("OK", role: .cancel) { store.clearLoadFailure() }
        } message: {
            Text(store.loadFailureMessage ?? "")
        }
        .alert(
            "Couldn’t Add Items",
            isPresented: Binding(
                get: { store.ingestFailureMessage != nil },
                set: { if !$0 { store.clearIngestFailure() } }
            )
        ) {
            Button("OK", role: .cancel) { store.clearIngestFailure() }
        } message: {
            Text(store.ingestFailureMessage ?? "")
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
        // Accept keyboard focus for type-to-search / arrows; no system focus ring
        // (that blue rect flashes around the content, especially during live resize).
        .focusable()
        .focusEffectDisabled()
    }

    private func syncCollectionAlertFlag() {
        store.isPresentingCollectionAlert = showNewCollection
            || renameCollectionID != nil
            || deleteCollectionID != nil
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
}
