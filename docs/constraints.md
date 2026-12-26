# Technical Constraints

What limits how IKEMEN Lab is built and distributed, and what it has to respect in IKEMEN GO.

---

## App

| Constraint | Detail |
|------------|--------|
| **Minimum macOS** | 12.0 (Monterey) |
| **UI** | AppKit, not SwiftUI |
| **Engine** | IKEMEN GO is installed separately and launched through `NSWorkspace`. IKEMEN Lab does not embed or link it |
| **Sandbox** | Off (`com.apple.security.app-sandbox` is `false`). The app edits files in the user's IKEMEN GO folder and runs external archive tools |
| **Distribution** | Developer ID signed and notarized DMG, built by `scripts/build-release.sh`. Not on the Mac App Store, which requires the sandbox |
| **Archives** | ZIP uses the system `ditto`. RAR, 7z and ACE run `unrar`, `7z` and `unace` from `/opt/homebrew/bin` |
| **Content** | Never bundle characters, stages or other copyrighted game content. Users supply their own |

---

## IKEMEN GO Engine Specifics

These are technical details discovered while integrating with IKEMEN GO that are important for future development.

### Configuration Files

| File | Format | Purpose |
|------|--------|---------|
| `save/config.ini` | INI | **Primary config** - IKEMEN GO reads settings from here |
| `save/config.json` | JSON | Secondary/legacy - Not actively used by engine |
| `save/stats.json` | JSON | Player statistics |

**Important**: When changing the active screenpack (Motif), update `save/config.ini`, NOT `config.json`. The engine ignores `config.json` for the Motif setting.

Example config.ini Motif line:
```ini
Motif            = data/Masters_Project/system.def
```

### Screenpack Structure

Screenpacks are stored in `data/` subdirectories:
- Default: `data/system.def` (or `data/big/system.def`)
- Custom: `data/[ScreenpackName]/system.def`

Each screenpack folder contains:
- `system.def` - Main screenpack definition
- `system.sff` - Sprites
- `system.snd` - Sounds
- `fight.def` - Lifebars definition
- `select.def` - Character/stage roster (we redirect to global)

### select.def Handling

When installing screenpacks, redirect their `select.def` to use the global one:
```ini
select = ../select.def       ; Points to data/select.def (managed by IKEMEN Lab)
```

This allows IKEMEN Lab to manage the roster independently of the screenpack.

### File Path Case Sensitivity

MUGEN/IKEMEN content often has **case mismatches** between DEF references and actual files:
- DEF may reference `Skeletor3.sff`
- Actual file may be `skeletor3.sff`

**Solution**: Always do case-insensitive file lookups when resolving paths from DEF files.

### Stage File Organization

Stages can be organized two ways:
1. **Folder-based**: `stages/StageName/StageName.def` + `StageName.sff`
2. **Loose files**: `stages/StageName.def` + `stages/StageName.sff`

Fullgame packages often use loose files. When importing, restructure into folders for cleaner organization.

### Fullgame Package Detection

A folder is considered a "fullgame" if it has 2+ of:
- `chars/` directory with character folders
- `stages/` directory with .def files  
- `data/` directory with screenpack files (system.def, system.sff)

Optional extras: `font/`, `sound/` directories.

---

## References

- [IKEMEN GO releases](https://github.com/ikemen-engine/Ikemen-GO/releases)
- [IKEMEN GO wiki](https://github.com/ikemen-engine/Ikemen-GO/wiki)
- [Notarizing macOS software](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)
