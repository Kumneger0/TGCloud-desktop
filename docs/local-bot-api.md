# Local Bot API Server Integration

TGCloud manages Telegram's official self-hosted Local Bot API server ([`tdlib/telegram-bot-api`](https://github.com/tdlib/telegram-bot-api)) as a child process bound exclusively to `127.0.0.1`. It never falls back to `https://api.telegram.org`.

## Architecture

```text
TGCloud desktop application (Blood v0.0.26)
  ├── LocalBotApiManager (manager.blood)
  │     └── spawns/monitors telegram-bot-api --local on 127.0.0.1:<port>
  ├── Bot API HTTP client (bot_api.blood, over http.ClientFetch)
  │     └── loopback HTTP JSON requests (file:///abs/path uploads, zero heap buffering)
  ├── BackupStore (state.blood, streaming SHA-256 + atomic fsync writes)
  └── Batch runner (backup.blood, bounded retries + jitter + retry_after + crash recovery)
        └── Telegram infrastructure → user's private Telegram channel
```

## Pinned Server Version & Build

Upstream publishes source only (no official prebuilt binaries). `tools/build-local-bot-api.sh` fetches and verifies exact 40-hex commit SHAs via `git rev-parse`:

| Component | Pinned Commit | Version / License |
|---|---|---|
| `tdlib/telegram-bot-api` | `5df614c91dab8662cfbb24a501ec89949fdcfebb` | Bot API 10.5 — Boost Software License 1.0 |
| `tdlib/td` (submodule) | `f10611ee1f03f91ddae8185483a1ccfd3d664668` | Boost Software License 1.0 |

Supported Linux architectures:
- `linux-x86_64` (built and verified on Ubuntu 24.04 x86_64)
- `linux-arm64` (supported by the script; build natively on arm64 host — do not assume cross-arch binaries run)

Runtime shared-library dependencies (verified via `ldd` on `linux-x86_64`):
- `libssl.so.3`, `libcrypto.so.3` (OpenSSL 3)
- `libz.so.1` (zlib)
- `libstdc++.so.6`, `libgcc_s.so.1`, `libm.so.6`, `libc.so.6`

Build-only dependencies: CMake 3.10+, C++17 compiler (Clang or GCC), `gperf`, OpenSSL and zlib headers.

### Build and verify

```sh
tools/build-local-bot-api.sh --jobs 2
```

This installs the binary and a `BUILDINFO` file (commits, arch, version, SHA-256, build timestamp) into `vendor/telegram-bot-api/<arch>/bin/telegram-bot-api`. Compiled binaries are excluded from Git via `.gitignore`; distribute them alongside the packaged TGCloud binary as release artifacts (`<exe_dir>/telegram-bot-api` or `vendor/telegram-bot-api/<arch>/bin/telegram-bot-api`).

### Upgrading

1. Choose a new `tdlib/telegram-bot-api` commit SHA and its matching `td` submodule commit SHA.
2. Update `TBA_COMMIT` and `TD_COMMIT` in `tools/build-local-bot-api.sh`.
3. Rebuild with `tools/build-local-bot-api.sh --jobs 2` and inspect `BUILDINFO`.
4. Verify `file://` URI parsing (`get_local_file_path`), signal handling (`SignalType::Quit`), and CLI flags remain compatible.
5. Run `blood check`, `blood lint`, `blood test`, and `blood build tgcloud.main -o ./tgcloud`.

## Binary Discovery Order

`resolve_server_binary` checks:
1. Explicitly configured `TGCLOUD_BOT_API_BIN` / `ServerConfig.server_binary` (fails immediately if missing or non-executable).
2. `<tgcloud_exe_dir>/telegram-bot-api`
3. `<tgcloud_exe_dir>/vendor/telegram-bot-api/<arch>/bin/telegram-bot-api`
4. `<tgcloud_exe_parent>/vendor/telegram-bot-api/<arch>/bin/telegram-bot-api`
5. `vendor/telegram-bot-api/<arch>/bin/telegram-bot-api` (relative to working directory)

`verify_server_binary` runs `<path> --version` with a 5-second timeout before trusting the executable.

## Runtime Configuration

Pass credentials via environment variables, `.env`, or `config.toml` (never commit real secrets). Example placeholders:

```toml
# config.toml (placeholders only — do not commit real values)
TELEGRAM_API_ID = "12345678"
TELEGRAM_API_HASH = "replace_with_api_hash_from_my_telegram_org"
TGCLOUD_BOT_TOKEN = "123456789:replace_with_botfather_token"
TGCLOUD_CHANNEL_ID = "-1001234567890"
TGCLOUD_PORT = "0"
```

Defaults:
- `TGCLOUD_BIND_HOST`: `127.0.0.1` (any other host is rejected by `ServerConfig.validate` and `LocalEndpoint.parse_local`).
- `TGCLOUD_PORT`: `0` (allocates an unused loopback port via `std.sys.Net.listen`).
- `TGCLOUD_DATA_DIR`: `$XDG_DATA_HOME/tgcloud` or `~/.local/share/tgcloud` (persistent `--dir`; preserved across restarts and shutdowns).
- `TGCLOUD_TEMP_DIR`: `$XDG_CACHE_HOME/tgcloud` or `~/.cache/tgcloud` (disk-backed ephemeral cache for uploads, previews, and TDLib streaming; cleaned on shutdown/clear; validated distinct from `data_dir` and never a system root).
- `TGCLOUD_STATE_FILE`: `<data_dir>/backup-jobs.json`.

