<p align="center">
  <img src="packaging/linux/icons/128x128/tgcloud.png" width="112" alt="TGCloud logo" />
</p>

<h1 align="center">TGCloud Desktop</h1>

<p align="center">
  A native desktop backup client (Linux, macOS, Windows) written in <a href="https://github.com/anomalyco/blood">Blood</a> that turns your private Telegram channel into <strong>unlimited cloud storage</strong> using Telegram's self-hosted <strong>Local Bot API server</strong> (up to 2 GB per file).
</p>

---

## Screenshots

### Dark Mode · File Browser
![TGCloud Dark Mode File Browser](docs/screenshots/tgcloud-dark.png)

### Light Mode · Grid View
![TGCloud Light Mode Grid View](docs/screenshots/tgcloud-light.png)

---

## Features

- **Native file browser**:
  - Quick Places sidebar (`Home`, `Desktop`, `Documents`, `Downloads`, `Pictures`, `Videos`, and `Telegram Vault`).
  - Clickable breadcrumbs, live search, sorting (`Name`, `Size`, `Modified`), hidden-file toggle, `List` / `Grid` views, and dark/light themes.
  - Multi-select files and folders with inline sync badges (`Synced`, `Cloud Only` when deleted locally, `Changed`, `Queued`, `Failed`).
- **Categorized Telegram Vault**:
  - Organizes backups into **Images**, **Videos**, **Documents**, **Audio**, **Archives**, and **Cloud Only** with per-category counts and sizes.
  - Search and pagination (60 items per page) to keep large libraries fast to browse.
  - In-app image and video thumbnail preview, plus SHA-256-verified **Restore** to the original path or any folder you choose (without overwriting existing files).
- **Auto-Backup**:
  - Pick specific folders or files in the **Auto-Backup** drawer (or via CLI) to watch automatically for changes.
  - Waits for writes to settle before uploading, skips temp/build files (`.git`, `node_modules`, `*.tmp`, `*.part`, `*.crdownload`), and keeps Telegram backups (`Cloud Only`) intact when files are deleted locally.
  - Starts the local Bot API server on demand and stops it automatically after 60 seconds of inactivity.
  - Optional one-click `systemd --user` background service so backups keep running even when the app window is closed.
- **Private & reliable**:
  - Runs Telegram's official Local Bot API server locally on `127.0.0.1` — uploads up to 2 GB per file with no third-party servers.
  - Skips duplicate uploads, resumes cleanly after interruptions, retries transient errors, and stores credentials privately in `~/.config/tgcloud/config.toml` (mode `0600`).

---

## Setup (What You Need)

Before your first backup, prepare:

1. A **bot token** created via `@BotFather`.
2. Your Telegram **API ID** and **API Hash** from [my.telegram.org](https://my.telegram.org).
3. A **private Telegram channel** with your bot added as an admin (with permission to post messages).

Enter these in the in-app **Settings** drawer, or set `TELEGRAM_API_ID`, `TELEGRAM_API_HASH`, `TGCLOUD_BOT_TOKEN`, and `TGCLOUD_CHANNEL_ID` via environment variables or a `.env` file. Never commit real credentials.

---

## Installation

Download the latest release from **GitHub Releases**, verify `SHA256SUMS.txt`, and pick your platform:

### Linux (`.deb`, `AppImage`, `.tar.gz`)

```sh
sha256sum -c SHA256SUMS.txt

# Option 1: Debian / Ubuntu (.deb)
sudo apt install ./tgcloud_*_amd64.deb

# Option 2: Universal AppImage
chmod +x TGCloud-v*-x86_64.AppImage
./TGCloud-v*-x86_64.AppImage

# Option 3: Portable archive (.tar.gz)
tar -xzf tgcloud-v*-linux-x86_64.tar.gz
./tgcloud-v*-linux-x86_64/tgcloud
```

Optional Linux tools: `ffmpeg` (video thumbnails) and `zenity` (native file/folder pickers).

### macOS (Apple Silicon `.dmg`)

1. Download `TGCloud-v*-macos-arm64.dmg` and open it.
2. Drag **TGCloud** into **Applications**.
3. Because builds are not yet notarized with an Apple Developer ID, on first launch go to **System Settings → Privacy & Security → Open Anyway** (or run `xattr -cr /Applications/TGCloud.app`).

### Windows (`.zip`)

1. Download `tgcloud-v*-windows-x86_64.zip` and extract it to a folder of your choice.
2. Run `tgcloud.exe`.

---

## CLI Usage

```sh
tgcloud                              # Launch the native GPU desktop window (set TGCLOUD_UI=web for Web UI)
tgcloud gui                          # Launch the native GPU desktop window
tgcloud web [--port N] [--no-open]   # Run the optional loopback Web UI in your browser
tgcloud status                       # Check server binary and job queue summary
tgcloud verify                       # Verify bot token and channel access
tgcloud backup <file>...             # Back up files to your Telegram channel
tgcloud jobs                         # List backup jobs and Telegram message IDs
tgcloud restore <job_id> [--to <dir>] # Restore a backed-up file (SHA-256 verified)
tgcloud watch add <path>             # Add a folder or file to Auto-Backup
tgcloud watch enable                 # Turn Auto-Backup on (also: disable, list, remove, status)
tgcloud watch install-service        # Enable background watcher (systemd --user)
tgcloud watch uninstall-service      # Stop and remove background watcher
tgcloud --help                       # Show full help
```

### Having blurry or soft fonts in the GPU window?

TGCloud defaults to the native GPU window. On some Linux/1080p (non-HiDPI) displays, GPU-rendered text can look soft or blurry because it doesn't use native browser/OS subpixel font rendering.

If you run into that, switch to the local Web UI with `TGCLOUD_UI=web` (or run `tgcloud web`) — it runs from the same binary on `127.0.0.1` and renders with your browser's crisp native fonts. If you already keep a browser open, `tgcloud web --no-open` adds minimal memory (~17 MiB for the server plus one tab).

---

## Building from Source

### Prerequisites
- **Blood `v0.0.26`** with **Clang 19+**.
- **`wgpu-native v29.0.1.1`** in `/usr/local/{include/webgpu,lib}`, plus Linux dev libraries (`wayland-client`, `xkbcommon`, `xcb`, `harfbuzz`, `freetype2`, `fontconfig`, `dbus-1`, `openssl`, `zlib`).
- Build the pinned Local Bot API server and TDLib binaries (see [docs/local-bot-api.md](docs/local-bot-api.md)):
  ```sh
  tools/build-local-bot-api.sh --jobs 2
  tools/build-tdjson.sh --jobs 2
  ```

### Build & Run

```sh
export BLOOD_CC="$PWD/tools/blood-cc.sh"
blood check
blood test
blood build tgcloud.main -o ./tgcloud

# Launch from a source checkout
tools/run-tgcloud.sh
```

See [docs/local-bot-api.md](docs/local-bot-api.md) for architecture and upgrade notes.
