# Scatter — Agent Spec

Machine-oriented product/engineering context for future development iterations.
Do not treat as end-user documentation.

**How to use this file:** Treat sections below as contracts and invariants. For algorithms, constants, and UI wiring, open the cited source — do not re-copy those details here.

**When sections overlap:** [Must never](#must-never) → canonical UX subsections (Selection, Open With) → [Gotchas](#gotchas-non-obvious) → cited source.

**Last reviewed:** 2026-12-31

**Contents:** [Must never](#must-never) · [Glossary](#glossary) · [Identity](#identity) · [Goals](#goals) · [Non-goals](#non-goals) · [Architecture](#architecture) · [Persistence](#persistence) · [UX contracts](#ux-contracts) · [Build / run](#build--run) · [Extension hooks](#extension-hooks) · [Gotchas](#gotchas-non-obvious)

## Must never

- Activate the app (`NSApp.activate`) on the main launcher show path; stay `.accessory` (no Dock icon / App menu).
- Request App Management TCC, use `.withSecurityScope` on targets, or rewrite other apps’/files’ bundles.
- Give apps Open With UI, badge, or storage; never export app bundles on external drag.
- Persist free-form drag mid-flight — commit only via `SnapToGrid.placeReplacing` (multi: `placeGroup`; no separate Snap to Grid command).
- Put a live `pasted-images/` path on the pasteboard — always `PastedImageStore.makeDragTempCopy`.
- Share one managed paste file across two tiles (Option-clone must copy; ingest of an existing `pasted-images/` file copies it too — `PasteboardContents.owningManagedPastes`; Locate… onto an existing managed paste copies it too — `AppStore.relinkItem`; abort + beep on failure).
- Treat `pasted-images/` itself as a managed paste, ingest it as a tile, or recycle that directory (`PastedImageStore.isManaged` is a file *under* the folder; Locate / ingest / drop refuse `pasted-images/` and Application Support as tile targets).
- Silently replace an unreadable `state.json` — rotate backup, seed, alert (main window shown for that alert). Hide does not dismiss that alert; a missing `state.json` beside `state.json.bak*` is still a load problem, not a first launch. If the backup cannot be made, leave `state.json` in place and do not write over it.
- Auto-migrate or copy libraries between `Scatter` and `Scatter Dev`.
- Remove canvas items with Delete / ⌫ (UI Remove / Dock Trash only).
- Fall through pasteboard file-path failure into http(s) text ingest (`PasteboardIngest`).

## Glossary

| Term | Meaning |
|------|---------|
| Tile / item | A `LauncherItem` on the canvas (`app` / `file` / `folder` / `url`) |
| Grid / cell | Logical layout: a cell is one (column, row) address (`SnapToGrid.Cell`, `gridColumn`/`gridRow`) — never a rect |
| Cell rect | A cell’s on-screen rect: column width × row pitch, gutter (`gridSpacing*`) included, shifted half a gutter up-left of the tile (`dragGridLines` edges) |
| Tile rect | A tile’s own rect inside its cell rect, gutter excluded |
| Drag grid | Hairlines drawn over the canvas during a drag, outlining cell rects (`dragGridLines`, `showsDragGrid`). Its outer rect is the **drag grid area** (`dragGridArea`) — a canvas drop needs the grabbed icon center inside it |
| Source / landing cell | Where a dragged tile starts / will end up (`resolveLanding`, `groupLanding`) |
| Drop target | Dashed rect marking a landing cell: its cell rect inset by half the gutter (`dropTargetFrame`, `groupDropTargetFrames`) |
| Grid bounds | Last column / row a drop or auto-place can reach — a cell, not a rect (`gridBounds`, `placementGridBounds`) |
| Collection | Named sidebar group; items belong to exactly one |
| Managed paste | Bitmap ⌘V stored under `pasted-images/`; Scatter owns the file (recycle on remove) |
| `placeReplacing` | Single-tile drop commit (`SnapToGrid+Placement`; rules in its doc comment) |
| `placeGroup` | Multi-tile canvas drop commit (`SnapToGrid+Placement`; rules in its doc comment) |
| `loadProblem` | Launch decode / skip issue; skips orphan prune so bak restore can recover sidecars |
| `Surface` | Painted fill content sits on, in the `\.surface` environment; its luminance picks the light or dark `SurfacePalette` of ink / chrome colors (`SurfaceContrast`) |
| `alwaysDismiss` / `alwaysKeep` | Open/Reveal window policy (`LauncherOpen.DismissPolicy`) — Option keep does not apply under `alwaysDismiss` |
| Blocking UI | Alerts / sheets gated by `AppStore.isPresentingBlockingUI` (key monitors stand down) |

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
- Drag tiles out to Finder / other apps / Dock Trash (kind-specific pasteboard; apps: Trash-remove only — see [Must never](#must-never)).
- Grid-based positions: free-form drag preview; drop commits via `placeReplacing` (see [Must never](#must-never)).
- Per-item **Open With** for files, folders, and URLs only — never apps; no global Settings default. See [Open With](#open-with).
- First-launch starter seed: **Apps** with Finder + Safari when the store is empty / undecodable / missing.

## Non-goals

- Spotlight / whole-disk / top-level search directory
- Sparkle / update checking
- Licensing / monetization / registration
- Windows / iOS / multi-platform
- **Modifying, updating, deleting, or managing other apps/files** — launch-only (TCC / security-scope / bundle rewrite: see [Must never](#must-never))

## Architecture

C4 diagrams (Structurizr DSL): [`docs/architecture/workspace.dsl`](docs/architecture/workspace.dsl). Render notes: [`docs/architecture/README.md`](docs/architecture/README.md). Contracts below still win if a diagram drifts.

```txt
AppDelegate (NSStatusItem, nonactivating NSPanel main window, hotkey)
  └─ AppStore (@MainActor @Observable) — single source of truth
       ├─ Services/Persistence (state.json + icon/paste sidecars)
       ├─ Services/Web (favicon + title enrichment)
       ├─ Services/Open (LauncherOpen facade → ItemOpener / resolvers)
       └─ SwiftUI: MainWindowView, SettingsView, AboutView
```

Paths below are under `Scatter/` unless noted.

**Where truth lives** (extend these rather than inventing parallel paths):

| Concern | Start here |
|---------|------------|
| Identity / Application Support / private drag UTI | `App/AppIdentity.swift` |
| Windows, status item, visibility | `App/AppDelegate.swift`, `App/LauncherWindow.swift` (`shared` / `visible` / `isKey`) |
| State mutations + transient UI session | `App/AppStore*.swift` |
| In-flight canvas drag session (ghost/dim, collection row frames, hit-testing, hover) | `Views/Drag/ItemDragSessionController.swift` (off `AppStore`) |
| Persistence / seed / backups / sidecars / `.scatterlib` | `Services/Persistence/*` (`LibrarySnapshot`, `SnapshotRestoreAlert`) |
| Domain types | `Models/LauncherItem.swift`, `Models/AppState.swift` |
| Color persistence (sRGB channels; JSON hex) | `Models/HexColor.swift` |
| Paint contrast / compositing | `Services/SurfaceContrast.swift` |
| Item create from URL | `Services/LauncherItemFactory.swift` |
| URL tile labels / site title rewrites | `Services/Web/WebDisplayName.swift`, `Services/Web/WebTitleRewrite.swift` |
| Launch-only bookmarks (no security scope) | `Services/MinimalBookmark.swift` |
| Open / reveal / Open With | `Services/Open/*`, `Views/ItemMenus/LauncherItemMenus+OpenWith.swift` |
| Item context menus (grid, names, Recent) | `Views/ItemMenus/LauncherItemMenus.swift` |
| Drop / paste / Add… ingest | `Views/Canvas/CanvasView+Ingest.swift`, `Views/NameList/NameListView+Ingest.swift`, `Views/ItemMenus/LauncherItemMenus.swift` (Paste / Copy Link), `Services/PasteboardIngest.swift`, `Services/Persistence/PastedImageStore.swift` |
| ImageIO header (pixels, type, DPI) | `Services/ImageHeaderReader.swift` |
| Grid / placement / overflow | `Services/SnapToGrid.swift` (+ `SnapToGrid+Placement.swift`), `Views/Canvas/CanvasView+Overflow.swift` |
| Canvas arrow neighbor | `Services/CanvasArrowNavigation.swift` (`AppStore.moveCanvasSelection`) |
| Name list projection | `Views/NameList/*`, `Services/NameListNavigation.swift`, `Services/NameListMetrics.swift` |
| Sidebar views | `Views/Sidebar/*` |
| Sidebar row height / spacing (collections + Recent) | `Services/SidebarRowMetrics.swift` |
| Sidebar Recent list | `App/AppStore+Recents.swift`, `Views/Sidebar/RecentItemsSection.swift`, `Services/RecentListMetrics.swift` |
| Tile / window metrics | `Services/TileMetrics.swift`, `Services/WindowMetrics.swift` |
| Type-to-search | `Views/SearchOverlayView.swift`, `App/AppStore+Search.swift`, `Services/SearchLayoutTranslit.swift` |
| Quick Look (Space) | `Services/QuickLookPreview.swift`, `App/AppStore+QuickLook.swift`, `App/LauncherWindow.swift` |
| Collection wheel | `Views/CollectionWheelMonitor.swift` |
| Icons / Open With badge | `Services/IconProvider.swift`, `Views/LauncherItemIconView.swift` |
| Icon render scale / saved icon size | `Services/IconMetrics.swift` |
| Web favicons | `Services/Web/*`, `Services/Persistence/ItemIconStore.swift` |
| Image / video tile thumbs | `Services/FileThumbnailGenerator.swift`, `Services/FileThumbnailEnricher.swift` |
| Settings / About | `Views/SettingsView.swift`, `Views/AboutView.swift` (AppKit via `AppDelegate`) |
| Item Background… / Colors panel | `Views/ItemBackgroundPicker.swift`, `AppStore.backgroundPicker` / `setItemsBackground` |
| Rename dialogs | SwiftUI `.alert` + `TextField`; bump `.id` (`renameFieldID`) on every open |
| Window / canvas / sidebar drag | `App/LauncherWindow.swift` (`trackUserMove`), `Services/Drag/*`, `Views/Drag/*`, `Views/Canvas/CanvasView+Drag.swift`, `Views/Sidebar/SidebarView+ItemDrop.swift` (`SidebarItemDropSurface`) |
| Canvas item tooltips | `Views/Canvas/CanvasItemToolTip.swift`, `Services/ImageHeaderReader.swift`, `WindowBackgroundDragView` (`itemFrames` / `itemToolTip`) |
| Feedback (beep / Trash sound / report) | `Services/Feedback.swift` (`somethingWentWrong`, `draggedToTrash`, `report`) |

Sandbox: **off** (`Scatter.entitlements`). SPM: `KeyboardShortcuts`. System: `QuickLookUI`, `QuickLookThumbnailing`.

## Persistence

- Path: `~/Library/Application Support/<folder>/state.json` (`AppIdentity.applicationSupportDirectory`). Installed → `Scatter`; Xcode/dev → `Scatter Dev`. Separate libraries (no auto-copy: see [Must never](#must-never)).
- Custom tile PNGs: `icons/<itemID>.png` sidecars (never inline in JSON). `iconPNGData` is session memory only — write sidecar first (`ItemIconStore`). Launch hydrate loads existing sidecars. Media thumbs on Finder ingest (`FileThumbnailEnricher`).
- ⌘V bitmaps and Screenshot UI file-promise drops: `pasted-images/` beside `icons/` (`PastedImageStore`). Keep the pasteboard’s original encoded image (JPEG / GIF / HEIC / WebP / PNG / …) when those bytes are still present; TIFF-only pixels become PNG. Filename is `Pasted Image <stamp>[ N]` plus `@<scale>x` when ImageIO DPI/72 rounds to ≥ 2 (`@2x` at 144 DPI), then the extension — any saved type, not PNG-only. Missing DPI → no scale suffix. New tiles use that filename stem **without** the `@Nx` suffix (`LauncherItemFactory`). Stored `displayName` loads as saved. Option-clone copies keep that extension and recompute the suffix from the source file. Normal **file** items; remove / delete collection → `NSWorkspace.recycle` (not unlink) of a managed resolve URL **and** a managed `urlString` (bookmark may have followed Trash). Option-clone / Locate of managed paste: see [Must never](#must-never). Icon sidecars are removed after a successful persist of the removal.
- Codable `AppState`; debounced save via `StatePersister` (cancelled debounce must not write; flush on quit). Save failures → alert — except quit flush (`Feedback.report` only). Bootstrap writes (seed / refresh, at launch or after restore) surface via `bootstrapSaveFailed`; **Save Snapshot…** aborts with an alert when its flush fails.
- Unreadable / undecodable `state.json`: see [Must never](#must-never) (rotate up to 3 backups, starter seed, launch alert naming the backup). If an older slot cannot shift, the backup goes to a unique `state.json.bak.<uuid>` — never over the newest backup. If the backup itself fails, keep the original `state.json` and do not seed or rewrite over it; later saves retry the backup and refuse to write while it still fails. Missing `state.json` with any `state.json.bak*` present is a load problem (alert, keep bak), not a first launch. Load / save failure alerts survive hide until the user acknowledges them.
- One bad item or collection shell is skipped (lossy); same backup + launch alert with count. Invalid settings `HexColor` → default background; invalid item hex or zero-alpha item hex → clear swatch — neither fails decode / seeds.
- Launch bootstrap: strip Open With from **app** items; move negative or shared grid cells to free ones (`SnapToGrid.resolveInvalidCells`); recompute `position` from `gridColumn`/`gridRow`. Rewrite `state.json` only when a stored field changed or after a load problem whose backup succeeded — never for `position` alone (memory-only). Prune orphan icons / unreferenced pastes only on clean load (skip prune when `loadProblem`). Prune also keeps sidecars referenced by any `state.json.bak*` (raw JSON ids / file paths) and is skipped while a backup cannot be parsed or the support directory cannot be listed — the launch after a load problem looks clean.
- Unknown JSON keys ignored on decode, dropped on next save.
- **Library snapshot (`.scatterlib`):** zip of `state.json` + `icons/` + `pasted-images/` + `manifest.json` (`format`, `source` dev|prod, `createdAt`). Omit `state.json.bak*`. `LibrarySnapshot` export/restore; export and restore's unzip/validate run off the main thread; restore's stage-swap runs on the main actor, then `StatePersister.reloadFromDisk` (cancel pending save right before the swap — never flush stale memory over the restore). Validation requires at least one decodable collection, rejects any symlink or special file in the unpacked archive, and refuses archives over `LibrarySnapshot.maxRestoreEntries` / `maxRestoreUncompressedBytes` from the zip listing before unpack; a symlinked live `pasted-images/` owns nothing (`isManaged` false) and a symlinked `icons/` is never pruned. The post-restore reload repoints file items that reference another library’s `pasted-images/<name>` at this library’s same-named copy, and points a bookmark that moved away (e.g. into the Trash) back at an existing managed `urlString` (`adoptRestoredPastes`; never on normal launch). Prune keeps a managed `urlString` path even when the bookmark resolves elsewhere. While a confirmed restore unpacks and swaps, `AppStore.isRestoringSnapshot` blocks UI and survives hide; a second restore beeps. The flag stays set through `LibrarySnapshot.install` / reload. Failed restore: roll back only what was moved/installed, keep memory as the library (rewrite it, no reload) and show the alert; if rollback itself fails, keep `.restore-backup-*` in Application Support and name it in the alert. Dropping a sole `.scatterlib` onto the canvas confirms then restores **this** process’s Application Support without restart (explicit cross-identity copy OK; not auto-migrate). Status-menu **Save Snapshot…** activates the app for its panel, flushes before and again after the panel, then exports (`AppDelegate`). Export replaces an existing file at the destination only once the new archive is written — a failed export leaves the old snapshot intact (`LibrarySnapshot.export`).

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
  gridColumn, gridRow             // source of truth; absolute position is memory-only
  paintedHeight                   // memory only; refreshed with applyCompressedPositions
  openWithBookmarkData?, openWithBundleIdentifier?
  backgroundColor?                // HexColor?; nil or zero alpha = clear
  applyTimeZone                   // default false; encoded only when true
  lastOpenedAt?                   // last confirmed open; nil = never; not copied to Option-clones
  iconPNGData?                    // memory only; disk via icons/<id>.png

AppState.Settings
  backgroundColor, sidebarColor
  iconSize, labelSize, titleLineLimit, gridSpacingHorizontal/Vertical  // spacing 0...48
  emptyRowHeightFactor            // see SnapToGrid
  selectedCollectionID?, sidebarWidth, windowWidth/Height
  timeZoneIdentifier?             // IANA; nil = system
  launchAtLogin
```

Defaults and clamps: `AppState.Settings.default`, `TileMetrics`, `WindowMetrics`, `SnapToGrid` — do not duplicate numbers here.

### First-launch seed

When `state.json` is missing, unreadable or undecodable (after backup), or has **zero collections**: collection **Apps** with Finder + Safari (`StatePersister.makeStarterState`). Existing collections (even empty of items) are kept.

## UX contracts

### Window / chrome

- Main window: dark nonactivating `NSPanel` (`LauncherWindow`).
- Canvas alpha below 5%: disable the launcher window shadow and draw a one-point system-gray frame around the entire window, including the sidebar (`MainWindowView`, `AppDelegate`). The top toolbar and canvas content in grid, names, and drag previews use the same system gray; items with their own background or selection fill keep their normal contrast. At 5% and above, restore the window shadow and remove the frame.
- Sidebar content uses the same system gray when the combined opacity of the sidebar color over the canvas color is below 5% (`SidebarView`).
- Show with `makeKeyAndOrderFront` + `orderFrontRegardless` + `.moveToActiveSpace` — never `NSApp.activate` on the main path (see [Must never](#must-never)).
- Settings and About are activating `NSWindow`s above the panel; do not raise the main panel while either is visible. Invoking either brings that window frontmost (above the other if both exist).
- Stay `.accessory` always.
- Close traffic light only; resizable; no Dock miniaturize.
- Content size persisted; each show goes to the **display under the mouse**, capped to that display’s visible frame (the capped size is not saved). Ingest, paste, and auto-place use that live content size. Position: the top-left where the launcher last hid on that display (in memory only, never persisted), pulled fully inside the visible frame; centered on a display it never hid on. Show while already open only raises (no move).
- Layout: left sidebar (collections, then the [Recent list](#recent-list)) + right pane. Default pane is the icon grid; a names projection is a session toggle (see [Name list](#name-list)). Mode is memory-only, starts as grid each launch, and survives hide/show.
- Overflow chevrons and empty-canvas double-click fit the window to the tiles: grow or shrink, clamped to the live window minimum (`contentMinSize`, at least `WindowMetrics`) and the display (`CanvasView+Overflow`). No tiles → that minimum. Post-drop past-edge still only expands (never shrinks).
- Empty canvas drag is the selection box (see [Selection](#selection)), never a window move. The window moves from sidebar chrome (traffic-light strip, filler below the list, Recent header, bottom strip) and the title-bar band — no filler left when the list fills the sidebar; accepted. The title-bar band wins over empty canvas / names-list chrome, including the names top inset when rows sit below the pointer; a tile or name row in that band still keeps the click. A title-bar click does not clear selection. The grab point stays under the cursor, including across displays. `isMovable` stays at its default (`true`), so WindowServer may run its own drag from the title-bar area; `LauncherWindow.trackUserMove` mouse-tracks the moves it receives. Background drags stay off (`isMovableByWindowBackground` default). After a tracked move the frame is constrained so the title bar stays reachable.
- Starting a tracked window drag orders the launcher front and holds it above other apps’ windows until the drag ends (including a move onto another display), then restores its level. Settings / About / Colors / Quick Look stay above the launcher. Never `NSApp.activate` for this (`LauncherWindow`).
- Sidebar: drag-reorder (`sortIndex`); New Collection is sidebar context only. The wheel switches collections instead of scrolling the list, so the selected row is scrolled into view on every selection change. The traffic-light strip sits above the scroll viewport (rows never scroll under it); rows scrolled out of view take no icon-center drops.
- Rename/Delete target the **context-menu row**.
- Last collection cannot be deleted.
- Non-empty collection delete asks first (no undo); empty goes at once.
- Deleting the **open** collection clears switch transients.
- Contrast: fill owners set `\.surface` (window root (`Surface.root`): canvas composited over the system window background for the current appearance, for contrast only, with system-gray ink when the canvas is transparent; sidebar, splitter and tiles: `surfacePainted(fill)` over the inherited surface; offscreen drag image seeds the same root surface explicitly; sidebar overrides ink via `transparentCanvasInk`). Content uses `SurfaceInk` styles (`.surfacePrimary`, …); `surface.palette` directly only when an ancestor set the surface and the API needs a `Color` (shadow, `Canvas`, AppKit). Never ink derived from a passed-in color, and no light/dark branching in views.
- Appearance prefs in Settings (colors with opacity, icon/title metrics, spacing, empty-row factor). Color wells reset to `AppState.Settings.default`.
- Visual target: dark sidebar + icon tiles. `HexColor` stores sRGB channels; JSON remains `#RRGGBB` / `#AARRGGBB`.
- Canvas tile hover: `displayName`. Managed pastes also show pixel size, image type (`PNG` / `JPEG` / `WEBP` / …), DPI when ImageIO reports it, and file size. Stats are read when the tooltip is about to appear (`CanvasItemToolTip` / `ImageHeaderReader` / `NSViewToolTipOwner`), never while building `itemFrames`. Search / blocking UI suppress canvas tooltips. Names mode shows the same paste stats as a row subtitle instead of a tooltip (see [Name list](#name-list)).
- Item **Background…** → `backgroundPicker` / `setItemsBackground` (`ItemBackgroundPicker`); shared `NSColorPanel` with Settings — chrome/placement in that type. The panel uses system material, labels, and appearance like the search overlay; its shadow still follows the canvas surface.

Details: `AppDelegate`, `LauncherWindow`, `MainWindowView` (+ `MainWindowView+Keys`, `SidebarSplitter`), `WindowBackgroundDragView`, `SidebarView` (+ `SidebarView+ItemDrop`, `CollectionsSection`, `RecentItemsSection`), `CanvasView+Drag` / `+Overflow`.

### Launching

- Open via `LauncherOpen` → `ItemOpener` / `ItemURLResolver` only. Bookmarks via `MinimalBookmark` (no security scope — see [Must never](#must-never)).
- `ItemOpener` never touches `AppStore`: it returns a plan or `Failure` (`prepareOpen` / `prepareReveal`) and one launch result. `LauncherOpen` applies them (stale bookmarks, launch gate, hide, alerts).
- Prefer bookmark over `urlString` when the bookmark target still exists; else fall back to an existing `urlString` path. HTTP(S) uses `urlString`. Stale bookmarks: `AppStore.refreshStaleBookmarks`.
- **Apps:** no Open With; always open the app itself. Launch / TZ env merge: `ItemOpener` (never replace the whole environment with `["TZ": …]` alone; Scatter's own process identity and `DYLD_*` are not forwarded).
- Nest `beginExternalLaunch` / `endExternalLaunch` around open and Reveal.
- Hide on confirmed success when dismiss-on-open — not before LS/`open` accepts, and not when the launcher was hidden and shown again before the confirmation (`AppStore.mainWindowShowCount`).
- Missing target or missing Open With app → alert; do not call `NSWorkspace`.
- Target status (`ItemURLResolver.status`): file / folder / app tiles are **available**, **trashed** (resolved path under `.Trash` / `.Trashes` — path check only), or **missing** (nothing resolves to an existing path). URL tiles are always available.
- Trashed / missing open → `MainWindowAlert.unavailableItem` (`Failure.unavailableTarget`): trashed offers Show in Trash (Reveal); missing offers Locate… (`LocateItemPanel`, kind-matched → `relinkItem`: new bookmark + `urlString`, name/color/placement kept; existing managed paste is copied; `pasted-images/` and Application Support refused; media poster cleared then re-fetched); both offer Remove from Scatter. Reveal of a trashed target is allowed (shows it in the Trash).
- Tile appearance: trashed / missing icons dim and swap the Open With badge for a status badge (`LauncherItemIconView`). Status is computed with the cached tile icon (`IconProvider`), so it refreshes on each launcher show (`mainWindowShowCount`) — not live while visible.
- LS/`open` accept = success even if the app exits at once.
- Quarantine advice: `ItemOpener` only (advise-only; never clear xattrs).
- Time zone: item `applyTimeZone` **and** valid Settings IANA id. Toggle under item context **More**.

#### Selection

Canonical rules (do not restate elsewhere). Mutations: `App/AppStore+Selection.swift`.

- One set: `selectedItemIDs`. **0** none; **1** single (Return / arrows / Space / drag); **2+** multi (Background… / Move / Remove / drag).
- Multi: open / Space off; any arrow collapses to the top-left selected tile (no neighbor jump). Type-to-search still starts a session; multi survives under the overlay. Drag allowed — see [Layout / ingest](#layout--ingest).
- Selection (singleton and multi) survives hide/show, so a set can wait while other windows are rearranged before a drag-out. Singleton also survives open/reveal.
- Collection switch and empty-canvas / empty-list click clear the set. Empty-canvas double-click fits the window to the tiles (see [Window / chrome](#window--chrome)); names mode has no empty-list double-click fit. Re-selecting the open collection is not a switch: it ends search / the palette but keeps the set and writes nothing.
- Also clear multi on Escape (once search is closed) / Settings.
- Grid selected tiles: selection chrome over the row’s item rect (height is the tallest item in that row). Without a visible background swatch, the tile uses a solid `selectedControlColor` fill and title ink follows that fill’s contrast. When the item has a visible background swatch (non-zero alpha), the tile keeps its swatch background and title ink, surrounded by a 4pt `selectedControlColor` ring. The selection color resolves for the canvas surface’s light/dark tint (`Surface`), not macOS appearance. Unselected grid tiles keep that row-height item swatch and plain title. Names selected rows: same canvas-resolved `selectedControlColor` fill; title ink follows that fill’s contrast. Names rows, selected or not, paint the item swatch as a plate behind the icon only — a filled row always means selected.
- Click / arrows / selection box / ingest (drop, paste, Add…) set membership; item drag and item context menus do not — menu target is the tile under the pointer.
- Drop / paste / Add… selects the landed item(s) when the batch is added. One item is a singleton; several become a multi-selection.
- Return / Space with missing/stale singleton → `ensureCanvasSelection(fallbackItemID:)` (pointer hit supplied by `MainWindowView+Keys`) or beep. Off while multi.

| Input | Contract |
|-------|----------|
| Click | Grid: sole-select then primary open; hide **only on success**. Names: sole-select only; double-click opens. Option keeps window. Modifiers come from the mouse-up event, not a later flags read |
| Return (canvas) | Open sole `selectedItemID`; hide on success. ⌘Return = Reveal (Option keeps). Missing/stale → pointer-hit or beep. Off while multi |
| Return (search) | Open highlighted hit; ⌘Return = Reveal; Option keeps |
| Space (canvas) | Quick Look for sole selection when previewable. File URL or temp `.webloc` for URL tiles. Missing/stale → pointer-hit or beep. Peek + sticky timing: `QuickLookPreview`. Never type-to-search. Off while multi / search / blocking UI. While the session is up, arrows move selection with the same grid or names rules as the canvas, skip tiles that are not previewable, and reload the preview (`AppStore.moveQuickLookSelection`) |
| Item context Quick Look | Sticky immediately for pointer-hit tile; does not change canvas selection. First arrow then navigates from the previewed tile and adopts that neighbor as the canvas selection |
| ⌘-click | Sole-select then Reveal (no-op for URLs); hide on success (Option keeps). ⌘ wins over Shift |
| Shift-click | Toggle membership only (no open). Mouse-only multi-select |
| Empty-canvas drag | Selection box: set = every tile whose tile frame (icon + title) the box touches, live; box clamped to the canvas. Names: same box against row frames. Replaces the set — no Shift / ⌘ variants. Never opens. Press without movement = empty-canvas click. Escape mid-box restores the prior set (`WindowBackgroundDrag+Marquee`). Empty canvas / list chrome in the title-bar band moves the window instead (see [Window / chrome](#window--chrome)) |
| Empty-canvas double-click | Grid only: fit the window to the tiles (grow or shrink; live window min and display clamp). Only `clickCount == 2` — later clicks in the same sequence stay single clicks. First click of the pair still clears the set. Off while search, blocking UI, or the background picker is up |
| Escape | `handleMainWindowCancel` — Colors first; then palette / search / multi / hide. One step per Escape: the duplicate AppKit cancel after closing search / palette / Colors does nothing (`suppressHideFromCancel`). Do not hide under an open Colors window. The pre-key-gate Colors swallow applies only to the launcher’s own Colors session (`ItemColorPanel.isLauncherSession`) with launcher / Colors key and no blocking UI. Settings handles its own Escape (`SettingsWindow.cancelOperation` in `AppDelegate.swift`): close Colors if visible, else close Settings |
| ⌘↑ / ⌘↓ / wheel | Prev/next collection when not searching; wraps (`CollectionWheelMonitor`). In names mode, wheel over the name list scrolls that list; wheel over the sidebar still steps collections |
| ⌘1–9 | Jump to collection N (not searching) |
| ⌘, | Settings |
| ⌘V | Same ingest as drop (beep if empty); bitmap → `pasted-images/` file item when no file/URL payload; search field while searching |
| Arrows | Grid: sole selection top-left if unset/stale, else `CanvasArrowNavigation` (↑/↓ nearest occupied row in that direction, then nearest column on that row — equal distance: ↑ prefers left, ↓ prefers right; ←/→ next occupied cell on the same row, else caret wrap). Names: first reading-order item if unset/stale, else `NameListNavigation` (↑/← previous, ↓/→ next). No neighbor → selection stays, no beep. Multi → collapse to top-left (grid) or first reading-order selected item (names). Search moves highlight only. While Quick Look is up, same rules from the previewed tile; tiles that are not previewable (missing / unresolved) are skipped in that direction. No remaining previewable neighbor → selection and preview stay |
| Type | Search overlay over all collections’ `displayName` + URL items’ `urlString` (letters/digits/`.`/`-`/`_`; not Space) |
| Delete / ⌫ | **Never** removes canvas items (UI Remove / Dock Trash only — see [Must never](#must-never)) |

### Search

- Explicit session; empty query keeps overlay.
- Results A–Z across collections; canvas underneath unfiltered.
- Optional EN↔RU layout translit when a Russian input source is enabled (not merely bundled with macOS) and query length > 1 (`SearchLayoutTranslit`).
- Highlight: `searchSession.selectedItemID` — solid `selectedControlColor` row fill. Row colors resolve for the overlay’s system appearance, not the canvas fill. Moving the selection scrolls instantly (no animation) so the selected row keeps the same gap from the top and bottom edges as the list's own top/bottom padding (`SearchOverlayView.listEdgeGap`, `reveal`).
- Item swatch paints a plate behind the row icon only (selection never changes it); titles keep system label colors.
- URL items also match on stored `urlString` (no disk/bookmark resolution), skipping `scheme://` and a leading `www.`.
- Matched spans in the title and the subtitle URL (direct or translit query; `SearchHit.titleMatches` / `urlMatches`) are semibold dark ink on `findHighlightColor` (selected row too) — rounded pills drawn over neighbouring glyphs with side-only shadows on macOS 15+ (`TextRenderer`), flat run background on 14.
- Exit: Escape / dim click / hide / collection switch / Settings. Resign-key and Show Scatter while already open do not end search. Starting search keeps canvas selection (including multi).

### Name list

- Session mode on `AppStore.canvasViewMode` (`.grid` / `.names`). Not in `state.json`. Top-trailing two-segment control beside Settings (`MainWindowView`). Collection switches keep the mode.
- Single column of the open collection in reading order (`gridRow`, then `gridColumn`). Reading order has no empty slots; rows have a 1pt visual gap (`NameListMetrics.rowSpacing`). Icon size is two title-line heights, minimum 32pt (`NameListMetrics.iconSize`). Title uses Settings `labelSize`, wraps to the list width with no line limit, and is vertically centered on the icon. Rows are dense (small vertical padding). A managed-paste row shows a secondary subtitle with the same pixel size / type / DPI / bytes as the canvas tooltip; other rows have no subtitle. Paste stats are read when the row appears (`CanvasItemToolTip.pasteSubtitle`), not while mapping `itemFrames`. Titles are fully visible, so name-list rows do not register hover tooltips. The list viewport starts below the mode / Settings chrome so the overlay scrollbar does not cover those buttons. Scrolls. Keyboard (and other non-click) selection changes scroll the selected row the minimum amount to bring it fully into view; a row that is already fully visible stays put. Clicking a row leaves the scroll position unchanged.
- Same `selectedItemIDs` set. Empty click clears. Empty drag is a selection box against row frames. Item / empty menus match the grid, except Add… / Paste / ⌘V switch to grid and then run the existing grid ingest (`pendingGridAction`).
- Drag out, multi-drag, Dock Trash, and sidebar collection move/copy stay in names mode. Drag preview is the row at its live width and wrapped title. Names mode does not handle same-collection rearrange or Option-clone; those list drops are rejected and the session stays in names mode. An in-flight Finder/browser drop on the list auto-places with `nextFreePlacement`, then switches to grid. `.scatterlib` restore is unchanged.
- Grid remains the placement source of truth. List order is never written back.

Details: `NameListView` (+ `Drag` / `Ingest`), `NameListNavigation`, `NameListMetrics`.

### Recent list

- Pinned under the sidebar collections: most recently opened items across all collections (including the open one), newest first. Hidden when nothing was opened yet.
- Every confirmed open through `LauncherOpen.open` counts, Quick Access included; Reveal and Quick Look do not. The stamp (`lastOpenedAt`) is written after the hide.
- Order is rebuilt only on launcher show and library load, so rows never move under the pointer. Renames and removals show at once.
- Rows share the collection rows’ font, fixed height, padding, and gap (`SidebarRowMetrics`, `sidebarRowLayout`), plus a leading icon that never changes the row height.
- Up to 5 single-line rows; collections get their height first, down to 2 rows (`RecentListMetrics.rowLimit`).
- Click opens, ⌘-click reveals (no-op for URLs), Option keeps the window. Clicks never change canvas selection. Rows are not drag sources or drop targets, and have no keyboard navigation.
- Icons carry no Open With / status badge at this size; unavailable targets only dim.
- Item swatch paints a plate behind the icon only, never the row (a filled row reads as a selected collection); titles keep the sidebar ink.
- Context menu (`LauncherItemMenus.recentMenu`): the item menu’s Open / Reveal / Quick Look / Copy Link / Open With groups, plus **Show in Collection** (switches to the item’s collection and sole-selects it) and **Remove from Recent** (clears `lastOpenedAt`; the item stays). Never Rename / Background / More / Move / Remove from Collection there: they need the item’s tile or act on the open collection. Stands down under search and blocking UI like the canvas menus.
- Accepted limits: Show in Collection does not scroll the grid to a tile past the window edge (names mode scrolls to it); Quick Look arrows do nothing while the previewed item is outside the open collection.

### Layout / ingest

- Canvas drag: AppKit `NSDraggingSession`; private item id always on pasteboard (`ItemDragPasteboard`). Drag preview is the tile at its painted size (icon + used title lines).
- `WindowBackgroundDragView` owns click vs drag and is the drop destination.
- Persist only on commit: `finalizeItemPlacement` (move) or `copyItem` (Option). Cancel writes nothing.
- Drop commits via `SnapToGrid.placeReplacing` (may pass canvas edge); then expand if clipped. See [Must never](#must-never).
- **Option evaluated at drop.**
- **Multi drag** (pressed tile ∈ `selectedItemIDs`, count ≥ 2): drag the whole selection. Internal accept = sidebar collection or own canvas. External = one `NSDraggingItem` per tile (same kind rules as single). Sources stay put at reduced opacity (`ItemDragSessionController`). Option-copy → `copyItems` (sidebar or canvas; atomic — managed-paste failure aborts batch and the drop returns false).
- **Multi canvas drop** (`SnapToGrid.groupLanding` / `placeGroup`): the grabbed tile lands like a single drag; every other dragged tile keeps its column/row offset from it. The block shifts right/down so nothing lands left of column 0 or above row 0 (may run past right/bottom). Every tile on its own cell → no-op (no drop targets, nothing written). Dragged tiles take exactly their landing cells; in each row, other tiles in the way keep left-to-right order and move right to the next free cell, skipping landing cells, stopping at the first gap, never wrapping. Move: vacated cells become gaps (nothing slides left into them). Option-copy: originals stay and count as tiles in the way. Selection is unchanged.
- Single-item drag: source stays put as a dim ghost (`ItemDragSessionController.sourceGhostOpacity`) unless Option (full). Dropping on the item’s own cell is rejected (no drop target, no `placeReplacing` / Option-copy).
- Sidebar cross-collection: list-wide `SidebarItemDropSurface` + per-row views registered with the session (screen frames read live per probe — never cached, they go stale on window move / scroll); target by **primary** (grabbed) item **icon center**, not cursor. Commit prefers `ItemDragSessionController.hoverCollectionID`. If AppKit finds no destination (cursor in gap/filler while highlight shows), `draggingSession:endedAt` still commits that hover — never when the session ended by Escape (AppKit's drag loop eats the key; detected in `endedAt`).
- Cross-collection auto-place (`moveItems` / `copyItems` / paste `nextFreePlacement`): `placementGridBounds` — only columns where the tile fits fully in the live viewport (no new right overflow chevron). Same-collection `placeReplacing` may still shift past the edge. Finder drop, paste-at-pointer, and auto-place probe that live canvas (`AppStore` live window content size), including after a show cap.
- Sidebar hover during an item drag does not change `selectedItemIDs`. A successful cross-collection drop calls `selectCollection`, which clears the set.
- Item drags never slide back on cancel / fail (`animatesToStartingPositionsOnCancelOrFail = false`) so `endedAt` runs at the mouse-up / Escape itself — the Escape check depends on it.
- Canvas drop only while the grabbed tile’s icon center is in the drag grid area, not over another collection, and not a no-op (single: source cell) — else leave in place (no nearest-cell snap). Landing cell = the cell whose cell rect holds the icon center (`cell(for:)`).
- Grid bounds (drag and auto-place) count rows that fit at real row heights as well as empty-row pitch (`gridBounds` / `placementGridBounds` with `pitches`), so every visible row stays droppable at high `emptyRowHeightFactor`.
- Drag grid shows once the grabbed icon center is in the drag grid area (including the source cell — not gated on a different landing). Drop targets only for a non-no-op landing (single: `dropTargetFrame`; multi: one per tile, `groupDropTargetFrames`, cells fully off-canvas omitted); height from the drag grid row pitch, not painted title size.
- **External drag** (`ItemDragPasteboard`, `ItemURLWebloc`, `PastedImageStore`): never advertise `.move`. Trashed / missing file and folder targets carry the private id only (no `fileURL`, no external copy; Dock Trash still removes).
- Option outside is a no-op. Successful external copy leaves the tile(s).
- Dock Trash `.delete` → `removeItems` for all dragged ids (tile only for non-owned targets).
- Apps: private id + `[.delete]` only (no bundle export — see [Must never](#must-never)).
- Files/folders/URLs: pasteboard masks and temps live in those types — do not restate here.
- Managed-paste external drag: temp copy only — see [Must never](#must-never).
- Empty **rows** compress (`emptyRowHeightFactor`); empty **columns** do not. Consecutive empty rows preserved.
- `paintedHeight` is memory-only, refreshed in `applyCompressedPositions` (not on drag).
- Drop / ⌘V / Add… / empty-canvas **Paste** share `CanvasView+Ingest.commitIngest` (pasteboard order preserved: a shared drop point adds last-to-first; keyboard ⌘V's precomputed free cells add first-to-last and `addItemFromFinder` honors those cells — no icon-center re-probe). Canvas drops (external ingest and internal tile moves / Option-copy) are refused (beep) while blocking UI is up, including a restore in flight; a refused external drop returns false. Finder / Add… / paste-at-pointer place the tile so the icon center sits on the pointer (`CanvasView.tileOrigin(centeringIconAt:)`); `cell(for:)` still probes that icon center. Paste is placed at the click. It is enabled by a type-level check (`PasteboardIngest.containsIngestiblePayload`) that does not stat files or decode images; the paste itself still uses the full read and beeps when nothing survives. The row shows ⌘V; the key stays on the launcher monitor (`requestPaste`).
- Sole `.scatterlib` drop: confirm (`SnapshotRestoreAlert` / `BlockingModal.snapshotRestore`) then `AppStore.restoreSnapshot` — not tile ingest; no drag grid while hovering.
- Context menus keep pasteboard commands in their own separator group: empty-canvas **Paste**, URL **Copy Link**, and later clipboard actions. The group is omitted when it would be empty.
- With editors installed: folders + editor-openable files (not `*.code-workspace`) get a whole-batch Open With sheet (`OpenChoiceAlert`); Cancel discards all; never partial batch. Eligibility: `EditorOpenableDetector`.
- Workspaces / non-editor files / apps / URLs / no editors → skip dialog (Open With unset unless noted in [Open With](#open-with)).
- Hide clears `pendingDrop`. Hide / library reload also clears every view-owned alert (rename, collection alerts, Open With sheet) via `AppStore.dismissViewModalsRequestID` — never only `activeBlockingModals`.
- Pastes written for an ingest (`PasteboardContents.materializedPastes`: bitmap ⌘V, file-promise drop) are recycled when the batch does not land (busy, no collection, Cancel, hide).
- Only file and http(s) URLs become tiles; other schemes (`vnc:`, `mailto:`, …) are dropped by `PasteboardIngest` / `LauncherItemFactory`. http(s) needs a non-empty host (`URL.isHTTPWithHost`) — `https://` alone is not a link.
- Image/movie posters: `FileThumbnailEnricher` (cancel on remove/hide; hide-cancelled work resumes on the next show — `resumeInterruptedEnrichment`).
- ⌘V bitmap only when `PasteboardIngest.read` is empty — then `PastedImageStore` + file ingest (`PasteboardIngest.imagePayload` keeps original encoded bytes when present). Not for Finder/browser drop. File-promise image drops (Screenshot UI): `readMaterializingFilePromises` on drop commit only — never in drag-update `read` — unless `read` holds a durable (non-`/var/folders`) file URL; one managed paste per promised bitmap, same original-format rule. Browser image drags become image tiles, not links. File-path fallthrough: see [Must never](#must-never).
- Web links: http(s) only; no Open With dialog.
- URL tile context **Copy Link** (`PasteboardIngest.writeLink`): plain text and `public.url` are the absolute URL; `public.url-name` and `WebURLsWithTitles` when the tile name is a usable title. No file URL, private item id, or Link Presentation metadata.
- Drag / Safari-paste may pre-set Always Open via `BrowserLocator`; Add… leaves unset.
- Favicon/title: `WebLinkEnricher` (cancel on remove/hide; resumes on next show like posters). A link whose response is itself an image (PNG / JPEG / GIF / ICO / WebP) uses that picture, square-cropped like image-file posters (`FileThumbnailGenerator.squarePNGData`); when the page prefix was cut, the whole body is fetched under the image cap. Page titles: entities decoded in one pass, control characters dropped, capped at `WebHTML.maxTitleLength`. Pasteboard URL titles use the same sanitizer (`WebDisplayName.usableTitle`). After that, site title rewrites (`WebTitleRewrite`) shorten GitHub labels: strip a trailing ` · GitHub` and a leading `GitHub - `; on a profile URL also drop the parenthetical display name (`mkakabaev (Murad Kakabaev) · GitHub` → `mkakabaev`). Repository homes and deeper GitHub paths keep the preprocessed title (`GitHub - mkakabaev/Scatter: Yet another launch pad for macOS · GitHub` → `mkakabaev/Scatter: Yet another launch pad for macOS`; `Issues · mkakabaev/Scatter · GitHub` → `Issues · mkakabaev/Scatter`). Path rules supply the no-title fallback: a GitHub user/org tile uses the login and a repository home uses `owner/repo` (`https://github.com/mkakabaev/mk-scripts` → `mkakabaev/mk-scripts`) for Add…, a plain URL paste, or a title that is the URL itself. Other links still fall back to the host. Rename is never rewritten. Icon / manifest downloads over their byte cap are rejected, never truncated (`WebLinkHTTP`); icon frames over `WebFavicon.maxSourcePixels` are skipped before decode. Page-chosen URLs (icons, manifests, redirects) never reach loopback / private / link-local hosts unless the pasted link is itself local — including after DNS, and including IPv6 embeddings of a local IPv4 — and redirects never downgrade https → http (`WebLinkHTTP.FetchPolicy`).

### Open With

Canonical rules (do not restate elsewhere):

- Files / folders / URLs only. Resolve: per-item bookmark → bundle id → system default if unset. Saved path must be an **app bundle** on disk; unresolved → missing-app alert (**no** silent fallback).
- Context primary: `Open` or `Open in {App}` when `hasOpenWith`. Clear restores `Open`.
- Files/folders: **Open With** menu only (item default, other editors, **Other…**) — no Always Open in submenu.
- URLs: **Open With** and **Always Open in** (https default, other browsers, **Other…`). Lists: `CodeWorkspaceAppLocator` / `BrowserLocator`.
- Context Open / Reveal / Open With use `alwaysDismiss` (Option does not keep window).
- Drop sheet (when editors installed): **Default** (unset) + one button per editor for folders / editor-openable files; `(default)` is the item’s LS/Finder handler.
- `*.code-workspace` skips the dialog.
- App items: no Open With UI, badge, or storage (see [Must never](#must-never)).

### Menu bar

- Status symbol `square.grid.2x2` (dev: red non-template).
- Left click / hotkey: show / hide-if-front / raise-if-buried.
- If Settings, About, or QL is open, dismiss those and the launcher.
- Right click: Quick Access (collections by `sortIndex`, items A–Z), Show Scatter, Settings, About, **Save Snapshot…** (flush → `.scatterlib` via `NSSavePanel`), Quit. Same for Scatter Dev and Scatter.
- Default hotkey ⌥⌘Space.
- Quick Access opens use `alwaysKeep`.
- Icons: `scripts/generate_icons.swift`.

### Login item

`SMAppService` only on Settings toggle or `--register-login-item` (`scripts/install.sh`). Cold launch does not register/unregister. Mirror into `launchAtLogin` each time Settings opens and after `--register-login-item` (`AppStore.syncLaunchAtLoginFromSystem`); `.requiresApproval` counts as on everywhere. Caption while `.requiresApproval`; on toggle failure re-read the system status (`LoginItemManager`).

## Build / run

```bash
xcodegen generate
xcodebuild -scheme Scatter -configuration Debug -derivedDataPath build build
open "build/Build/Products/Debug/Scatter Dev.app"
scripts/test.sh   # ScatterTests
```

Tests run inside the Dev app as test host; under XCTest `AppIdentity.applicationSupportDirectory` points at a throwaway `$TMPDIR/scatter-tests-<pid>/Application Support/…`, so tests never read or write the real Dev library.

Daily build (release identity): `scripts/build.sh` → `build/stable/.../Install/Scatter.app`. Install + relaunch: `scripts/install.sh`.

Xcode configs → dev identity (`Scatter Dev`). Do not override `PRODUCT_NAME` on the `xcodebuild` command line. Signing: automatic Apple Development, team `SCLWX5B849`; sandbox off. Swift 6.0 + `SWIFT_STRICT_CONCURRENCY = complete` in `project.yml`.

Tests (`ScatterTests/`): keep coverage for grid/placement (`SnapToGridTests`), persistence/seed (`StatePersisterLogicTests`, `StatePersisterBootstrapTests`, `AppStatePersistTests`, `LibrarySnapshotTests`), session rules — Escape order, selection, arrows, name-list mode, search, recents, Option-copy (`AppStoreTests`), sidebar row frames for drops and the Recent menu (`SidebarRowFrameTests`), open/resolve (`ItemOpenerTests`, `ItemURLResolverTests`, `OpenWithResolverTests`), ingest (`PasteboardIngestTests`, `PastedImageStoreTests`), canvas paste tooltips (`CanvasItemToolTipTests`), web titles and icons (`WebHTMLTests`, `WebDisplayNameTests`, `WebFaviconTests`), search translit (`SearchLayoutTranslitTests`), and editor eligibility (`EditorOpenableDetectorTests`). A new `AppStore` / `StatePersister` bootstraps on init and prunes icon and paste files it does not own, so tests create those files after it. Prefer extending those over ad-hoc manual-only checks when changing contracts they encode.

## Extension hooks

When changing behavior:

1. Update this `SPEC.md` in the same change set (contracts/invariants only — point at source for mechanics).
2. Prefer extending `AppStore` mutations over scattering side effects in views.
3. Keep first-launch starter seed simple; no quiet re-import from other apps (library copy: see [Must never](#must-never)).
4. Free-form drag + `placeReplacing` commit: see [Must never](#must-never).
5. After Swift edits, build with `xcodebuild` before claiming done; run `scripts/test.sh` when touching covered contracts.
6. Product display name in UI/copy comes from `AppIdentity.displayName` — do not bake the name into type/symbol identifiers.

## Gotchas (non-obvious)

Cross-cutting traps only — local workarounds live as comments on the code.

- SwiftUI `Settings` scene is an `EmptyView` stub — Settings and About are AppKit-only (`AppMain`, `AppDelegate`).
- Key / Escape / wheel monitors run only while `LauncherWindow` is key and not blocked (`KeyMonitor`, `CollectionWheelMonitor`, `handleMainWindowCancel`). Alert / modal half of that gate: `AppStore.isPresentingBlockingUI` (`mainWindowAlert` + `activeBlockingModals`).
- Each item-menu host (grid, names, Recent) installs a right-mouse monitor that sees every window right-click; it acts only on its own `itemFrames` and passes the event on when the menu is empty. Item / empty-canvas menus stand down under search, alerts, and palette rect (`itemContextMenuBlockedRects`).
- Canvas tiles are display-only, so SwiftUI `.help` never fires. Tooltip rects register from `ItemFrame.toolTip`; displayed text comes from `itemToolTip` at show time. Do not stat or decode pasted images while mapping `itemFrames`.
- Pasteboard: present but all-missing file paths → empty ingest (beep); fallthrough and bitmap-after-empty: see [Must never](#must-never) and `CanvasView+Ingest.pasteFromPasteboard`.
- Screenshot floating preview drag offers file-promise types plus a temporary `public.file-url` under `/var/folders/…` and often `public.png`. Do not bookmark that temp path — materialize via `PasteboardIngest.readMaterializingFilePromises` on drop. If materializing fails, drop the temp URL instead of ingesting it.
- Managed-paste external drag: see [Must never](#must-never). Do not subclass `NSFilePromiseProvider` in Swift; URL weblocs are eager temps (`ItemURLWebloc`).
- URL drag weblocs are written at drag start. The favicon is prepared as a grid-look icns capped at the stored icon size (at most 512 px, never upscaled) and stamped when the cursor leaves the launcher window. AppKit asks for the outside-app drag mask at session start, while the cursor is still inside (`ItemURLWebloc`, `ItemURLWeblocIcon`, `WindowBackgroundDragView.Host`).
- Size the drag preview from the snapshot; `itemFrames` stay the row item rect for click / marquee / menus.
- Many-item `beginDraggingSession` lays items out on a concurrent queue: anything AppKit calls there on the drag source (`isFlipped`, `imageComponentsProvider`) must be `nonisolated` or Swift 6 traps (`dispatch_assert_queue_fail`, ~16+ tiles).
- Launch opts out of `NSMenuEnableActionImages` (Quick Access text-only); context menus force images via `preferredImageVisibility` on macOS 26+.
- QL `makeKey` activates the app — raise paths must stand down while `QuickLookPreview.isSessionActive` or Settings / About is visible. `ItemColorPanel` host vs `raiseMainWindowIfVisible` / `bringMainWindowToFront` / Escape dismiss: see those call sites.
- Dragging the launcher onto another display can restack a normal-level panel behind other apps. Window-drag ordering in `LauncherWindow` holds `.floating` for the drag only; restore the previous level on mouse-up.
- Keep the launcher’s `isMovable` on. With `isMovable = false` on macOS 27.2, a cross-display drag can leave the panel in WindowServer’s temporary drag Space, after which opening a context menu hides the menu or the whole launcher; `setFrame(animate: true)` also stops animating.
- Transparent launcher chrome (`isOpaque = false`) plus AppKit `performDrag` can desync on macOS 27.2 (`Window move completed without beginning`) and jump the grab point at a display edge. Route AppKit move requests to `trackUserMove`; do not call `super.performDrag`. During a tracked drag, `constrainFrameRect` must leave the tracked frame unchanged.
- Space QL: keyUp must run even when QL is key; sticky close bypasses the launcher-key gate but not blocking UI or a focused text field — a Rename field keeps its Space (`QuickLookPreview`, `AppStore.handleSpacePreviewKeyDown`). Sticky QL is key, so canvas arrows while a session is up also bypass that gate and reload the preview (`moveQuickLookSelection`).
- `QLPreviewPanel.orderOut` fades: the panel stays `isVisible`, then QL's completion calls `endPreviewPanelControl` and orders it out. A session opened during that fade must wait for it, or the completion closes the new session (`QuickLookPreview.presentAfterFadeOut`).
- Tile icons + Open With badges are cached per item inputs and size (`IconProvider.tileImages`) and dropped on every launcher show — a moved target or changed LS handler shows up on the next show, not mid-session. Folder tiles use the Quick Look icon (paper in non-empty folders, like Finder; `NSWorkspace` icons never show it): it loads async on each show, and the last one stays on screen until the new one arrives (`IconProvider.loadFolderIcon`).
- Canvas coordinates start below `WindowMetrics.canvasTopInset`; `canvasSize` (and `canvasSizeFromWindowSettings`) already excludes it — do not subtract it again in grid / overflow math. `canvasSizeFromWindowSettings` uses the live window content size when the launcher has reported one.
- Finder ingest sets a provisional `gridColumn`/`gridRow` before `placeReplacing` so empty-row pitch matches the drop. It must come from `SnapToGrid.cell(for:)` (icon-center probe, drag grid without the new tile) — a probe at the tile's top-left lands a row up. When that provisional already equals the empty landing (hole between filled cells), `placeReplacing` must still refresh absolute `position` — otherwise the free-form drop point sticks between cells (`SnapToGrid.placeReplacing`, `AppStore.addItemFromFinder`).
