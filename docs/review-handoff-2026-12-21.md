# Review follow-ups — handoff (2026-12-21)

Remaining findings from the full-app review. The high and medium findings were fixed in `b0cf122`; everything below is still open. Each item was traced in code but not reproduced in the running app unless noted.

**Status (after `c437c9b`):** fixed 1–5, 7, 9–16, 18–20, the flaky `KeyMonitorTests` test, and a found-later bug where tile drops hit only the topmost sidebar row (`SidebarRowFrameNSView.screenFrame`, covered by `SidebarRowFrameTests`); added `WebHTMLTests`, host-less URL and grid-cleanup tests; `SPEC.md` updated. Later also fixed: 8, 17, 21 and 22. Skipped on purpose: 6 (the restore replaces the library anyway) and 23 (measured hashing at ~0.25 ms per 500 KB). The four manual checks below passed (confirmed by the owner). What remains is the test coverage list at the end.

**Before starting:** read `SPEC.md` and `AGENTS.md`. Update `SPEC.md` when a contract changes, and finish with `scripts/test.sh` (it runs `xcodegen generate`, builds, and runs `ScatterTests`). Locations are given as symbols first; line numbers are as of `c437c9b`.

## Decisions already made (do not change)

- **⌘V of an image address stays a link tile.** The owner chose to keep it; only dragging an image out of a browser makes an image tile.
- **Browser image drags make image tiles** (`PasteboardIngest.readMaterializingFilePromises`).
- **Item drags have no slide-back animation** (`WindowBackgroundDrag+ItemSession.swift`, `beginItemDraggingSession`). The Escape check in `sessionEndedByCancel` depends on it.

## Manual checks (from `b0cf122`) — passed

1. Escape during a tile drag over another collection's sidebar row leaves the tile in place.
2. Dropping a tile in the gap beside a highlighted sidebar row still moves it there.
3. A Screenshot floating-preview drag still makes a pasted-image tile.
4. A cancelled tile drag looks acceptable without the slide-back.

## Open bugs

### Persistence and snapshots

1. **Snapshot export deletes the old file before copying the new one.**
   - **Where:** `LibrarySnapshot.export` (`removeItem(destination)` then `copyItem`).
   - **Failure:** if the copy fails (full volume, permissions), the previous snapshot at that path is gone.
   - **Fix:** `FileManager.replaceItemAt(destination, withItemAt: zipURL)`.

2. **Save Snapshot flushes before the save panel, not after.**
   - **Where:** `AppDelegate.saveSnapshot` (line 250).
   - **Failure:** edits, favicon results or a pending debounced save that land while the panel is open are missing from the export.
   - **Fix:** flush again after `runModal` returns `.OK`, and abort with the existing alert if it fails.

3. **Save Snapshot panel may open behind other apps.**
   - **Where:** `AppDelegate.saveSnapshot` and its fallback alert.
   - **Cause:** it's an accessory app and runs `runModal` without activating. Likely, not verified.
   - **Fix:** `NSApp.activate()` before `runModal`. This is allowed: the "never activate" rule only covers the main launcher show path.

4. **`state.json` is rewritten on almost every launch.**
   - **Where:** `StatePersister.refreshedPositionsOnLaunch`.
   - **Cause:** decoded `position` is always `.zero`, so the position comparison reports a change.
   - **Fix:** compare only `gridRow` / `gridColumn` (positions are memory-only).

5. **Bad grid cells from disk are never normalized.**
   - **Where:** `StatePersister.refreshedPositionsOnLaunch`, `SnapToGrid.RowPitches.yOrigin`.
   - **Failure:** duplicate or negative `gridRow` / `gridColumn` values (hand edits, old builds) are kept. A negative row draws at row 0, so tiles overlap until the next drop in that collection.
   - **Fix:** clamp to ≥ 0 and resolve duplicates at launch (`nearestFreeCell`).
   - **Test:** add to `AppStatePersistTests` or `SnapToGridTests`.

6. **Internal tile drags aren't blocked during a snapshot restore.**
   - **Where:** `CanvasView+Drag` `onInternalDrop`, sidebar drop.
   - **Failure:** external drops are refused while `isRestoringSnapshot`, but a tile move made during the unzip is discarded by the reload.
   - **Fix:** refuse internal drops while `store.isPresentingBlockingUI`.

