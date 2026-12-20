workspace "Scatter" "C4 model of the Scatter macOS menu-bar launcher." {

  !identifiers flat

  properties {
    "semantic-zoom" "false"
  }

  model {
    macUser = person "Mac user" "Organizes launchers on a grid and opens apps, files, folders, and URLs."
    finder = softwareSystem "Finder" "Source of dropped files, folders, and apps; Reveal and drag-out target." "External"
    installedApps = softwareSystem "Installed apps" "Apps Scatter launches, including Open With editors and browsers." "External"
    dock = softwareSystem "Dock" "Trash removes dragged tiles." "External"
    pasteboard = softwareSystem "System pasteboard" "Drop, paste, drag-out, and Copy Link payloads." "External"
    quickLook = softwareSystem "Quick Look" "System preview panel." "External"
    web = softwareSystem "Web" "HTTP(S) pages for favicons and titles." "External"
    macOS = softwareSystem "macOS" "Launch Services, menu bar, global hotkey, login items, file bookmarks." "External"

    scatter = softwareSystem "Scatter" {
      description "Menu-bar launcher for apps, files, folders, and URLs in named collections. Accessory app; no Dock icon."
      !docs .
      scatterApp = container "Scatter application" {
        description "Single macOS process. Runs as Scatter Dev from Xcode and as Scatter when installed."
        technology "Swift 6 / SwiftUI / AppKit, macOS 14+"
        group "Presentation" {
          appShell = component "App shell" "Lifecycle, status item and Quick Access menu, launcher panel, Settings/About windows, Save Snapshot…" "AppMain, AppDelegate, LauncherWindow" "AppKit"
          launcherUI = component "Launcher UI" "Sidebar, icon canvas, search overlay, Settings, About, context menus, key handling." "SwiftUI + AppKit hosts" "UI"
          inputHandling = component "Input monitors" "Global hotkey, launcher key monitor, collection wheel." "HotkeyManager, KeyMonitor, CollectionWheelMonitor" "AppKit"
          appShell -> launcherUI "Hosts MainWindowView in the launcher panel"
          inputHandling -> appShell "Toggles the launcher on ⌥⌘Space"
          inputHandling -> launcherUI "Delivers key and wheel events while the launcher is key"
        }
        group "Application" {
          appStore = component "App store" "Single source of truth: AppState plus selection, search, alerts, and item mutations." "AppStore" "Store"
          domainModel = component "Domain model" "Collections, launcher items, settings, search hits." "AppState, LauncherItem" "Model"
          appStore -> domainModel "Owns AppState"
        }
        group "Canvas interaction" {
          dragAndDrop = component "Drag and drop" "Rearrange, Option-copy, move to another collection, drag out, Dock Trash." "ItemDragSessionController, WindowBackgroundDragView, ItemDragPasteboard" "Interaction"
          ingest = component "Ingest" "Drop, ⌘V, Add…, and Paste: files, URLs, bitmaps, file promises, .scatterlib." "CanvasView+Ingest, PasteboardIngest, AddItemsPanel" "Interaction"
          gridLayout = component "Grid layout" "Cells, drop placement, empty-row compression, overflow, row/column insert and delete." "SnapToGrid, TileMetrics, WindowMetrics" "Interaction"
          dragAndDrop -> gridLayout "Drag preview cell and lattice"
          ingest -> gridLayout "nextFreePlacement"
        }
        group "Services" {
          persistence = component "Persistence" "state.json, icon and pasted-image sidecars, starter seed, backups, .scatterlib." "StatePersister, ItemIconStore, PastedImageStore, LibrarySnapshot" "Service"
          openAndReveal = component "Open and reveal" "Resolves targets and Open With, then opens or reveals." "LauncherOpen, ItemOpener, ItemURLResolver, OpenWithResolver" "Service"
          enrichment = component "Enrichment" "Favicons and titles for URL tiles; posters for image and movie files." "WebLinkEnricher, FileThumbnailEnricher" "Service"
          icons = component "Icons and contrast" "Tile icons, Open With badges, contrasting ink." "IconProvider, SurfaceContrast" "Service"
          quickLookPreview = component "Quick Look preview" "Space peek and sticky preview sessions." "QuickLookPreview" "Service"
        }
      }
      libraryStore = container "Application Support library" "state.json, icons/, pasted-images/. One folder per identity." "JSON + PNG files" "Database"
      snapshotArchive = container "Library snapshot" ".scatterlib zip: state.json, icons/, pasted-images/, manifest.json." "Zip archive" "Database"
    }

    development = deploymentEnvironment "Development" {
      mac = deploymentNode "Mac" "Developer workstation" "macOS 14+" {
        xcode_build = deploymentNode "Xcode build" "Debug / Release / Profile" "com.kakabaev.scatter.dev" {
          containerInstance scatterApp
        }
        application_support = deploymentNode "Application Support" "~/Library/Application Support/Scatter Dev" "Local filesystem" {
          containerInstance libraryStore
        }
        user_chosen_folder = deploymentNode "User-chosen folder" "Save Snapshot… or canvas restore" "Local filesystem" {
          containerInstance snapshotArchive
        }
      }
    }
    installed = deploymentEnvironment "Installed" {
      mac__2 = deploymentNode "Mac" "Daily machine" "macOS 14+" {
        installed_app = deploymentNode "Installed app" "~/bin/Scatter.app via scripts/install.sh" "com.kakabaev.scatter" {
          containerInstance scatterApp
        }
        application_support__2 = deploymentNode "Application Support" "~/Library/Application Support/Scatter" "Local filesystem" {
          containerInstance libraryStore
        }
        user_chosen_folder__2 = deploymentNode "User-chosen folder" "Save Snapshot… or canvas restore" "Local filesystem" {
          containerInstance snapshotArchive
        }
      }
    }

    # Container relationships come first: they also supply the implied system-context ones.
    macUser -> scatterApp "Shows the launcher, organizes tiles, opens items" "Keyboard / pointer"
    finder -> scatterApp "Drops files, folders, and apps" "NSDragging"
    scatterApp -> finder "Reveals items; exports tiles by drag" "NSWorkspace / NSDragging"
    scatterApp -> pasteboard "Reads drop and paste payloads; writes drag-out and Copy Link" "NSPasteboard"
    scatterApp -> dock "Drags tiles to Trash to remove them" "NSDragging"
    scatterApp -> installedApps "Launches apps and Open With handlers" "NSWorkspace"
    scatterApp -> macOS "Opens targets; status item, hotkey, login item, bookmarks" "NSWorkspace / AppKit / SMAppService"
    scatterApp -> web "Fetches favicons and page titles" "HTTPS"
    scatterApp -> quickLook "Previews the selected tile" "QLPreviewPanel"
    scatterApp -> libraryStore "Loads and saves this identity’s library" "File I/O"
    scatterApp -> snapshotArchive "Exports and restores a .scatterlib" "Zip"

    # Component relationships
    macUser -> appShell "Clicks the status item" "Pointer"
    macUser -> inputHandling "Hotkey, arrows, Space, Escape, collection shortcuts" "Keyboard"
    macUser -> launcherUI "Organizes collections and tiles, searches, edits settings" "Keyboard / pointer"
    appShell -> appStore "Creates the store; shows and hides; flushes the save on quit"
    appShell -> persistence "Save Snapshot… export"
    appShell -> openAndReveal "Quick Access opens"
    appShell -> quickLookPreview "Hands over panel preview control; raises stand down during a session"
    appShell -> macOS "Status item, accessory policy, --register-login-item" "AppKit / SMAppService"
    launcherUI -> appStore "Reads AppState and issues mutations"
    launcherUI -> domainModel "Renders collections, items, and settings"
    launcherUI -> dragAndDrop "Hosts the canvas drag and drop surface"
    launcherUI -> ingest "Drop, paste, and Add…"
    launcherUI -> gridLayout "Hit-tests cells, draws the drag lattice, sizes overflow"
    launcherUI -> openAndReveal "Click, Return, context Open / Reveal / Open With"
    launcherUI -> icons "Tile icons, badges, contrasting ink"
    launcherUI -> quickLookPreview "Space key handling during a preview"
    launcherUI -> macOS "Login-item toggle in Settings" "SMAppService"
    appStore -> persistence "Bootstrap, debounced save, sidecars, snapshot restore and reload"
    appStore -> enrichment "Starts and cancels favicon and poster work"
    appStore -> gridLayout "placeReplacing, auto-place, row/column edits"
    appStore -> quickLookPreview "Space preview sessions"
    dragAndDrop -> appStore "Commits move, copy, collection change, or Trash remove"
    dragAndDrop -> domainModel "Reads item kind and targets"
    dragAndDrop -> persistence "Temp copies of managed pastes; detects .scatterlib drags"
    dragAndDrop -> pasteboard "Writes the item id and kind-specific types" "NSPasteboard"
    dragAndDrop -> finder "Exports files, folders, and URL weblocs" "NSDragging"
    dragAndDrop -> dock "Trash drop" "NSDragging"
    finder -> ingest "Drops files, folders, and apps" "NSDragging"
    ingest -> pasteboard "Reads Finder, browser, editor, and bitmap payloads" "NSPasteboard"
    ingest -> appStore "Adds items; restores a sole .scatterlib"
    ingest -> domainModel "Creates LauncherItem values"
    ingest -> persistence "Saves ⌘V bitmaps; confirms .scatterlib restore"
    ingest -> openAndReveal "Open With sheet when editors are installed"
    persistence -> domainModel "Encodes and decodes AppState"
    persistence -> libraryStore "Reads and writes state.json and sidecars" "File I/O"
    persistence -> snapshotArchive "Zips or stage-swaps a .scatterlib" "Zip"
    openAndReveal -> appStore "LauncherOpen applies ItemOpener outcomes: stale bookmarks, launch gate, hide on success, alerts"
    openAndReveal -> domainModel "Reads bookmarks, URLs, and Open With"
    openAndReveal -> macOS "Opens files and URLs; resolves bookmarks" "NSWorkspace"
    openAndReveal -> installedApps "Launches apps and Open With handlers" "NSWorkspace"
    openAndReveal -> finder "Reveal in Finder" "NSWorkspace"
    enrichment -> appStore "Delivers icons and titles"
    enrichment -> web "Fetches pages and favicons" "HTTPS"
    icons -> domainModel "Picks the icon source from kind, custom PNG, and Open With"
    icons -> installedApps "App and handler icons" "NSWorkspace"
    icons -> macOS "Effective handler for .code-workspace" "NSWorkspace"
    quickLookPreview -> domainModel "File URL, or temp .webloc for URL tiles"
    quickLookPreview -> quickLook "Presents the preview panel" "QLPreviewPanel"
    gridLayout -> domainModel "gridColumn / gridRow are the source of truth"
  }

  views {
    systemContext scatter "SystemContext" "Scatter in the macOS environment." {
      include *
      autoLayout lr
      default
    }
    container scatter "Containers" "Scatter process, on-disk library, and snapshot archives." {
      include *
      autoLayout lr
    }
    component scatterApp "Components" "Major building blocks inside the Scatter process." {
      include *
      autoLayout tb
    }
    component scatterApp "Components_2" "Major #2 building blocks inside the Scatter process." {
        include "element.parent==scatterApp"
        exclude domainModel
        autoLayout tb
    }
    component scatterApp "Presentation" "Windows, chrome, and input." {
      include appShell launcherUI inputHandling appStore macUser macOS
      autoLayout lr
    }
    component scatterApp "CanvasInteraction" "Drag, ingest, and grid commit." {
      include launcherUI dragAndDrop ingest gridLayout appStore persistence pasteboard finder dock
      autoLayout lr
    }
    component scatterApp "OpenAndPersist" "Launch path and library I/O." {
      include appStore openAndReveal persistence enrichment icons domainModel libraryStore snapshotArchive macOS installedApps web finder
      autoLayout lr
    }

    dynamic scatterApp "ShowLauncher" "⌥⌘Space toggles the launcher." {
      macUser -> inputHandling "Presses ⌥⌘Space"
      inputHandling -> appShell "Toggles the launcher"
      appShell -> appStore "showMainWindow"
      appShell -> launcherUI "Orders the panel front on the display under the mouse"
      autoLayout lr
    }
    dynamic scatterApp "OpenTile" "Click a tile, resolve the target, launch, hide on success." {
      macUser -> launcherUI "Clicks a tile"
      launcherUI -> appStore "Sole-selects the item"
      launcherUI -> openAndReveal "LauncherOpen.open"
      openAndReveal -> domainModel "Prefers a live bookmark, else urlString"
      openAndReveal -> macOS "Opens once the target exists"
      openAndReveal -> appStore "Hides the launcher on success"
      autoLayout lr
    }
    dynamic scatterApp "IngestDrop" "Finder drop creates tiles and commits grid positions." {
      finder -> ingest "Drops files, folders, or apps"
      ingest -> pasteboard "Reads payload types in order"
      ingest -> openAndReveal "Asks for Open With when editors are installed"
      ingest -> appStore "Adds items at the drop cell"
      appStore -> gridLayout "placeReplacing"
      appStore -> persistence "Schedules a debounced save"
      persistence -> libraryStore "Writes state.json"
      appStore -> enrichment "Queues favicons or media posters"
      autoLayout lr
    }
    dynamic scatterApp "PersistLibrary" "Mutations debounce to state.json; quit flushes." {
      launcherUI -> appStore "Mutates collections, items, or settings"
      appStore -> persistence "scheduleSave"
      persistence -> libraryStore "Atomic state.json write"
      appShell -> appStore "flushPendingSave on terminate"
      appStore -> persistence "Writes the pending state now"
      autoLayout lr
    }
    dynamic scatterApp "RestoreSnapshot" "A sole .scatterlib drop replaces this identity’s library." {
      macUser -> launcherUI "Drops a .scatterlib on the canvas"
      launcherUI -> ingest "Hands off the drop"
      ingest -> persistence "SnapshotRestoreAlert confirm"
      ingest -> appStore "restoreSnapshot"
      appStore -> persistence "Cancels the pending save, restores, reloads"
      persistence -> snapshotArchive "Reads the zip"
      persistence -> libraryStore "Stage-swaps into Application Support"
      autoLayout lr
    }

    deployment scatter "Development" "DevDeployment" "Xcode Scatter Dev and its separate library." {
      include *
      autoLayout lr
    }
    deployment scatter "Installed" "InstalledDeployment" "Installed Scatter and its separate library." {
      include *
      autoLayout lr
    }

    styles {
      element "Person" {
        shape Person
        background #08427b
        color #ffffff
      }
      element "Software System" {
        background #1168bd
        color #ffffff
      }
      element "External" {
        background #999999
        color #ffffff
      }
      element "Container" {
        background #438dd5
        color #ffffff
      }
      element "Database" {
        shape Cylinder
      }
      element "Component" {
        background #85bbf0
        color #000000
      }
      element "Store" {
        background #2e6da4
        color #ffffff
      }
      element "UI" {
        background #b4d3f0
        color #000000
      }
      element "AppKit" {
        background #6fa8dc
        color #000000
      }
      element "Interaction" {
        background #7eb6e0
        color #000000
      }
      element "Service" {
        background #9fc5e8
        color #000000
      }
      element "Model" {
        background #c9daf8
        color #000000
      }
    }
  }

  configuration {
    scope softwaresystem
  }

}
