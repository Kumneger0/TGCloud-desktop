#!/usr/bin/env bash
# Build Telegram's official Local Bot API server (tdlib/telegram-bot-api) from
# a pinned commit and install it into vendor/telegram-bot-api/<arch>/.
#
# Integrity: sources are fetched by full 40-hex commit SHA and verified with
# `git rev-parse` after checkout, so the exact tree is cryptographically pinned.
# There are no official prebuilt binaries upstream; we build from source.
#
# Usage: tools/build-local-bot-api.sh [--jobs N]
# Env:   GPERF=/path/to/gperf (optional), CC/CXX (default clang/clang++)
set -euo pipefail

# ---- pins (update together; see docs/local-bot-api.md "Upgrading") ----------
TBA_REPO="https://github.com/tdlib/telegram-bot-api.git"
TBA_COMMIT="5df614c91dab8662cfbb24a501ec89949fdcfebb"   # server version 10.5
TD_REPO="https://github.com/tdlib/td.git"
TD_COMMIT="f10611ee1f03f91ddae8185483a1ccfd3d664668"    # submodule pin of TBA_COMMIT
# -----------------------------------------------------------------------------

jobs=2   # the build needs ~2-3 GB RAM per job for the largest TUs
while [ $# -gt 0 ]; do
  case "$1" in
    --jobs) jobs="$2"; shift 2 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

root="$(cd -- "$(dirname -- "$0")/.." && pwd)"
case "$(uname -sm)" in
  "Linux x86_64")  arch=linux-x86_64 ;;
  "Linux aarch64") arch=linux-arm64 ;;
  "Darwin arm64")  arch=macos-arm64 ;;
  "Darwin x86_64") arch=macos-x86_64 ;;
  *) echo "unsupported host: $(uname -sm)" >&2; exit 1 ;;
esac
work="$root/.build/telegram-bot-api"
dest="$root/vendor/telegram-bot-api/$arch"
mkdir -p "$work" "$dest/bin"

fetch_pinned() { # repo commit dir
  local repo="$1" commit="$2" dir="$3"
  if [ ! -d "$dir/.git" ]; then
    git init -q "$dir"
    git -C "$dir" remote add origin "$repo"
  fi
  git -C "$dir" fetch -q --depth 1 origin "$commit"
  git -C "$dir" checkout -q --force FETCH_HEAD
  local got; got="$(git -C "$dir" rev-parse HEAD)"
  if [ "$got" != "$commit" ]; then
    echo "integrity failure: $repo expected $commit got $got" >&2; exit 1
  fi
  echo "verified $repo @ $commit"
}

fetch_pinned "$TBA_REPO" "$TBA_COMMIT" "$work/src"
fetch_pinned "$TD_REPO" "$TD_COMMIT" "$work/src/td"

gperf_bin="${GPERF:-$(command -v gperf || true)}"
if [ -z "$gperf_bin" ]; then
  echo "gperf not found. Install it (apt install gperf) or set GPERF=/path/to/gperf." >&2
  echo "Without root: apt-get download gperf && dpkg -x gperf_*.deb ./gperf-root" >&2
  exit 1
fi

cmake_extra=()
if [ "$(uname -s)" = "Darwin" ]; then
  if [ -z "${OPENSSL_ROOT_DIR:-}" ] && command -v brew >/dev/null 2>&1; then
    OPENSSL_ROOT_DIR="$(brew --prefix openssl@3 2>/dev/null || true)"
  fi
  if [ -n "${OPENSSL_ROOT_DIR:-}" ]; then
    cmake_extra+=("-DOPENSSL_ROOT_DIR=$OPENSSL_ROOT_DIR")
  fi
fi

cmake -S "$work/src" -B "$work/build" \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_C_COMPILER="${CC:-clang}" -DCMAKE_CXX_COMPILER="${CXX:-clang++}" \
  -DGPERF_EXECUTABLE="$gperf_bin" \
  -DCMAKE_INSTALL_PREFIX="$dest" \
  "${cmake_extra[@]}"
cmake --build "$work/build" --target telegram-bot-api -j "$jobs"
install -m 0755 "$work/build/telegram-bot-api" "$dest/bin/telegram-bot-api"

ver="$("$dest/bin/telegram-bot-api" --version 2>&1 | head -1 || true)"
if command -v sha256sum >/dev/null 2>&1; then
  sha="$(sha256sum "$dest/bin/telegram-bot-api" | cut -d' ' -f1)"
else
  sha="$(shasum -a 256 "$dest/bin/telegram-bot-api" | cut -d' ' -f1)"
fi
cat > "$dest/BUILDINFO" <<EOF
telegram_bot_api_commit=$TBA_COMMIT
td_commit=$TD_COMMIT
arch=$arch
version=$ver
sha256=$sha
built_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)
EOF
echo "installed $dest/bin/telegram-bot-api ($ver, sha256 $sha)"
