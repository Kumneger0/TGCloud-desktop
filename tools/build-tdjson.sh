#!/usr/bin/env bash
# Build libtdjson.so from the pinned tdlib/td tree already fetched for
# telegram-bot-api and install it into vendor/tdlib/<arch>/lib/.
#
# Usage: tools/build-tdjson.sh [--jobs N]
set -euo pipefail

TD_COMMIT="f10611ee1f03f91ddae8185483a1ccfd3d664668"

jobs=4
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
src="$work/src"
build="$work/build"
dest="$root/vendor/tdlib/$arch"
mkdir -p "$dest/lib"

if [ ! -d "$src/td/.git" ]; then
  echo "tdlib/td source not found at $src/td; run tools/build-local-bot-api.sh first." >&2
  exit 1
fi

got="$(git -C "$src/td" rev-parse HEAD)"
if [ "$got" != "$TD_COMMIT" ]; then
  echo "integrity failure: tdlib/td expected $TD_COMMIT got $got" >&2
  exit 1
fi

if [ ! -f "$build/CMakeCache.txt" ]; then
  gperf_bin="${GPERF:-$(command -v gperf || true)}"
  if [ -z "$gperf_bin" ]; then
    echo "gperf not found. Install it or set GPERF=/path/to/gperf." >&2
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
  cmake -S "$src" -B "$build" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_C_COMPILER="${CC:-clang}" -DCMAKE_CXX_COMPILER="${CXX:-clang++}" \
    -DGPERF_EXECUTABLE="$gperf_bin" \
    "${cmake_extra[@]}"
fi

cmake --build "$build" --target tdjson -j "$jobs"

if [ "$(uname -s)" = "Darwin" ]; then
  rm -f "$dest/lib"/libtdjson*.dylib
  src_dylib="$build/td/libtdjson.dylib"
  if [ -L "$src_dylib" ]; then
    real_src="$(cd "$(dirname "$src_dylib")" && readlink "$src_dylib")"
    case "$real_src" in
      /*) ;;
      *) real_src="$(dirname "$src_dylib")/$real_src" ;;
    esac
  else
    real_src="$src_dylib"
  fi
  real_base="$(basename "$real_src")"
  install -m 0755 "$real_src" "$dest/lib/$real_base"
  if [ "$real_base" != "libtdjson.dylib" ]; then
    ln -f "$dest/lib/$real_base" "$dest/lib/libtdjson.dylib"
  fi
  real_lib="$dest/lib/$real_base"
  soname="$(otool -D "$real_lib" 2>/dev/null | sed -n '2p' | xargs basename 2>/dev/null || echo "$real_base")"
  sha="$(shasum -a 256 "$real_lib" | cut -d' ' -f1)"
else
  rm -f "$dest/lib"/libtdjson.so*
  real_src="$(readlink -f "$build/td/libtdjson.so")"
  install -m 0755 "$real_src" "$dest/lib/$(basename "$real_src")"
  ln -f "$dest/lib/$(basename "$real_src")" "$dest/lib/libtdjson.so"
  real_lib="$(find "$dest/lib" -maxdepth 1 -type f -name 'libtdjson.so*' | head -n 1)"
  if [ -z "$real_lib" ]; then
    echo "error: libtdjson.so was not produced under $build/td" >&2
    exit 1
  fi
  soname="$(readelf -d "$real_lib" 2>/dev/null | sed -n 's/.*\[libtdjson\.so\([^]]*\)\].*/libtdjson.so\1/p' | head -n 1 || basename "$real_lib")"
  sha="$(sha256sum "$real_lib" | cut -d' ' -f1)"
fi

cat > "$dest/BUILDINFO" <<EOF
td_commit=$TD_COMMIT
arch=$arch
soname=$soname
file=$(basename "$real_lib")
sha256=$sha
built_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)
EOF

echo "installed $real_lib (soname $soname, sha256 $sha)"
