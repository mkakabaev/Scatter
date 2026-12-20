# Scatter

Scatter is a macOS 14+ menu-bar launcher (`LSUIElement`). It stays an accessory app: no Dock icon, and the main show path never calls `NSApp.activate`.

The user opens a nonactivating panel (⌥⌘Space or the status item), organizes apps, files, folders, and URLs into named collections on a grid, and launches them through Launch Services. Open With is for files, folders, and URLs only. Apps stay launch-only.

## Containers

- **Scatter application** — one process. Xcode builds use the Scatter Dev identity; `scripts/install.sh` installs Scatter. The two identities keep separate Application Support libraries.
- **Application Support library** — `state.json` plus `icons/` and `pasted-images/` sidecars.
- **Library snapshot** — `.scatterlib` zip for explicit export/restore. Restore is never an automatic cross-identity copy.

## Components

`AppStore` is the single source of truth. Views and drag sessions mutate through it. Persistence, ingest, grid commit (`SnapToGrid.placeReplacing`), and open/reveal live in the service components named in the model.

Sandboxing is off. Bookmarks are `.minimalBookmark` with no security scope. Scatter does not request App Management TCC or rewrite other apps or files.

Behavior contracts: [`SPEC.md`](../../SPEC.md).