### Opening and launching

7. **A late launch success can hide a window the user re-opened.**
   - **Where:** `LauncherOpen.swift` line 46. The quarantine check in `ItemOpener` can take about 4 seconds to confirm.
   - **Failure:** hide the launcher, bring it back with the hotkey, then the earlier launch confirms and hides it again.
   - **Fix:** capture a show counter on `AppStore` before launching; hide only if it hasn't changed.

8. **The time-zone launch passes Scatter's whole environment to the app.**
   - **Where:** `ItemOpener.swift` 332–338.
   - **What's wrong:** the merge itself follows the SPEC. But under Xcode it forwards `DYLD_*` / `__XPC_DYLD_*`, and the installed build forwards `__CFBundleIdentifier` and `XPC_SERVICE_NAME`.
   - **Fix:** strip those keys before overlaying `TZ`.

### Web links

9. **HTML entities are decoded twice.**
   - **Where:** `WebHTML.swift` around line 154 (chained `replacingOccurrences`, `&amp;` first).
   - **Failure:** `&amp;lt;` becomes `<`, and `&#0;` puts a NUL character into the tile name.
   - **Fix:** decode in one regex pass and drop control characters.
   - **Test:** add a `WebHTML` test (none exists).

10. **Page titles have no length limit.**
    - **Where:** `WebHTML.htmlTitle` / `pageTitle`, `WebDisplayName.usableTitle`.
    - **Failure:** a 200 KB `<title>` becomes the tile name, is saved to `state.json`, and is searched.
    - **Fix:** cap at about 256 characters.

11. **http(s) URLs with no host are accepted.**
    - **Where:** `URL.httpURL(from:)` in `WebDisplayName.swift`.
    - **Failure:** `https://` and `http: hello world` parse with `host == nil`, so pasting that text makes a dead tile and enables the Paste menu item.
    - **Fix:** require a non-empty host.
    - **Test:** add to `PasteboardIngestTests`.

12. **Image-link icons can come from a truncated download.**
    - **Where:** `WebLinkFetcher.fetch` uses `WebLinkHTTP.fetchPrefix` (256 KB cap) and renders it when `looksLikeImage`.
    - **Failure:** an image link between 256 KB and 1.5 MB gets a half-drawn icon. This breaks the SPEC rule "rejected, never truncated".
    - **Fix:** when the prefix hit the cap and is an image, re-fetch with `downloadImage` (whole body or nil).

13. **WebP image links don't get their picture as the icon.**
    - **Where:** `WebFavicon.looksLikeImage` only checks PNG, JPEG, GIF and ICO magic bytes.
    - **Failure:** a WebP link falls back to the site's favicon (seen with a `lenta.ru` image).
    - **Fix:** add the WebP signature (`RIFF....WEBP`). ImageIO decodes it. Consider HEIC/AVIF too.

### App lifecycle, settings, keys

14. **The saved window size is never fitted to the current screen.**
    - **Where:** `AppDelegate.presentMainWindow` (146), `setContentSize` at 366.
    - **Failure:** a 2000×1400 size saved on an external display runs off a 1440×900 laptop screen.
    - **Fix:** cap to `screen.visibleFrame` when presenting, without saving the capped size.

15. **The Launch at Login toggle can show a stale value.**
    - **Where:** `SettingsView` `.onAppear` (32) → `syncLaunchAtLoginFromSystem` (190).
    - **Cause:** Settings is a reused window, so `onAppear` probably fires only on the first open (likely, not verified). On a failed toggle the setter also restores the stale previous value.
    - **Fix:** sync from `AppDelegate.showSettingsWindow`; on failure re-read `SMAppService` status.

16. **`--register-login-item` and Settings disagree on `.requiresApproval`.**
    - **Where:** `AppDelegate.swift` 38–44.
    - **What's wrong:** the install flag saves `launchAtLogin = isEnabled`, which is false while approval is pending. Settings treats the same status as on.
    - **Fix:** use the same enabled-or-requiresApproval rule in both places.

