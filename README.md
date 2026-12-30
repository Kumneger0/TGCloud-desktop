# TGCloud

TGCloud is a Linux desktop backup application written in [Blood](https://github.com/anomalyco/blood) (`v0.0.26`) that backs up user-selected files to a private Telegram channel through a managed instance of Telegram's official self-hosted Local Bot API server (`tdlib/telegram-bot-api`).

## Features

- **Managed Local Bot API child process** (`manager.blood`): discovers and verifies the bundled `telegram-bot-api` binary, allocates a free `127.0.0.1` port, prevents duplicates with a PID lockfile + `SharedLocalBotApiManager`, polls readiness with bounded backoff, shuts down gracefully via `SIGTERM` (escalating to `SIGKILL` only on timeout), preserves persistent server state, and recovers from unexpected crashes.
- **Loopback-only security & redaction** (`config.blood`): enforces `127.0.0.1` only (rejects `https://api.telegram.org`, wildcard binds, and remote hosts), wraps secrets in `std.Redacted<str>`, passes `TELEGRAM_API_ID`/`TELEGRAM_API_HASH` via environment variables (not argv), and scrubs tokens/hashes/URLs from errors and stderr.
- **Local Bot API HTTP client** (`bot_api.blood`): built on Blood's `http.Client` and `schedule` packages; supports readiness checks, `getMe`, `getChat` + `getChatMember` channel permission verification, `sendMessage`, and zero-buffering `file://` URI `sendDocument` uploads up to 2000 MiB. Retries only retryable failures (honoring `retry_after` and exponential backoff with full jitter).
- **Reliable backup job store** (`state.blood`, `backup.blood`): streaming SHA-256 fingerprinting (fixed 64 KiB buffer), content deduplication against completed uploads, atomic `fsync` state persistence (`backup-jobs.json`), crash recovery of interrupted `Running` jobs, and mid-upload file-modification/deletion detection.

## Prerequisites

1. **Blood `v0.0.26`** with **Clang 19+** (for C23 `#embed` in `pkg/ui/linux`).
2. **`wgpu-native v29`** installed in `/usr/local/{include/webgpu,lib}` (Blood's external-package FFI build rejects headers under `~/.local`), plus Linux dev headers (`wayland-client`, `xkbcommon`, `xcb`, `harfbuzz`, `freetype2`, `fontconfig`, `dbus-1`).
   ```sh
   sudo mkdir -p /usr/local/include/webgpu /usr/local/lib
   sudo cp -r "$HOME/.local/wgpu-native/include/webgpu/." /usr/local/include/webgpu/
   sudo cp "$HOME/.local/wgpu-native/lib/libwgpu_native.so" /usr/local/lib/
   sudo ldconfig
   ```
3. **Local Bot API server binary**: build from pinned commits with:
   ```sh
   tools/build-local-bot-api.sh --jobs 2
   ```
   See [docs/local-bot-api.md](docs/local-bot-api.md) for dependencies, checksums, upgrading, and packaging.

## Build & Launch

```sh
export BLOOD_CC="$PWD/tools/blood-cc.sh"
blood check
blood lint
blood test
blood build tgcloud.main -o ./tgcloud

# Launch native desktop GUI window
./tgcloud

# Or use CLI subcommands
./tgcloud --help
./tgcloud status
./tgcloud verify
./tgcloud backup /path/to/file1 /path/to/file2
./tgcloud jobs
```

Configure `TELEGRAM_API_ID`, `TELEGRAM_API_HASH`, `TGCLOUD_BOT_TOKEN`, and `TGCLOUD_CHANNEL_ID` via environment variables, `.env`, or `config.toml` (see [docs/local-bot-api.md](docs/local-bot-api.md)). Never commit real credentials.
