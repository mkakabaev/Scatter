# Scatter

Yet another launch pad for macOS.

I open a lot of folders-as-projects in Cursor and didn’t want to spend time making `.code-workspace` files for each one. Drop the folder once, open it in Cursor forever — that’s why this exists.

It also grew into a menu-bar launcher for apps, files, folders, and URLs — organized into collections, laid out on a grid or a names list, and a hotkey away. Lives in the menu bar only (no Dock icon). Show or hide with **⌥⌘Space**, or click the grid icon in the menu bar. Right-click that icon for Quick Access, Settings, About, Save Snapshot…, and Quit.

Inspired by [Overflow 3](https://stuntsoftware.com/overflow/) from Stunt Software.

<p align="center">
  <img src="docs/screenshot_1.webp" alt="Scatter main window" width="800">
</p>

## Usage

Add a **file**, **folder**, or **URL** — drop it from Finder, paste from the clipboard (⌘V or empty-canvas **Paste**), or right-click empty canvas and choose **Add…**. Colorize a tile if you need it to stand out.

The top-right control switches the right pane between the **grid** and a **names** list. The list is for reading long titles: one column, full wrapped names, and a subtitle on pasted images (pixel size, type, and file size). Grid placement stays the source of truth. Scatter opens in grid each launch and remembers the mode only until quit.

- Apps open as usual
- Files and folders open with the system default — or an app you choose
- **⌘V** also pastes a clipboard image (screenshot, Copy Image, Preview) as a normal image tile when the pasteboard has no file or URL
- Web links keep their favicon. Drag from a browser and Scatter binds that browser when it isn’t the system default; change or clear it anytime from the context menu (**Open With** / **Always Open in**). **Copy Link** puts the URL on the clipboard
- Drag a tile to rearrange on the grid; **⌥-drag** leaves a copy behind (including when dropping onto another collection). With a multi-selection, drag moves or copies the whole set — on the same canvas it keeps its shape around the tile you grabbed, or goes to another collection or out of Scatter
- In names mode, drag still moves, copies, or sends items out of Scatter. Rearranging inside the same collection switches back to the grid. A Finder drop, **⌘V**, **Paste**, or **Add…** also switches to the grid so the new items can land on cells
- Drag on empty canvas to select every tile the box touches. Double-click empty canvas to resize the window to fit the tiles (grows or shrinks, down to the minimum size). Overflow chevrons do the same when tiles sit past the edge. Move the window by dragging the sidebar or the strip with the window buttons. Each display remembers where you left the window until Scatter quits

Type to search across every collection — by name, or by address for web links. Matches are highlighted.

<p align="center">
  <img src="docs/screenshot_2.webp" alt="Scatter type-to-search" width="800">
</p>

### Drag out

Tiles can leave Scatter — drop them on Finder, other apps, or the Dock Trash.

- **Files and folders** — copy into Finder folders / Open and Save panels (same idea as dragging from Finder)
- **URLs** — create a `.webloc` named after the tile, with the favicon when Scatter has one
- **Pasted images** — drag out as a normal image file; removing the tile (menu or Dock Trash) sends Scatter’s owned copy to the system Trash
- **Apps** — stay launch-only inside Scatter (no dragging the `.app` bundle out); Dock Trash still removes the tile
- **Dock Trash** — removes the tile from the collection (does not trash other people’s files on disk)

### Collections

Items live in named collections in the sidebar — create, rename, reorder, and delete from the collection list. Jump with **⌘1–9**, step with **⌘↑** / **⌘↓**, or roll the mouse wheel (down = next, up = previous). In names mode the wheel over the list scrolls the names; over the sidebar it still steps collections. Drag a tile onto another collection to move it; **⌥-drag** copies it there instead.

### Recent

The last few items you opened, from any collection, sit at the bottom of the sidebar — up to five, fewer when collections need the room. The list refreshes each time Scatter shows, so rows don’t move while you’re aiming at them.

Click a row to open it, **⌥-click** to keep the window open, **⌘-click** to reveal it in Finder. Right-click for **Show in Collection**, **Quick Look**, **Open With**, and **Remove from Recent** (the item stays in its collection).

### Opening items

- **Click** — on the grid, select that tile alone and open (hides the window on success). In names mode, click selects; double-click opens
- **⌥-click** — open and keep the window open
- **⌘-click** / **⌘Return** — Reveal in Finder (apps, files, folders)
- **⇧-click** — add or remove that item from the selection (no open). Dragging a box on empty canvas or the names list also selects. With two or more selected, drag the set, or right-click a selected item for **Background…** (same color on all), Move, or Remove
- **Space** — Quick Look for apps, files, folders, and URLs (tap to stick, hold to peek until release; Space again closes when sticky)
- Empty canvas click or **Escape** clears a multi-selection. Double-click empty canvas to fit the window to the tiles

## Special options

### Open With (and your editor)

When any Code OSS–style editor is installed (VS Code, Cursor, or another fork), dropping a file or folder offers **Default** (system / Finder handler) plus one choice per installed editor. `.code-workspace` drops skip the prompt; their tiles show the effective handler icon. Later, **Open With** on a file or folder lists the system default, those editors, and **Other…**. For URLs, **Open With** / **Always Open in** list installed browsers the same way.

### Time zone injection

Some apps care about `TZ`. Scatter can launch them with a preferred time zone injected into the environment — pick the zone in Settings, then enable **More → Time Zone** on the item’s context menu.

Useful when you want one app to behave as if it’s in another city without changing the system clock.

## Requirements

- macOS 14+

## Architecture

C4 diagrams live in [`docs/architecture/workspace.dsl`](docs/architecture/workspace.dsl). See [`docs/architecture/README.md`](docs/architecture/README.md) to render them.

## Build

Xcode builds Scatter Dev (`com.kakabaev.scatter.dev`). The daily app is a separate identity built by `scripts/build.sh` and installed by `scripts/install.sh`.

```bash
xcodegen generate
xcodebuild -scheme Scatter -configuration Debug -derivedDataPath build build
open "build/Build/Products/Debug/Scatter Dev.app"

scripts/build.sh     # Install config → build/stable/.../Scatter.app
scripts/install.sh   # build + ~/bin/Scatter.app + relaunch (com.kakabaev.scatter)
```

## License

[MIT](LICENSE)
