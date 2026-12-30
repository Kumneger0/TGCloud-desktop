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
  cmake -S "$src" -B "$build" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_C_COMPILER="${CC:-clang}" -DCMAKE_CXX_COMPILER="${CXX:-clang++}" \
    -DGPERF_EXECUTABLE="$gperf_bin"
fi

cmake --build "$build" --target tdjson -j "$jobs"

rm -f "$dest/lib"/libtdjson.so*
real_src="$(readlink -f "$build/td/libtdjson.so")"
install -m 0755 "$real_src" "$dest/lib/$(basename "$real_src")"
ln -f "$dest/lib/$(basename "$real_src")" "$dest/lib/libtdjson.so"

real_so="$(find "$dest/lib" -maxdepth 1 -type f -name 'libtdjson.so*' | head -n 1)"
if [ -z "$real_so" ]; then
  echo "error: libtdjson.so was not produced under $build/td" >&2
  exit 1
fi
soname="$(readelf -d "$real_so" 2>/dev/null | sed -n 's/.*\[libtdjson\.so\([^]]*\)\].*/libtdjson.so\1/p' | head -n 1 || basename "$real_so")"
sha="$(sha256sum "$real_so" | cut -d' ' -f1)"

cat > "$dest/BUILDINFO" <<EOF
td_commit=$TD_COMMIT
arch=$arch
soname=$soname
file=$(basename "$real_so")
sha256=$sha
built_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)
EOF

echo "installed $dest/lib/$(basename "$real_so") (soname $soname, sha256 $sha)"
