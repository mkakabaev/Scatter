# Handoff: defer URL webloc `setIcon` until the drag leaves Scatter

Status: **planned, not implemented.** Drop this file into a new chat and execute it.

Date of discussion: 2026-12-26.

## Goal

Stop the drag-start hitch when a multi-item drag includes URL tiles. Keep the current Finder result: a named temp `.webloc` with the tile favicon when Scatter has one.

Do **not** implement this until a later chat is asked to execute this handoff.

## Problem

Starting a drag builds pasteboard writers on the main thread **before** `beginDraggingSession`. For each URL tile, `ItemDragPasteboard.makeDragWriter` calls `ItemURLWebloc.make`, which writes a temp `.webloc` and immediately calls `NSWorkspace.shared.setIcon`.

Measured on this machine against Scatter Dev **Main** (26 non-paste items: 16 files/folders + 10 URLs):

| Work at drag start | Time |
|---|---|
| File/folder writers | ~3 ms |
| URL writers (`makeDragWriter` × 10, includes `setIcon`) | ~540–585 ms |
| Webloc write without `setIcon` × 10 | ~3 ms |
| `setIcon` × 10 with the live favicons | ~535–575 ms |
| Grid tile snapshots (`ImageRenderer`) | ~12–26 ms |
| Names-row snapshots | ~12–90 ms |

`setIcon` is the stall (~50–60 ms per URL). IconServices also logs `Invalid image size` for non-icon-sized favicons; the webloc comment already treats that as harmless.

Paste-image temp copies were ruled out: the user retested a batch without pasted images, and APFS clones of those pastes were cheap anyway.

Internal canvas / sidebar drops only read the private item id. They still pay `setIcon` today because the pasteboard is prepared for a possible drop outside Scatter.

## Chosen approach

Keep the existing eager webloc write at drag start. **Do not** call `setIcon` there. Stamp the favicon **once**, synchronously, when the drag first leaves Scatter — before Finder copies the file.

Hook: `WindowBackgroundDragView.Host.draggingSession(_:sourceOperationMaskFor:)` already distinguishes `.withinApplication` vs outside. Stamp on the first outside-app mask (and/or the first `movedTo` whose cursor is outside the launcher window if Finder inspects files before that mask). Guard with a session flag so later mask queries do not stamp again.

Why not stamp on drop / `endedAt`: Finder copies the temp webloc while handling the drop. Scatter hears about the drop afterward, and never learns the destination path. A drop-time stamp misses the copied file.

In-app canvas and sidebar drags never leave Scatter, so they never pay IconServices. Dock Trash is an outside `.delete`; stamping there is unnecessary but harmless if the same outside-app path runs.

Quick Look stays on `ItemURLWebloc.make`. Today QL already passes `iconPNGData: nil` (`AppStore+QuickLook.quickLookTarget`). Do not change QL unless a later task asks.

## Rejected alternatives

Do not do these as part of this task:

- **Ready-made weblocs in Application Support.** Would work as a derived cache, but adds sidecar, prune, rename, clone, and restore rules. Icon PNGs would still be required for tiles. Out of scope.
- **Lazy `public.file-url` via pasteboard data providers.** In-app drags would stay cheap; Finder would still pay when it asks. More pasteboard risk than this task needs.
- **Skip favicons entirely.** Fast, but README says URL drag-out creates a `.webloc` “with the favicon when Scatter has one.”
- **Resize favicons before `setIcon`.** On the live icons, 32×32 was still ~208 ms for 10 links; 128×128 was slower than the originals.
- **`NSFilePromiseProvider`.** SPEC: do not subclass it in Swift; URL weblocs stay eager temps.
- **Optimize `ImageRenderer` first.** Snapshots are not the stall.
- **Doing nothing.** Acceptable (this is a delay, not a correctness bug), but the chosen fix is the leave-app stamp.

## Implementation notes

