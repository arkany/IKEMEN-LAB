# Architecture

IKEMEN Lab is an AppKit app that manages the files of a separate IKEMEN GO installation. It does not run or render the game itself.

```
IKEMEN Lab.app
├── UI (AppKit)           Dashboard, browsers, collections, settings, first run
├── Core services         Install, select.def, collections, parsing, metadata
└── IKEMEN GO folder      chars/  stages/  data/  font/  sound/  save/config.ini
```

The IKEMEN GO folder is the source of truth. The database is a cache that can be rebuilt from it.

## Source layout

| Folder | Contents |
|--------|----------|
| `IKEMEN Lab/App/` | `AppDelegate` (menus, `ikemenlab://` links), `GameWindowController` (main window) |
| `IKEMEN Lab/Core/` | Services, listed below |
| `IKEMEN Lab/Models/` | Characters, stages, screenpacks, collections, filter rules |
| `IKEMEN Lab/UI/` | Views and sheets |
| `IKEMEN Lab/Shared/` | Design colors, fonts and view helpers |
| `IKEMEN Lab Browser Extension/` | Safari extension |
| `IKEMEN Lab Tests/` | Unit tests |

## Core services

| Service | Role |
|---------|------|
| `IkemenBridge` (`EmulatorBridge.swift`) | Finds the engine, loads content from disk, launches and stops IKEMEN GO, sets the active screenpack |
| `InstallCoordinator` | Handles dropped files, prompts and install progress |
| `ContentInstaller` | Extracts archives, detects the content type, copies files into place |
| `FullgameImporter` | Imports a whole game folder as a collection (opt-in) |
| `ContentManager` | Facade over install, select.def and folder naming |
| `SelectDefManager` | Edits single entries in `data/select.def`, after a backup once per app session |
| `SelectDefDocument` | Parses select.def and writes it back with comments, options and encoding intact |
| `SelectDefGenerator` | Rewrites `data/select.def` from a collection, after a backup |
| `CollectionStore` | Collections, stored as JSON in `~/Library/Application Support/IKEMEN Lab/collections/` |
| `SmartCollectionEvaluator` | Fills smart collections from their rules |
| `MetadataStore` | SQLite index (GRDB) in `ikemenlab.sqlite`, in the IKEMEN GO folder |
| `IkemenConfigManager` | Reads and writes `save/config.ini` |
| `ContentValidator` | Health check for missing files and misplaced content |
| `DEFParser`, `SFFParser`, `SFFWriter` | MUGEN file formats |
| `DuplicateDetector`, `TagDetector`, `FolderSanitizer`, `StageGenerator`, `UpdateChecker` | Supporting features |

## How content gets in

1. Files arrive by drag and drop, the Install dialog, or an `ikemenlab://install` link from the Safari extension.
2. `ContentInstaller` extracts the archive and picks a type: screenpack, character or stage. Lifebars, sound packs and storyboards have no install path of their own yet.
3. Files are copied to `chars/`, `stages/` or `data/`.
4. Characters and stages are added to `data/select.def` and indexed in `MetadataStore`.
5. `IkemenBridge` reloads the library. Reloading never changes `data/select.def`. Only activating a collection regenerates it.

## Build and CI

GitHub Actions compiles the app and its tests on each push to `main` and `claude/**`. It does not run the tests, because the test target needs the host app; run them in Xcode. Releases are built locally with `scripts/build-release.sh`.
