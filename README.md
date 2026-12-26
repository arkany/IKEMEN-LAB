# IKEMEN Lab

A **Mac-native Content Management System (CMS)** for the MUGEN community.

IKEMEN Lab transforms how you interact with [IKEMEN GO](https://github.com/ikemen-engine/Ikemen-GO), the open-source fighting game engine. Instead of manually editing text files like `select.def`, IKEMEN Lab provides a visual, searchable database for your characters, stages, and screenpacks.

Use it to build, organize, and curate your fighting game roster with the ease of a modern photo or music library.

![macOS](https://img.shields.io/badge/macOS-12.0+-blue)
![Swift](https://img.shields.io/badge/Swift-5.9-orange)
![License](https://img.shields.io/badge/license-MIT-green)

> ⚠️ **Early release** — This project is in active development. Feedback welcome!

---

## ✨ Features

### Library Organization
- **Visual Database** — Browse your collection with rich thumbnails extracted directly from sprite files (SFF)
- **Collections System** — Create curations like "Marvel vs. Capcom 2" or "Street Fighter III" and switch between them instantly
- **Screenpacks and Lifebars** — Mix any lifebars with any screenpack, and give each collection its own
- **Smart Filtering** — Instantly find content by name, author, or status
- **Toggle Content** — Enable or disable characters/stages without deleting files

### Content Ingestion
- **Drag-and-Drop Import** — Drop archives or folders with characters, stages, screenpacks or lifebars, whatever their layout
- **Checks on Install** — Points out missing files right away
- **Safe Updates** — Files you replace go to the Trash
- **Duplicate Detection** — Automatically identifies duplicate content and prompts for resolution
- **Auto-Sanitization** — Cleans filenames to ensure compatibility with the engine
- **Format Support** — Handles standard MUGEN/IKEMEN folder structures automatically

### Asset Management
- **Metadata Inspector** — View detailed stats: author, version date, palette count, and local file paths
- **Move List Viewer** — Native parsing of `.cmd` files to display move lists (↓↘→ + LP)
- **Select Screen Editor** — Drag and drop to rearrange your roster order visually
- **Stage Size Indicators** — Automatically detects Standard, Wide, or Extra Wide stages

### Dashboard
- **Asset Overview** — Track library growth with beautiful statistics graphs
- **Storage Monitoring** — Keep an eye on VRAM keys and disk usage
- **One-Click Launch** — Boot IKEMEN GO directly from the CMS with your active configuration

---

## 📸 Screenshots

<!-- TODO: Add screenshots -->
<img width="1528" height="944" alt="image" src="https://github.com/user-attachments/assets/512e8ef8-7843-44ca-aca9-62332db89dbd" />
<img width="1528" height="944" alt="image" src="https://github.com/user-attachments/assets/4c542d66-870e-4b1a-92f1-b889510d33f8" />
<img width="1528" height="944" alt="image" src="https://github.com/user-attachments/assets/701c5609-da2d-435d-ab43-f6358ce24c24" />


---

## 📋 Requirements

- **macOS 12.0** (Monterey) or later
- **IKEMEN GO** installed separately — [Download from GitHub](https://github.com/ikemen-engine/Ikemen-GO/releases)
- **Archives:** ZIP and 7z files open without extra tools, and most RAR files should too. If one doesn't, install 7-Zip from [Homebrew](https://brew.sh) with `brew install sevenzip`. ACE files need `unace`, or extract them yourself and drop the folder.

---

## 🚀 Installation

1. Download the latest release from [Releases](../../releases)
2. Unzip and drag **IKEMEN Lab.app** to your Applications folder
3. **First launch:** Right-click → Open → "Open Anyway" (required for unsigned apps)
4. Point to your IKEMEN GO installation when prompted

---

## 🎮 Usage

### Importing Assets
1. Download characters/stages from communities like [MUGEN Archive](https://mugenarchive.com)
2. Drag the ZIP/RAR file directly onto IKEMEN Lab
3. The CMS extracts, validates, and indexes the content into your library

### Curating your Roster
- **Grid/List View** — Toggle between visual grid or detailed list layouts
- **Context Actions** — Right-click any asset to Reveal in Finder, Toggle Status, or Uninstall
- **Collections** — Use the sidebar to create new game profiles (rosters)

### Launching
- Click **Launch Game** on the Dashboard or use ⌘L to start the engine with your currently active collection.

---

## 🗺️ Roadmap
You can help us decide! Add your request in [Issues](../../issues).

### Upcoming Features
- 🎬 **Animated Previews** — View idle animations directly in the browser
- 🧩 **More Add-ons** — Manage sound packs and storyboards
- 🌐 **More Web Import sites** — The Safari extension supports MUGEN Archive today; MUGEN Free For All and MUGEN Fighters Guild are next
- 📡 **Remote Management** — Manage headless IKEMEN instances

**Vote on features!** Add a 👍 to the [issues](../../issues) you want most.

---

## 🛠️ Building from Source

Requires Xcode 16.3+ (for GRDB 7). The built app runs on macOS 12.0+.

### Development Build

```bash
# Clone the repo
git clone https://github.com/arkany/ikemen-lab.git
cd ikemen-lab

# Open in Xcode
open "IKEMEN Lab.xcodeproj"

# Build and run (⌘R)
```

### Tests

`swift test` runs the tests for everything outside the user interface, as GitHub does for each push. In Xcode, ⌘U runs them inside the app.

### Release Builds

`scripts/build-release.sh` produces a signed and notarized DMG for distribution.

**Prerequisites:**

- A "Developer ID Application" certificate installed in your login keychain
- Your Apple Developer **Team ID**
- An **app-specific password** for notarization, stored as a notarytool keychain profile:
  ```bash
  xcrun notarytool store-credentials "<NOTARY_PROFILE>" \
      --apple-id "<your-apple-id>" --team-id "<TEAM_ID>"
  ```

**Configure and run:**

```bash
# Copy the env template and fill in TEAM_ID + NOTARY_PROFILE
cp .env.example .env
$EDITOR .env

# Build, sign, notarize, and package into a DMG
./scripts/build-release.sh

# Skip notarization for local testing
SKIP_NOTARIZE=1 ./scripts/build-release.sh
```

The output DMG lands at the repo root (e.g. `IKEMEN Lab-v1.0.1.dmg`).

> **Note:** The release version comes from `MARKETING_VERSION` in the Xcode project. Bump it there, for every target, when cutting a new release.

---

## 🤝 Contributing

Feedback and contributions are welcome!

- **Bug reports** → [Open an Issue](../../issues)
- **Feature requests** → [Open an Issue](../../issues)
- **Pull requests** → Fork, branch, and submit

---

## 📄 License

MIT License.

---

## 🙏 Acknowledgments

- [IKEMEN GO](https://github.com/ikemen-engine/Ikemen-GO) — The engine that makes this all possible
- [MUGEN](https://elecbyte.com/) — The original fighting game engine
- The MUGEN/IKEMEN community for decades of amazing content

---

**IKEMEN Lab is not affiliated with Elecbyte or the IKEMEN GO project.**