Read `SPEC.md` before coding. Follow **Where truth lives**. After Swift edits, build per SPEC **Build / run**. If contracts change, update `SPEC.md` in the same change set (contracts only).

### Files

- `Scatter/Services/Drag/ItemURLWebloc.swift` — split write vs stamp. Keep filename sanitizing, hide-extension, cleanup, pasteboard types. Current write order is: write plist → `setIcon` → hide extension. Preserve “stamp then hide extension” when the stamp is deferred: either hide after the deferred stamp, or re-apply hide-extension after `setIcon` if a later stamp clears it.
- `Scatter/Services/Drag/ItemDragPasteboard.swift` — URL `makeDragWriter` still writes the temp webloc and puts that temp `fileURL` on the pasteboard. Pass icon PNG through for the later stamp. Keep the fallback that offers URL types without a Finder file if the temp write fails. Keep delayed cleanup (`cleanupAfterDrag`).
- `Scatter/Views/Drag/WindowBackgroundDrag+ItemSession.swift` and `WindowBackgroundDrag+Host.swift` — retain whatever is needed to stamp (package, file URL + icon data, or a stamp closure on `DragWriter`). Stamp once when the session goes outside the app. Clear that state in `endedAt`.
- Call sites that must keep working: canvas drag (`CanvasView+Drag`), names drag (`NameListView+Drag`), sidebar drop, Dock Trash, Escape cancel.

### Stamp timing (must verify)

Stamp **synchronously** on the first outside-app signal, before returning the outside operation mask if that is the hook.

Then verify with a real Finder drop of one URL tile and of a multi URL batch:

1. Dropped `.webloc` has the favicon.
2. Hide-extension still holds (Finder shows the tile name, not `….webloc`).
3. In-app rearrange / sidebar move of URL tiles does **not** call `setIcon` (drag start stays cheap).
4. If a Finder drop arrives without the favicon, stamp earlier: first `draggingSession(_:movedTo:)` whose screen point is outside the launcher window. Do not stamp on drop.

Dock Trash and cancel must still clean up temps on the existing delayed path (`pendingDragTempCleanups`; Finder “Keep Both” / slow copy must still find the source).

### SPEC / README

- README drag-out sentence can stay: URLs still become named `.webloc` files with the favicon when Scatter has one.
- SPEC: if you add a contract, keep it short. Suggested gotcha: URL drag weblocs are written at drag start; the favicon is stamped when the session leaves Scatter, not on drop. Point at `ItemURLWebloc` / the drag source for mechanics.
- Do not add Application Support webloc storage. Do not put live Application Support paths on the pasteboard.

### Tests

Extend existing coverage rather than a one-off manual-only check:

- `ScatterTests/ItemURLWeblocTests.swift` — write-without-icon vs stamp; hide-extension after deferred stamp; filename rules unchanged.
- Pasteboard tests if `makeDragWriter` for URLs gains a stamp hook: temp `fileURL` is present at drag start; live library paths are never offered.

Run `scripts/test.sh` when touching drag pasteboard / webloc / `ScatterTests`.

### Manual check

- Multi-drag several URL tiles **inside** Scatter (canvas rearrange and sidebar collection move): drag image lifts immediately.
- Drag one URL and a URL batch to Finder: dropped files show favicons and open the right links.
- Drag a mixed batch (files + URLs, no pastes) inside Scatter, then out to Finder.
- Names mode and grid mode.
- Escape cancel, Dock Trash, Option-copy outside (no-op).
- Space Quick Look on a URL tile still previews.

## Out of scope

- Cached weblocs under Application Support
- Snapshot / `ImageRenderer` performance
- Paste-image drag copies
- Changing Quick Look webloc creation
- File promises

## Done when

In-app URL multi-drag no longer blocks on `setIcon`. Finder URL drops still get a named `.webloc` with the favicon. SPEC matches the new stamp timing. Build and the relevant tests pass.
