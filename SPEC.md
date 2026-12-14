# Scatter — Agent Spec

Machine-oriented product/engineering context for future development iterations.
Do not treat as end-user documentation.

**How to use this file:** Treat sections below as contracts and invariants. For algorithms, constants, and UI wiring, open the cited source — do not re-copy those details here.

**Contents:** [Identity](#identity) · [Goals](#goals) · [Non-goals](#non-goals) · [Architecture](#architecture) · [Persistence](#persistence) · [UX contracts](#ux-contracts) · [Build / run](#build--run) · [Extension hooks](#extension-hooks) · [Gotchas](#gotchas-non-obvious)

## Identity

| Key | Value |
|-----|-------|
| Product name | `AppIdentity.displayName` from `CFBundleName`: **Scatter Dev** in Xcode, **Scatter** from `scripts/install.sh` |
| Bundle ID | Xcode Debug / Release / Profile: `com.kakabaev.scatter.dev`. Installed app: `com.kakabaev.scatter` |
| Platform | macOS 14+ only |
| UI paradigm | Menu-bar / agent app (`LSUIElement=true`), no Dock icon |
| Inspired by | Stunt Software Overflow 3 (`com.stuntsoftware.Overflow3`) |
| Xcode project | `Scatter.xcodeproj` (via `project.yml` + XcodeGen; `xcodegen generate`) |

## Goals

- Visual launcher for apps, files, folders, URLs in named collections.
- Hotkey popup, sidebar collections, icon canvas, global type-to-search over saved items, menu-bar quick access.
- Drag tiles out to Finder / other apps / Dock Trash (kind-specific pasteboard; apps are Trash-remove only — no bundle export).
- Grid-based positions: drag is free-form visually; drop commits via `placeReplacing` (no separate Snap to Grid command).
- Per-item **Open With** for files, folders, and URLs. When any Code OSS–style editor is installed (`CodeWorkspaceAppLocator.installedApplications` — LS handlers that declare `code-workspace` ∪ well-known bundle IDs), Finder-drop offers **Default** (Open With unset — follows live LS/Finder default) plus one button per editor (item’s Finder/LS handler labeled `(default)` assigns that app as a snapshot) for folders / editor-openable files; Cancel discards. `*.code-workspace` tiles use the effective handler icon (Scatter Open With → Finder/LS per-file binding → type default) and skip the drop dialog. **App items never use Open With.** No global Settings Open With default.
- First-launch starter seed: **Apps** with Finder + Safari when the store is empty / undecodable / missing.

## Non-goals

- Spotlight / whole-disk / top-level search directory
- Sparkle / update checking
- Licensing / monetization / registration
- Windows / iOS / multi-platform
- **Modifying, updating, deleting, or managing other apps/files** — launch-only. Never request App Management TCC, never use `.withSecurityScope` bookmarks on targets, never rewrite target bundles.

## Architecture

```txt
AppDelegate (NSStatusItem, nonactivating NSPanel main window, hotkey)
  └─ AppStore (@MainActor ObservableObject) — single source of truth
       ├─ Services/Persistence (state.json + icon/paste sidecars)
       ├─ Services/Web (favicon + title enrichment)
       ├─ Services/Open (LauncherOpen facade → ItemOpener / resolvers)
       └─ SwiftUI: MainWindowView, SettingsView, AboutView
```

**Where truth lives** (extend these rather than inventing parallel paths):

| Concern | Start here |
|---------|------------|
| Identity / Application Support folder / private drag UTI | `App/AppIdentity.swift` (`applicationSupportDirectory`) |
| Windows, status item, visibility | `App/AppDelegate.swift` |
| State mutations + transient UI session | `App/AppStore*.swift` |
| In-flight canvas drag chrome (source hide) | `Views/Drag/ItemDragSessionController.swift` (off `AppStore` so Option/pointer updates do not invalidate every subscriber) |
| Persistence / seed / backups / sidecars | `Services/Persistence/*` (`StatePersister`, `ItemIconStore`, `PastedImageStore`) |
| Domain types | `Models/LauncherItem.swift`, `Models/AppState.swift` |
| Color persistence (hex DTO) | `Models/HexColor.swift` (codec: `Services/Persistence/NSColor+Hex.swift`) |
| Paint contrast / compositing | `Services/SurfaceContrast.swift` |
| Item create from URL (seed / drop / Add… / paste) | `Services/LauncherItemFactory.swift` |
| Launch-only bookmarks (no security scope) | `Services/MinimalBookmark.swift` |
| Open / reveal window policy | `Services/Open/LauncherOpen.swift` |
| Open / reveal / TZ / launch diagnostics | `Services/Open/ItemOpener.swift` |
| Open With resolve | `Services/Open/OpenWithResolver.swift` |
| Code OSS / workspace editors (drop + menus) | `Services/Open/CodeWorkspaceAppLocator.swift` |
| Drop Open With chooser (NSAlert) | `Services/Open/OpenChoiceAlert.swift` |
| Drop Open With eligibility (editor-ish files) | `Services/Open/EditorOpenableDetector.swift` |
| Drop / paste / Add… ingest | `Views/Canvas/CanvasView+Ingest.swift`, `Services/PasteboardIngest.swift`, `Services/Persistence/PastedImageStore.swift` |
| Grid / placement / overflow fit | `Services/SnapToGrid.swift`, `Views/Canvas/CanvasView+Overflow.swift` |
| Tile / window metrics | `Services/TileMetrics.swift`, `Services/WindowMetrics.swift` (window mins; sidebar, splitter, canvas) |
| Type-to-search | `Views/SearchOverlayView.swift`, `Services/SearchLayoutTranslit.swift` |
| Quick Look (Space) | `Services/QuickLookPreview.swift`, `AppStore.handleSpacePreviewKeyDown/Up` / `quickLookTarget` (`QuickLookTarget`: file path or `ItemURLWebloc`), `LauncherWindow` QL hooks |
| Collection wheel | `Views/CollectionWheelMonitor.swift` |
| Icons / Open With badge | `Services/IconProvider.swift`, `Views/LauncherItemIconView.swift` |
| Web favicons | `Services/Web/*`, `Services/Persistence/ItemIconStore.swift` |
| Image / video tile thumbs | `Services/FileThumbnailGenerator.swift`, `Services/FileThumbnailEnricher.swift` |
| Settings UI | `Views/SettingsView.swift` |
| Item tile Background… / Colors panel (incl. multi `setItemsBackground`) | `Views/ItemBackgroundPicker.swift` (`ItemColorPanel`), `AppStore.backgroundPicker` / `openBackgroundPicker` / `setItemsBackground` |
| About UI | `Views/AboutView.swift` (AppKit window via `AppDelegate`, same path as Settings) |
| Item / collection Rename dialog | SwiftUI `.alert` + `TextField`; bump `.id` (`renameFieldID`) on every open |
| Window / canvas / sidebar drag (`NSDraggingSession`) | `Services/Drag/*`, `Views/Drag/*` (`WindowBackgroundDragView` + menus/drop/item-session/window-move; also sidebar chrome), `CanvasView` |
| Managed paste files / drag temps / Trash recycle | `Services/Persistence/PastedImageStore.swift` |
| Transient failure beep | `Feedback.somethingWentWrong` |
| Dock Trash drag sound | `Feedback.draggedToTrash` (system `drag to trash.aif`; on external `.delete`) |
| Unexpected failure log (+ optional beep) | `Feedback.report` |

Sandbox: **off** (`Scatter.entitlements`). SPM: `KeyboardShortcuts` for the global hotkey. System: `QuickLookUI` for Space preview; `QuickLookThumbnailing` for image/video tile posters.

## Persistence

- Path: `~/Library/Application Support/<folder>/state.json` (`AppIdentity.applicationSupportDirectory`). Installed app → `Scatter`; Xcode/dev → `Scatter Dev`. Separate libraries so both may run at once — no auto-copy between them (seed Dev manually if desired).
- Custom tile PNGs: `icons/<itemID>.png` sidecars (never inline in JSON). `LauncherItem.iconPNGData` is session memory only; write sidecar first, then update memory (`ItemIconStore`). Launch hydrate loads any existing sidecar (URL favicons and image/video posters). Media thumbs are generated on Finder ingest (`FileThumbnailEnricher` + `QLThumbnailGenerator`).
- ⌘V bitmap pastes: `pasted-images/Pasted Image MMM d at HH.mm.png` beside `icons/` (`PastedImageStore`; e.g. `Pasted Image Dec 7 at 21.39.png`; no year/seconds; collision suffix if needed). Tile `displayName` is the file stem. Ingested as a normal **file** item; removing the item (or its collection) moves the managed file to the system Trash via `NSWorkspace.recycle` (not a permanent unlink). Option-drag clone copies the managed file — if that copy fails, the clone is aborted (beep; never share one managed path across two tiles).
- Codable `AppState`; debounced save via `StatePersister` (cancelled debounce must not write; flush on quit). Save failures → alert, not silent ignore — except quit flush, which is `Feedback.report` only (`reportFailure: false`) because the process is exiting.
- Unreadable or undecodable `state.json` → rotate up to 3 backups, then starter seed, then a launch alert naming the backup (never replace the file silently). The main window shows at launch for that alert.
- One item that fails to decode is left out instead of failing the file. The original is backed up the same way and the launch alert gives the count (`AppState.Collection` decode, `StatePersister.LoadProblem`).
- One collection shell that fails to decode is left out the same way (lossy collections). Invalid `HexColor` in settings falls back to the default background; invalid item tile hex clears the swatch — neither fails `AppState` decode / seeds the library.
- Launch bootstrap: strip Open With from **app** items; recompute absolute `position` from `gridColumn`/`gridRow` (`StatePersister` + `SnapToGrid`); prune orphan `icons/<id>.png` and unreferenced `pasted-images/` files (`ItemIconStore.pruneOrphans`, `PastedImageStore.pruneOrphans`) only on a clean load — skip prune when `loadProblem` is set so bak restore can still recover skipped/replaced tiles’ sidecars.
- No auto-migration from other apps’ Application Support folders (including between `Scatter` and `Scatter Dev`).
- Unknown JSON keys are ignored on decode and dropped on next save.

### Domain model

```txt
AppState
  collections: [AppState.Collection]
  settings: AppState.Settings

AppState.Collection
  id, name, sortIndex, items: [LauncherItem]

LauncherItem
  id, kind(app|file|folder|url)
  bookmarkData?, urlString?, displayName
  gridColumn, gridRow             // source of truth; absolute CGPoint position is memory-only (applyCompressedPositions)
  paintedHeight                   // memory only; title-hugged tile height from displayName + settings (same refresh path)

  openWithBookmarkData?, openWithBundleIdentifier?
  backgroundColor?                // HexColor?; nil = clear
  applyTimeZone                   // default false; encoded only when true
  iconPNGData?                    // memory only; disk via icons/<id>.png (hydrated at launch)

AppState.Settings
  backgroundColor, sidebarColor   // window fill + sidebar chrome; HexColor w/ opacity
  iconSize, labelSize, titleLineLimit, gridSpacingHorizontal/Vertical
  emptyRowHeightFactor            // empty-row pitch vs max-reserved full row; see SnapToGrid
  selectedCollectionID?, sidebarWidth, windowWidth/Height
  timeZoneIdentifier?             // IANA; nil = system
  launchAtLogin
```

Defaults and clamps live in `AppState.Settings.default`, `TileMetrics`, `WindowMetrics` (window mins; sidebar, splitter, canvas), and `SnapToGrid` — do not duplicate numbers here.

### First-launch seed

When `state.json` is missing, unreadable or undecodable (after backup), or has **zero collections**: collection **Apps** with Finder + Safari (`StatePersister.makeStarterState`). Existing collections (even empty of items) are kept.

## UX contracts

### Window / chrome

- Main window: dark nonactivating `NSPanel` (`LauncherWindow`). Show with `makeKeyAndOrderFront` + `orderFrontRegardless` — **never** `NSApp.activate` on the main path (previous app keeps the menu bar). `.moveToActiveSpace` on show. Settings and About are normal activating `NSWindow`s above the panel (`presentAuxiliaryWindow` → SwiftUI `fittingSize`); Settings is content-height with `SettingsView.maxContentHeight` / screen clamp (scrolls if taller). Do not raise the main panel while either is visible. Stay `.accessory` always (`LSUIElement`) — no Dock icon, no App menu ownership. No `orderFrontStandardAboutPanel`.
- Close traffic light only; resizable; no Dock miniaturize. Content size persisted; each show centers on the **display under the mouse**.
- Layout: left collections sidebar + right canvas. Overflow chevrons when clipped → expand to fit (`CanvasView+Overflow`); the same expand runs after a canvas drop that leaves tiles past the edge. Empty canvas drag moves the window; empty right-click → Add… / Layout: Insert Column to the Left · Delete Row · Delete Column (cell under pointer via `hitTestCell`). Item Layout: Insert Row Above · Insert Column to the Left. Insert column only when an item sits on/right of that column (`canInsertEmptyColumn`); delete only a fully empty row/column that would shift (`canDeleteEmptyRow` / `canDeleteEmptyColumn`).
- Sidebar: drag-reorder collections (`sortIndex`); New Collection is sidebar context only; Rename/Delete target the **context-menu row**, not necessarily the selected collection. Last collection cannot be deleted. Deleting a collection that has items asks first (no undo); an empty one goes at once. Deleting the **open** collection clears the same transients as a collection switch (`clearCollectionSwitchTransients`). Row label ink uses `NSColor.contentInk` on `sidebarColor.nsColor.compositing(over: backgroundColor.nsColor)`.
- Appearance prefs in Settings (window + sidebar colors with opacity, icon/title size & lines, column/row spacing between tiles, empty-row height factor). Color wells reset via context menu to `AppState.Settings.default`. Visual target: dark sidebar + icon tiles, not a settings dashboard. Label contrast on painted fills: `NSColor.paintedSurface` + `primaryContentColor` / `secondaryContentColor` / `contentInk` (`SurfaceContrast.swift`). `HexColor` is persistence only (`.nsColor` / `.color` at the edge; hex codec in `NSColor+Hex.swift`). Tile titles: item swatch over canvas `backgroundColor`. Item **Background…** opens transient `backgroundPicker` with a non-empty target ID set (`openBackgroundPicker`; paint via `setItemsBackground`): preset swatches plus the same SwiftUI `ColorPicker` well as Settings (one shared `NSColorPanel`). Palette chrome follows canvas `nsColor.isLightBackground`; position centers under the layout-anchor tile (lowest id in the session set; flips above when it will not fit). Tile tap calls `ItemColorPanel.prepareActivation` (1×1 activating host only — do not move the Colors frame; Settings and the tile well share it).

Details: `AppDelegate`, `MainWindowView`, `WindowBackgroundDragView`, `CollectionSidebar`, `CanvasView+Overflow`.

### Launching

- Open via `ItemOpener` / `ItemURLResolver` only. Bookmarks via `MinimalBookmark` (`.minimalBookmark`; no security scope). File/app/folder resolve prefers bookmark over `urlString` when the bookmark target still exists on disk (moved target vs replaced file at the old path); if the bookmark path is missing, fall back to an existing `urlString` path. HTTP(S) uses `urlString`. Refresh stale bookmarks through `AppStore.refreshStaleBookmarks`.
- **Apps:** Open With does not apply; always open the app itself. Prefer `/usr/bin/open` when no TZ; TZ via `NSWorkspace` + inherited env merge (never `["TZ": …]` alone). Inject both `TZ` and `__XPC_TZ` (same IANA id) so XPC helpers / WebKit get the zone after libxpc strips the `__XPC_` prefix.
- Nest `beginExternalLaunch` / `endExternalLaunch` around open and Reveal so activation does not re-raise mid-handoff. Hide on confirmed success when dismiss-on-open — not before LS/`open` accepts.
- Canvas selection is one set (`selectedItemIDs`). Cardinality drives UI: **0** none; **1** single (`selectedItemID` helper — Return / arrows / Space / drag); **2+** multi (context menu Background… / Move / Remove; no in-canvas drag; open/arrows/Space/type-to-search off). Singleton survives open/reveal and hide/show; multi clears on hide. Collection switch and empty-canvas click clear the set.
- Selected **canvas** tiles draw an accent ring only (`3.5`; no fill wash). Click / arrows set membership; drag and right-click / item context menus do not — the menu target is the tile under the pointer. Return / Space with no (or stale) singleton adopt the tile under the pointer when any (`ensureCanvasSelectionFromPointer`); otherwise beep. Off while multi-selecting.
- Missing target or missing Open With app → alert; do not call `NSWorkspace`. An app launch that LS / `open` accepts is success, even if the app exits at once. The stay-alive check and the quarantine advice apply only when the bundle carries a quarantine flag macOS has not approved: `ItemOpener` (advise-only; never clear xattrs; launch-only).
- Time zone injection is opt-in: item `applyTimeZone` **and** a valid Settings IANA id. Toggle lives under the item context **More** submenu (`Time Zone` / `Time Zone (City)` when Settings has an IANA id).

| Input | Contract |
|-------|----------|
| Click | Sole-select clicked tile (`selectedItemIDs = {id}`) then primary open; hide **only on success**. Option keeps window. Same when prior selection was multi |
| Return (canvas) | Primary open for sole `selectedItemID`; always hide on success. ⌘Return = Reveal (same as ⌘-click; Option keeps). Missing/stale selection → adopt pointer-hit tile when any; else beep. Off while multi |
| Return (search) | Open highlighted hit; ⌘Return = Reveal; Option keeps window |
| Space (canvas) | Quick Look for sole `selectedItemID` when previewable (`QLPreviewPanel`). Apps/files/folders: on-disk file URL. URL tiles: temp `.webloc` (same as Finder page preview). Missing/stale selection → adopt pointer-hit tile when any; beep if still unusable. **keyDown** shows non-key peek immediately and starts `stickyCommitWindow` (0.5s; Finder threshold undocumented): release in that window → sticky; hold past it → dismiss on keyUp. Sticky + Space closes. Never type-to-search. Off while multi / search / blocking UI. KeyUp handled even if QL is key |
| Item context Quick Look | Apps / files / folders / URLs (with Reveal for non-URLs). Sticky immediately via `AppStore.showQuickLook` for the pointer-hit tile — same resolve as Space (beep if missing); no hold timing; does not change canvas selection |
| ⌘-click | Sole-select then Reveal in Finder (no-op for URLs); hide on success (Option keeps). ⌘ wins over Shift |
| Shift-click | Toggle membership in `selectedItemIDs` only (no open). Mouse-only multi-select — no **Select…** menu. Demotes to single UI at count 1; empty at 0 |
| Escape | `handleMainWindowCancel` — gated while blocking alerts, rename/new alerts, palette, multi-select (clears set), search (search clears overlay only). Shared Colors window first (close panel + palette, keep launcher); do not hide under a still-open Colors window |
| ⌘↑ / ⌘↓ / wheel | Prev/next collection when not searching (and not blocked); wraps. Physical wheel direction independent of Natural Scrolling (`CollectionWheelMonitor`) |
| ⌘1–9 | Jump to collection N (not searching) |
| ⌘, | Settings |
| ⌘V | Same ingest as drop onto current collection (beep if empty); when the pasteboard has no file/URL payload, a raw bitmap is saved under `pasted-images/` and added as a file item; while searching, paste goes to the search field |
| Arrows | If sole canvas selection is nil or not on the open collection, select the top-left tile (`gridRow` then `gridColumn`). Otherwise axis-preferring grid neighbor (`nearestOnAxis`: same row for ←/→, same column for ↑/↓, then along-axis distance — not Euclidean diagonal). Off while multi. Search moves search highlight only — never canvas selection |
| Type | Search overlay over **all** collections’ `displayName` (letters/digits/`.`/`-`/`_`; not Space) |
| Delete / ⌫ | **Never** removes canvas items (UI-only Remove) |

### Search

- Explicit session; empty query keeps overlay. Results A–Z across collections; canvas underneath unfiltered.
- Optional EN↔RU layout translit when Russian input is installed and query length > 1 (`SearchLayoutTranslit`).
- Highlight is `searchSelectedItemID` only — solid `selectedContentBackgroundColor` fill (no stroke / wash); labels use `alternateSelectedControlTextColor` (Finder list selection pair). Unselected hit rows use item `backgroundColor` when set; those labels use `NSColor` content colors over the painted swatch on the material plate. Exit via Escape / dim click / hide / collection switch / Settings (starting search clears multi canvas selection).

### Layout / ingest

- Canvas item drag uses AppKit `NSDraggingSession` (system translucent preview can leave the window). Pasteboard always carries a private internal item id (`ItemDragPasteboard`). Tiles are display-only; `WindowBackgroundDragView` owns click vs drag (4pt threshold), begins the session, and is the canvas drop destination. First persistence write is `finalizeItemPlacement` (move) or `copyItem` (Option). Drop commits with `SnapToGrid.placeReplacing` (text-insert on the landing row: occupants shift right with no wrap, including past the canvas edge; see that type). After a successful canvas drop, expand the window to fit clipped tiles (same path as the overflow chevron). **Option is evaluated at drop** (may change mid-drag): no Option → move (hide source while dragging); Option → copy (source stays visible; clone + managed-paste/icon sidecars only at commit). Cancel (Escape / no accepting destination) writes nothing. Sidebar rows use `InternalItemDropTarget` for cross-collection move/copy (hover via `itemDragHoverCollectionID`). Hover and commit target the collection whose row contains the dragged item’s **icon center** (AppKit screen frames + `collectionID(atScreenPoint:)` / `itemDragSidebarTarget`), not the cursor — same probe as canvas cell targeting. Crossing onto another collection clears canvas selection; drop switches to that collection via `selectCollection` (same cleanup as a sidebar click). Drop target (pale grid + dashed frame) only while the item’s **icon center** is inside the snap lattice (`SnapToGrid.dragGridFrame` / `iconCenter(forTileOrigin:)`) and not over another collection; outside the lattice with no sidebar target — canvas rejects and release leaves the item in place (no nearest-cell snap). Landing cell is the pale cell that contains that icon center (`SnapToGrid.cell(for:)`). The same grid (no dashed cell) shows while a Finder or browser drag is over the canvas, including over tiles. While the dashed drop target is visible, the canvas also draws a pale grid of those snap cells (`SnapToGrid.dragGridLines`; same compressed row pitch, lines shifted by half the column and row spacing so tiles read centered). The full tile slot is centered in that pale cell. The dashed frame is the dragged tile’s painted size, top-aligned in that slot, and clamped to the cell when the cell is smaller. Single-item canvas drag only; multi-select (`selectedItemIDs.count >= 2`) suppresses reposition drag (past the 4pt threshold, mouseUp is a no-op — not sole-select/open).
- **External drag** (outside Scatter; kinds and pasteboard — `ItemDragPasteboard`, `ItemURLWebloc`, `PastedImageStore`): never advertise `.move`. Option outside the window is a no-op. Successful external **copy** leaves the tile in place. Dock Trash ends with `.delete` → `removeItems` (tile only for non-owned targets).
  - **App:** private id only; outside mask `[.delete]` only (Finder slide-back — no bundle copy/alias).
  - **File / folder (non-managed):** resolved `fileURL`; outside mask `[.copy, .delete]`.
  - **Managed pasted image:** at drag start, temp under `temporaryDirectory` / `scatter-paste-<uuid>/` (`PastedImageStore.makeDragTempCopy`): copy when under `dragTempSymlinkMinByteCount` (1 MiB); at/above that prefer symlink to the owned file, then copy fallback (a consumer that follows the symlink and writes can mutate the owned App Support file). Pasteboard `fileURL` is that temp path — **never** the live Application Support path. Outside mask `[.copy, .delete]`. Temp folder kept until the **next** item drag starts, a 5-minute safety cleanup (`dragTempSafetyCleanupDelay`), or quit (`WindowBackgroundDragNSView.flushAllDragTempsForTerminate`) — not a short post-drop timer (Finder “Keep Both” still needs the source). On remove / Dock Trash / delete collection: `NSWorkspace.recycle` the owned `pasted-images/` file (system Trash).
  - **URL:** at drag start, eager temp `.webloc` under `temporaryDirectory` / `scatter-webloc-<uuid>/` (`fileURL`; name from `displayName`; extension hidden; favicon via `NSWorkspace.setIcon` when available) plus `public.url` / `public.url-name` / `WebURLsWithTitlesPboardType`; outside mask `[.copy, .delete]`; same deferred temp cleanup as pasted-image drag temps (including quit flush). Unresolved URL → private only + `[.delete]`.
- Empty **rows** compress (pitch = max-reserved full row × `emptyRowHeightFactor`); non-empty rows use max `LauncherItem.paintedHeight` in that row + vertical spacing (`SnapToGrid.RowPitches`). `paintedHeight` is memory-only (like `position`), refreshed in `applyCompressedPositions` from `displayName` + settings (title lines used, capped by `titleLineLimit`) — not remeasured on drag. Empty **columns** do not compress. Consecutive empty rows are preserved (not collapsed on relayout). Rename / web title enrich / settings metrics re-run `applyCompressedPositions`. Insert/delete row·column on `AppStore` + `SnapToGrid` (`canInsertEmptyRow` / `canInsertEmptyColumn` / `canDeleteEmptyRow` / `canDeleteEmptyColumn`; empty-canvas menus resolve the cell with `hitTestCell`, which also covers columns past the on-canvas lattice after a shift-past-edge drop).
- Drop / ⌘V / Add… share `CanvasView+Ingest.commitIngest`. A multi-item batch keeps its pasteboard order on the grid. When `CodeWorkspaceAppLocator.installedApplications` is non-empty: **folders** and **editor-openable files** (not `*.code-workspace`) get **Default** (unset Open With) plus one button per installed editor (Finder `FileDisplayName`; `(default)` marks the LS/Finder handler for the dropped item(s), not the global `*.code-workspace` type default — assigns that app); if any need it, the **whole batch** waits — Cancel discards all. Present via `OpenChoiceAlert` as a sheet on `LauncherWindow` (`NSAlert.beginSheetModal`) — title uses on-disk last path component (keeps file extensions); single-item sheets set `NSAlert.icon` to the file/folder icon; same display as the launcher; SwiftUI `.alert` truncates long button stacks on macOS; avoid app-modal `runModal` (wrong screen + show/dismiss lag for `.accessory`). Chosen editor missing mid-confirm → ingest-failure alert; items not added (resolve once before any insert; never partial batch). Editor-openable = extension/basename allowlist, else text-family UTI, else (extensionless only) light content sniff — `EditorOpenableDetector`. Non-editor files (images, PDFs, archives, …), `*.code-workspace`, apps, and URLs skip the dialog (workspaces added with no Open With; other skips ingest with Open With unset). No installed editors → all files/folders ingest with Open With unset (no dialog). Hiding the window clears `pendingDrop`. After add, **image** and **movie** files get an async Quick Look poster (`FileThumbnailEnricher`): center-cropped square (aspect fill), never upscaled past the source shorter edge / `maxIconPixels`; failure leaves the system file icon. Cancelled on remove / hide (same as favicon enrich).
- ⌘V bitmap fallback (only when `PasteboardIngest.read` is empty): PNG / TIFF / `NSImage` → PNG under `pasted-images/` (`PastedImageStore`), then same file ingest + thumbnail path. Not used for Finder/browser drop. Remove item / delete collection recycles the managed file to the system Trash; Option-drag duplicate copies it (abort + beep if the copy fails — never share the managed path).
- Web links: http(s) only; no Open With dialog. URL **drag** may pre-set Always Open in the non-default frontmost browser (`BrowserLocator`). ⌘V: if the general pasteboard has a URL **and** `com.apple.linkpresentation.metadata`, treat source as Safari and pre-set Always Open in Safari when it isn’t the system default (`PasteboardIngest` + `BrowserLocator.nonDefaultSafari`); otherwise leave Open With unset. Add… leaves Open With unset. Favicon/title enrichment capped and cancelled on remove/hide (`WebLinkEnricher`).
- Multi-select (`count >= 2`): context menu Background… / Move / Remove (Background applies the same swatch to all selected via `setItemsBackground`; palette centers below the lowest selected tile when it fits); Shift-click toggles membership; plain click sole-selects and opens; empty click / Escape / hide / collection switch / search / Settings clear as above; no in-canvas drag.

### Open With

- Files / folders / URLs only. Resolution: per-item bookmark → bundle id → system default if unset. A saved Open With path must still be an **app bundle** on disk (`OpenWithResolver.applicationExists` — not a bare file). Set but unresolved → missing-app alert (**no** silent fallback).
- Context primary: `Open` or `Open in {App}` when `hasOpenWith`. Clear Open With restores `Open`.
- Files/folders: Finder-like **Open With** only — system default for the item (`Name (default)`), then other `CodeWorkspaceAppLocator` editors, then **Other…** (`OpenWithPanel` with optional Always Open in). No Always Open in submenu for files/folders. URLs: **Open With** and **Always Open in** both use https default (`Name (default)`), then other `BrowserLocator` browsers, then **Other…**. Discovery / seed lists: `CodeWorkspaceAppLocator` / `BrowserLocator` (do not duplicate). Context Open / Reveal / Open With use `LauncherOpen.WindowPolicy.alwaysDismiss` — Option does **not** keep the window (unlike canvas click / Return / search, which use `.respectOption`).
- App items: no Open With UI, badge, or storage (`setOpenWith` refuses).

### Menu bar

- Same status symbol (`square.grid.2x2`) for installed and dev; Xcode/dev uses a red non-template image. Left click / hotkey: show / hide-if-front / raise-if-buried; if Settings or About is open, or a Quick Look session is active, dismiss those and the launcher (no raise/flash). Right click: Quick Access (collections by `sortIndex`, items A–Z), then Show Scatter, Settings, About, Quit. About is an AppKit window (`AboutView`) managed like Settings. Open Settings/About from the status item (no App menu — stay `.accessory`). Default hotkey ⌥⌘Space (`KeyboardShortcuts.Name.toggleApp`). Quick Access opens keep the window open (`alwaysKeep`). AppIcon regenerated via `scripts/generate_icons.swift`.

### Login item

`SMAppService` only on Settings toggle or `--register-login-item` (`scripts/install.sh`). Cold launch does not register/unregister. Mirror status into `launchAtLogin` when Settings appears (`.enabled` / `.requiresApproval` → on; not registered → off); show a caption while `.requiresApproval`; revert preference on toggle failure (`LoginItemManager`).

## Build / run

```bash
xcodegen generate
xcodebuild -scheme Scatter -configuration Debug -derivedDataPath build build
open "build/Build/Products/Debug/Scatter Dev.app"
scripts/test.sh   # ScatterTests (SnapToGrid, PasteboardIngest, AppState decode, ItemURLResolver, ItemOpener, OpenWithResolver, EditorOpenableDetector, PastedImageStore, StatePersister backup logic)
```

Daily build (release identity `com.kakabaev.scatter`): `scripts/build.sh` bumps `CURRENT_PROJECT_VERSION` in `project.yml`, then → `build/stable/.../Install/Scatter.app`. Install to `~/bin` and relaunch: `scripts/install.sh` (runs build, then copy + restart).

Xcode Debug / Release / Profile → dev identity (`Scatter Dev`). Do not override `PRODUCT_NAME` on the `xcodebuild` command line (breaks the KeyboardShortcuts resource bundle). Signing: automatic Apple Development for team `SCLWX5B849`; sandbox stays off. Swift: language mode `6.0` with `SWIFT_STRICT_CONCURRENCY = complete` in `project.yml`.

## Extension hooks

When changing behavior:

1. Update this `SPEC.md` in the same change set (contracts/invariants only — point at source for mechanics).
2. Prefer extending `AppStore` mutations over scattering side effects in views.
3. Keep first-launch starter seed simple; do not quietly re-import from other apps (or from `Scatter` ↔ `Scatter Dev`).
4. Keep drag free-form visually; drop via `placeReplacing` (no separate Snap to Grid command).
5. After Swift edits, build with `xcodebuild` before claiming done.
6. Product display name in UI/copy comes from `AppIdentity.displayName` — do not bake the name into type/symbol identifiers.

## Gotchas (non-obvious)

Cross-cutting traps only — local workarounds live as comments on the code.

- SwiftUI `Settings` scene is an `EmptyView` stub — Settings and About are AppKit-only (`AppMain`, `AppDelegate` + `settingsRequestID` / `showAboutWindow`).
- Key / Escape / wheel monitors run only while `LauncherWindow` is key and not blocked by alerts, rename, or Open With choice (`KeyMonitor`, `CollectionWheelMonitor`, `handleMainWindowCancel`). The alert half of that gate is `AppStore.isPresentingBlockingUI` — add new alerts there.
- The canvas right-mouse monitor sees every right-click in the window, not only ones that reach a tile. Item and empty-canvas menus stand down under the search overlay and alerts, and inside the palette rect (`itemContextMenuBlockedRects`).
- Pasteboard: present but all-missing file / `code/file-list` paths → empty ingest (beep); do not fall through to http(s) text (`PasteboardIngest`). Bitmap ⌘V fallback runs only after that empty result — never instead of a file/URL payload (`CanvasView+Ingest.pasteFromClipboard`).
- External drag of a managed paste must not put the live `pasted-images/` path on the pasteboard — Dock Trash can destroy that path outside our `recycle` path. Use the size-gated temp link/copy (`PastedImageStore.makeDragTempCopy`). Symlinked large temps still point at `pasted-images/`; a consumer that follows and writes can mutate the owned file. Do not subclass `NSFilePromiseProvider` in Swift (unimplemented `init()` crash); URL weblocs are eager temp files (`ItemURLWebloc`).
- Drag preview uses a custom `NSDraggingImageComponent` key (`itemDragImageComponentKey`), not `.icon` — Finder’s Desktop hover replaces the standard icon component via `updateDraggingItemsForDrag`.
- Launch opts out of `NSMenuEnableActionImages` so Quick Access stays text-only; context menus force image visibility via `preferredImageVisibility` (`WindowBackgroundDragNSView.forceMenuImageVisible`) on macOS 26+.
- Quick Look `makeKey` activates the app; `applicationDidBecomeActive` / `bringMainWindowToFront` (and other raise paths) must stand down while `QuickLookPreview.isSessionActive` or the launcher `orderFrontRegardless` flashes/dismisses the panel. `bringMainWindowToFront` also no-ops while Settings / About is visible (including QL `onSessionEnd`) so the panel never buries those windows. Tile `ColorPicker` keys `ItemColorPanel`’s 1×1 host so Colors can paint; `raiseMainWindowIfVisible` skips while `ItemColorPanel.isPresenting`; `bringMainWindowToFront` must not skip Colors or show-after-hide never appears. Escape / `hideMainWindow` call `ItemColorPanel.dismiss`.
- Space Quick Look: keyUp must run even when QL is key (`MainWindowView`); sticky Space keyDown also bypasses the launcher-key gate so close goes through `AppStore.handleSpacePreviewKeyDown` (QL delegate swallows that Space). Sticky `makeKey` is deferred so raise paths do not fight the press (`QuickLookPreview.commitSticky`). Immediate peek + sticky-commit timing live on `QuickLookPreview` (also UX **Space** row).