## Process Lifecycle & Security

- **Credentials**: Passed to `telegram-bot-api` solely through child process environment variables (`TELEGRAM_API_ID`, `TELEGRAM_API_HASH`), never on the command line (avoiding `/proc/<pid>/cmdline` exposure). Bot tokens are wrapped in `std.Redacted<str>` and scrubbed from errors and stderr captures by `redact_secrets`.
- **Single-instance lock**: `tgcloud-bot-api.lock` inside `data_dir` prevents duplicate processes on the same state directory. Stale lockfiles pointing to dead PIDs (`ESRCH`) are recovered automatically. `SharedLocalBotApiManager` guards in-process access across threads with `Shared<Mutex<LocalBotApiManager>>`.
- **Readiness**: Polls `GET http://127.0.0.1:<port>/` with bounded exponential backoff (`schedule.exponential(50ms).capped(500ms)`) and accepts Telegram's JSON `404` envelope (`{"ok":false,"error_code":404,...}`), while detecting premature exit immediately and draining redacted stderr.
- **Shutdown**: Sends `SIGTERM` (handled as `SignalType::Quit` in `telegram-bot-api`), waits up to `shutdown_timeout_ms`, and escalates to `SIGKILL` (`IoChild.abort`) only on timeout. Cleans `temp_dir` contents and releases the lockfile while preserving persistent `data_dir` files (`tqueue.binlog`, `webhooks_db.binlog`, bot state).
- **Crash recovery**: If the child exits unexpectedly (`SIGKILL`, crash, etc.), `LocalBotApiManager.is_running()` reaps the handle and releases the lockfile so `restart_if_needed()` cleanly restarts it. Interrupted `Running` backup jobs are moved back to `RetryPending` when `BackupStore.open` reloads `backup-jobs.json`.

## Local File Upload Format

With `--local`, `telegram-bot-api` accepts `file:///absolute/percent-encoded/path` in `sendDocument`'s `document` field (`Client::get_input_file` -> `td_api::inputFileLocal`), up to `2000 MiB` (`MAX_LOCAL_UPLOAD_BYTES = 2_097_152_000`). TGCloud sends a small `application/json` request pointing to the `file://` URI, so file contents are never buffered in Blood heap memory.

Blood's `http.Client.Live` defaults to fail-closed (`allow_http: false`, `allow_private_ips: false`), so TGCloud explicitly wires `http.ClientFetch(local_http_fetch_config())` to allow loopback `http://127.0.0.1:<port>` while `LocalEndpoint` enforces `host == "127.0.0.1"` and rejects `api.telegram.org`.

## Moving an Existing Bot from Hosted Bot API

Per Telegram's documentation, if your bot was previously used on `https://api.telegram.org`, call `logOut` once against the hosted API before switching to the local server so updates and bot state transfer cleanly.

## Blood Toolchain Notes

- Pinned toolchain: `blood 0.0.26` (`toolchain: "0.0.26"` in `package.blood`).
- Installed via the official SHA-256-verified release archive into `~/.local/blood`.
- Dependencies are declared with `source: .Blood` in `package.blood` and locked with commit SHA + BLAKE3 hashes in `package.lock`.
- On slow or offline networks, point `BLOOD_PKG_OFFICIAL_REPO` to a local sparse checkout of `anomalyco/blood` at tag `v0.0.26` (with `BLOOD_PKG_ALLOW_LOCAL=1`).

## Local Web UI Security Model

`TGCLOUD_UI=web tgcloud` and `tgcloud web [--port N] [--no-open]` serve a self-contained single-page app from the same binary over loopback HTTP (`tgcloud` defaults to the native GPU window):

- **Loopback only**: Binds exclusively to `127.0.0.1` via `http.listen(port)`.
- **Session token**: Generates a 128-bit random token (`std.sys.Random.bytes(16)`) passed in the URL fragment (`#t=<token>`), never logged in referrers or server logs. The UI stores it in `sessionStorage`, strips the hash via `history.replaceState`, and sends `X-TGCloud-Token` on all `/api/*` requests (and `?t=` for `/api/file`).
- **Origin & Host checks**: Compares tokens in constant time and rejects requests with a `Host` or `Origin` outside `127.0.0.1:<port>` / `localhost:<port>`. Responses set `X-Content-Type-Options: nosniff`, `Cache-Control: no-store`, and `Referrer-Policy: no-referrer`.
- **Write-only secrets**: `/api/settings` returns `has_api_hash` / `has_bot_token` booleans only; plaintext secrets are never sent back to the browser.
- **File access allow-list**: `/api/file` only serves files inside `HOME` or recorded completed job `source_path` entries, and caps HTTP `Range` slices at 2 MiB via `std.sys.Fs.read_at`.
- **Lifecycle**: Stops any active preview stream and exits cleanly on `SIGINT`/`SIGTERM`, `POST /api/quit`, or after 90 s without a tab heartbeat ping (once a tab has connected).
