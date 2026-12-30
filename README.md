<p align="center">
  <img src="packaging/linux/icons/128x128/tgcloud.png" width="112" alt="TGCloud logo" />
</p>

<h1 align="center">TGCloud Desktop</h1>

<p align="center">
  A native Linux desktop backup client written in <a href="https://github.com/anomalyco/blood">Blood</a> (<code>v0.0.26</code>) that backs up files and folders to a private Telegram channel via Telegram's self-hosted <strong>Local Bot API server</strong>, with chunked <strong>HTTP Range streaming</strong> into <code>mpv</code> powered by <code>libtdjson.so</code>.
</p>

---

## Screenshots

> Captured with synthetic demo data (`tgcloud screenshot-demo`) — no real files, paths, or credentials.

### Dark Mode · Cloud Drive File Browser
![TGCloud Dark Mode File Browser](docs/screenshots/tgcloud-dark.png)

### Light Mode · Grid View
![TGCloud Light Mode Grid View](docs/screenshots/tgcloud-light.png)

---

## Features

- **A1 · Cloud Drive file browser** (`browser.blood`, `gui.blood`):
  - Quick Places sidebar (`Home`, `Desktop`, `Documents`, `Downloads`, `Pictures`, `Videos`, and `Telegram Vault`).
  - Clickable breadcrumbs, live search filter, folders-first sorting (`Name`, `Size`, `Modified`), hidden-file toggle, and `List` / `Grid` views.
  - Inline Telegram sync badges (`Synced #msg`, `Changed`, `Queued`, `Retry`, `Failed`, `N synced`, `Local`).
  - Multi-select files and folders (recursive expansion skipping symlinks) with a bottom **Back Up to Telegram** bar and dark/light theme switch.
- **In-app image preview & chunked video/audio streaming** (`tdjson.blood`, `stream.blood`, `preview.blood`):
  - Pure-Blood C-ABI binding to pinned `libtdjson.so.1.8.71`.
  - Loopback-only `127.0.0.1` HTTP/1.1 `Range` (`200`/`206`/`416`) streaming server pulling 512 KiB chunks via TDLib `downloadFile` into `mpv` without downloading the full file.
  - GPU image and video-poster preview inside the right-edge Preview drawer (local files zero-download; cloud-only Vault images fetched on demand into `temp_dir`).
- **Managed Local Bot API child process** (`manager.blood`):
  - Discovers and verifies the bundled `telegram-bot-api` binary, allocates an ephemeral `127.0.0.1` port, prevents duplicate instances with a PID lockfile, polls readiness with bounded backoff, shuts down gracefully (`SIGTERM` → `SIGKILL` on timeout), and recovers cleanly from crashes.
- **Loopback-only security & secret redaction** (`config.blood`):
  - Strictly binds to `127.0.0.1` (blocks `https://api.telegram.org`, wildcard binds, and remote hosts).
  - Keeps credentials in `std.Redacted<str>`, passes secrets only via child env vars (never argv), scrubs tokens/hashes from errors/stderr, and saves user config atomically with mode `0600`.
- **Reliable backup job store** (`state.blood`, `backup.blood`, `bot_api.blood`):
  - Streaming SHA-256 fingerprinting (fixed 64 KiB buffer), content deduplication, zero-buffering `file://` URI uploads up to 2000 MiB, atomic `fsync` state writes (`backup-jobs.json`), crash recovery of interrupted `Running` jobs, and bounded retries honoring `retry_after`.

---

## Installation (Prebuilt Linux Releases)

Download the latest release from **GitHub Releases**, verify `SHA256SUMS.txt`, and pick your preferred package:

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

All packages bundle `telegram-bot-api`, `libtdjson.so.1.8.71`, and `libwgpu_native.so` with `$ORIGIN/lib` `RUNPATH`, so no `LD_LIBRARY_PATH` or manual library setup is needed. Recommended runtime tools for media preview/playback: `mpv`, `ffmpeg`, and `zenity`.

---

## Building from Source

### Prerequisites
1. **Blood `v0.0.26`** with **Clang 19+** (required for C23 `#embed` in `pkg/ui/linux`).
2. **`wgpu-native v29.0.1.1`** installed in `/usr/local/{include/webgpu,lib}`, plus Linux dev libraries (`wayland-client`, `xkbcommon`, `xcb`, `harfbuzz`, `freetype2`, `fontconfig`, `dbus-1`, `openssl`, `zlib`).
3. **Bundled TDLib binaries** (built from pinned commits — see [docs/local-bot-api.md](docs/local-bot-api.md)):
   ```sh
   tools/build-local-bot-api.sh --jobs 2
   tools/build-tdjson.sh --jobs 2
   ```

### Build, Test & Launch

```sh
export BLOOD_CC="$PWD/tools/blood-cc.sh"
blood check
blood lint browser.blood gui.blood tdjson.blood stream.blood preview.blood main.blood
blood test
blood build tgcloud.main -o ./tgcloud

# Launch native desktop GUI (sets LD_LIBRARY_PATH for vendor/tdlib)
tools/run-tgcloud.sh
```

*(Optional)* To run bare `./tgcloud` and all `blood test` cohorts without `tools/run-tgcloud.sh`:
```sh
sudo cp -a vendor/tdlib/linux-x86_64/lib/libtdjson.so* /usr/local/lib/ && sudo ldconfig
```

### Regenerating README Screenshots

```sh
tools/run-tgcloud.sh screenshot-demo docs/screenshots/tgcloud-dark.png
tools/run-tgcloud.sh screenshot-demo docs/screenshots/tgcloud-light.png --light --grid
```

---

## CLI Usage

```sh
tools/run-tgcloud.sh                 # Launch native desktop GUI
tools/run-tgcloud.sh status          # Check Local Bot API binary & job queue summary
tools/run-tgcloud.sh verify          # Start server, verify bot & channel, stop cleanly
tools/run-tgcloud.sh backup <file>…  # Enqueue and upload files via Local Bot API
tools/run-tgcloud.sh jobs            # List backup jobs & Telegram message IDs
tools/run-tgcloud.sh stream <job_id> # Stream a backed-up video/audio into mpv
tools/run-tgcloud.sh --help          # Show full help
```

Configure `TELEGRAM_API_ID`, `TELEGRAM_API_HASH`, `TGCLOUD_BOT_TOKEN`, and `TGCLOUD_CHANNEL_ID` via the **Settings** drawer (`~/.config/tgcloud/config.toml`, mode `0600`), environment variables, or `.env`. Never commit real credentials. See [docs/local-bot-api.md](docs/local-bot-api.md) for architecture and upgrade notes.

---

## Automated SemVer Releases (GitHub Actions)

Commits stay on `main` without automatically releasing. When you're ready to ship, go to **Actions → Release → Run workflow** and click **Run workflow** (default `bump: auto`):

- **Pre-1.0 (`0.x`) mode (default):**
  - First release → `v0.1.0`
  - `feat!:`, `BREAKING CHANGE:`, or `feat:` → **minor** (`0.1.0` → `0.2.0`)
  - `fix:` / other commits → **patch** (`0.1.0` → `0.1.1`)
  - Stays on `0.x` until you explicitly check `promote_v1` to release `v1.0.0`.
- Builds, tests, packages `.tar.gz`, `.deb`, `AppImage`, and `SHA256SUMS.txt`, smoke-tests the standalone binary, tags the commit, and publishes the GitHub Release with grouped changelog notes.