17. **Russian transliteration always runs.**
    - **Where:** `SearchLayoutTranslit.sourcesContainRussian` (45) and `detectRussianInputInstalled`.
    - **Cause:** the fallback `TISCreateInputSourceList(nil, true)` lists every layout bundled with macOS, including Russian. This goes against SPEC's "when Russian input is installed".
    - **Fix:** check enabled sources only (`false`) and drop the fallback. Verify on a Mac without Russian enabled.

18. **The Space that closes sticky Quick Look ignores blocking UI.**
    - **Where:** `MainWindowView+Keys.swift` around line 28. The branch runs before the visibility, key-window and blocking-UI checks.
    - **Failure:** use context-menu Quick Look (sticky), then Rename…. The first space typed in the rename field closes Quick Look and is swallowed.
    - **Fix:** also require no blocking UI and no active text editing.

19. **Re-clicking the open collection counts as a switch.**
    - **Where:** `AppStore+Collections.selectCollection` (15).
    - **Effect:** it clears the single selection (SPEC only clears on a switch) and schedules a save.
    - **Fix:** return early when `id == selectedCollection?.id`. Callers that rely on the cleanup after a cross-collection drop always pass a different id.

### Drag and grid

20. **Option-copy reports success after an aborted clone.**
    - **Where:** `CanvasView+Drag.swift` 352 → `AppStore.copyItem` (`AppStore+Items.swift` 54).
    - **Failure:** when the managed-paste clone fails, `copyItem` beeps and does nothing, but the drop still returns `true` and resizes the window.
    - **Fix:** return `Bool` from `copyItem` and pass it through, so the drop reports failure.

21. **Wasted search when the destination is full.**
    - **Where:** `SnapToGrid.nearestFreeCell`.
    - **What's wrong:** when `firstFreeCell` already scanned the whole bounds from (0,0), the 64-ring search scans about 350k cells per placed item for nothing (inside `moveItems` / `copyItems`).
    - **Fix:** skip the ring search when the start is (0,0) or the bounds were fully covered.

22. **Dead Escape-monitor code.**
    - **Where:** `ItemDragSessionController.wasCancelled` and its key monitor (26, 60–63), and the check in `CanvasView+Drag.swift` 206.
    - **What's wrong:** AppKit's drag loop eats Escape, so the monitor never fires; cancellation is detected in `sessionEndedByCancel`.
    - **Fix:** remove, or leave a one-line note at the monitor.

### Performance

23. **The tile icon cache key hashes the whole PNG.**
    - **Where:** `IconProvider.TileKey` and `faviconCacheKey`.
    - **What's wrong:** the full `iconPNGData` (up to hundreds of KB) is hashed on every `tileImages` call.
    - **Fix:** key on item id plus data length, or a digest cached when the icon is set.

## Tests

- **Flaky test:** `KeyMonitorTests.testQuickLookStickyClosesOnSecondSpaceTap` failed once in a full run at the final `LauncherWindow.isKey` assertion, then passed 3 out of 3 times alone. It depends on window focus. Wait for key status with a short poll instead of a fixed `pump`, or skip the final assertion when another app holds focus.
- **Coverage gaps:**
  - No `AppStore`-level tests. `AppStore()` runs safely in the test host against the temp Application Support folder. Cover the `handleMainWindowCancel` order, selection clearing (remove, delete open collection, restore, hide), and search ending on switch, hide and Settings.
  - Bootstrap end to end: undecodable or lossy file → backup → seed, with the prune skipped on a load problem.
  - Debounce: `scheduleSave` then `cancelPendingSave` / `flush` never writes stale state.
  - `ItemIconStore.pruneOrphans` / `PastedImageStore.pruneOrphans` keep logic.
  - `LibrarySnapshot.install` rollback, including the failure case that keeps `.restore-backup-*`.
  - `copyItems` all-or-nothing rollback when a managed-paste clone fails.
  - Keyboard ⌘V of several items into an empty collection lands in consecutive cells (the order fix in `addInPasteboardOrder` has no test).
  - `WebHTML` (charset fallback, entities, titles), `WebFavicon` candidate order, `WebLinkEnricher` run tokens and `cancelAll`.
  - `SearchLayoutTranslit.remap` / `matchQueries`.
