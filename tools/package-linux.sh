#!/usr/bin/env bash
# Package TGCloud for Linux into .tar.gz, .deb, and AppImage artifacts plus SHA256SUMS.txt.
#
# Usage: tools/package-linux.sh --version 0.1.0 [--out-dir dist] [--skip-appimage]
# Env:   WGPU_NATIVE_LIB=/path/to/libwgpu_native.so (default: /usr/local/lib/libwgpu_native.so)
#        APPIMAGETOOL=/path/to/appimagetool
set -euo pipefail

version=""
out_dir="dist"
skip_appimage=0

while [ $# -gt 0 ]; do
  case "$1" in
    --version) version="${2#v}"; shift 2 ;;
    --out-dir) out_dir="$2"; shift 2 ;;
    --skip-appimage) skip_appimage=1; shift ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

if [ -z "$version" ]; then
  echo "error: --version <X.Y.Z> is required" >&2
  exit 2
fi

root="$(cd -- "$(dirname -- "$0")/.." && pwd)"
case "$(uname -sm)" in
  "Linux x86_64")
    arch=x86_64
    vendor_arch=linux-x86_64
    deb_arch=amd64
    appimage_arch=x86_64
    ;;
  "Linux aarch64")
    arch=aarch64
    vendor_arch=linux-arm64
    deb_arch=arm64
    appimage_arch=aarch64
    ;;
  *)
    echo "unsupported host: $(uname -sm)" >&2
    exit 1
    ;;
esac

tgcloud_bin="$root/tgcloud"
tba_bin="$root/vendor/telegram-bot-api/$vendor_arch/bin/telegram-bot-api"
td_lib_dir="$root/vendor/tdlib/$vendor_arch/lib"
wgpu_lib="${WGPU_NATIVE_LIB:-/usr/local/lib/libwgpu_native.so}"
desktop_file="$root/packaging/linux/tgcloud.desktop"
icons_dir="$root/packaging/linux/icons"

for req in "$tgcloud_bin" "$tba_bin" "$wgpu_lib" "$desktop_file"; do
  if [ ! -f "$req" ]; then
    echo "error: required input missing: $req" >&2
    exit 1
  fi
done
for sz in 512x512 256x256 128x128 48x48; do
  if [ ! -f "$icons_dir/$sz/tgcloud.png" ]; then
    echo "error: required icon missing: $icons_dir/$sz/tgcloud.png" >&2
    exit 1
  fi
done

td_real="$(find "$td_lib_dir" -maxdepth 1 -type f -name 'libtdjson.so.*' | head -n 1 || true)"
if [ -z "$td_real" ]; then
  echo "error: libtdjson.so.* not found under $td_lib_dir" >&2
  exit 1
fi
td_soname="$(basename "$td_real")"

command -v patchelf >/dev/null 2>&1 || { echo "error: patchelf is required" >&2; exit 1; }
command -v dpkg-deb >/dev/null 2>&1 || { echo "error: dpkg-deb is required" >&2; exit 1; }

mkdir -p "$out_dir"
out_abs="$(cd -- "$out_dir" && pwd)"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT

# Prepare rpath-patched tgcloud binary once (never mutate ./tgcloud in-place).
staged_bin="$stage/tgcloud"
install -m 0755 "$tgcloud_bin" "$staged_bin"
patchelf --set-rpath '$ORIGIN/lib:$ORIGIN/../lib' "$staged_bin"

# Combined BUILDINFO
combined_info="$stage/BUILDINFO"
{
  echo "tgcloud_version=v$version"
  echo "arch=$vendor_arch"
  echo "tdjson_soname=$td_soname"
  if [ -f "$root/vendor/telegram-bot-api/$vendor_arch/BUILDINFO" ]; then
    echo ""
    echo "[telegram-bot-api]"
    cat "$root/vendor/telegram-bot-api/$vendor_arch/BUILDINFO"
  fi
  if [ -f "$root/vendor/tdlib/$vendor_arch/BUILDINFO" ]; then
    echo ""
    echo "[tdlib]"
    cat "$root/vendor/tdlib/$vendor_arch/BUILDINFO"
  fi
} > "$combined_info"

# ---------------------------------------------------------------------------
# 1. Portable .tar.gz
# ---------------------------------------------------------------------------
tar_name="tgcloud-v${version}-linux-${arch}"
tar_dir="$stage/$tar_name"
mkdir -p "$tar_dir/lib"
install -m 0755 "$staged_bin" "$tar_dir/tgcloud"
install -m 0755 "$tba_bin" "$tar_dir/telegram-bot-api"
install -m 0755 "$td_real" "$tar_dir/lib/$td_soname"
install -m 0755 "$wgpu_lib" "$tar_dir/lib/libwgpu_native.so"
install -m 0644 "$combined_info" "$tar_dir/BUILDINFO"
install -m 0644 "$root/README.md" "$tar_dir/README.md"

tar_path="$out_abs/${tar_name}.tar.gz"
tar -C "$stage" -czf "$tar_path" "$tar_name"
echo "created $tar_path"

# ---------------------------------------------------------------------------
# 2. Debian .deb
# ---------------------------------------------------------------------------
deb_root="$stage/deb"
mkdir -p \
  "$deb_root/DEBIAN" \
  "$deb_root/usr/lib/tgcloud/lib" \
  "$deb_root/usr/bin" \
  "$deb_root/usr/share/applications"

install -m 0755 "$staged_bin" "$deb_root/usr/lib/tgcloud/tgcloud"
install -m 0755 "$tba_bin" "$deb_root/usr/lib/tgcloud/telegram-bot-api"
install -m 0755 "$td_real" "$deb_root/usr/lib/tgcloud/lib/$td_soname"
install -m 0755 "$wgpu_lib" "$deb_root/usr/lib/tgcloud/lib/libwgpu_native.so"
ln -s ../lib/tgcloud/tgcloud "$deb_root/usr/bin/tgcloud"
install -m 0644 "$desktop_file" "$deb_root/usr/share/applications/tgcloud.desktop"
for sz in 512x512 256x256 128x128 48x48; do
  install -D -m 0644 "$icons_dir/$sz/tgcloud.png" "$deb_root/usr/share/icons/hicolor/$sz/apps/tgcloud.png"
done

cat > "$deb_root/DEBIAN/control" <<EOF
Package: tgcloud
Version: $version
Section: utils
Priority: optional
Architecture: $deb_arch
Maintainer: TGCloud Maintainers <noreply@github.com>
Depends: libc6, libstdc++6, libssl3 | libssl3t64, zlib1g, libwayland-client0, libxkbcommon0, libxcb1, libharfbuzz0b, libfreetype6, libfontconfig1, libdbus-1-3
Recommends: mpv, ffmpeg, zenity
Description: Linux desktop backup client for private Telegram channels
 TGCloud backs up user-selected files to a private Telegram channel through a
 managed local instance of Telegram's official Bot API server, with loopback
 HTTP Range streaming backed by TDLib.
EOF

deb_path="$out_abs/tgcloud_${version}_${deb_arch}.deb"
dpkg-deb --build --root-owner-group "$deb_root" "$deb_path" >/dev/null
echo "created $deb_path"

# ---------------------------------------------------------------------------
# 3. Universal AppImage
# ---------------------------------------------------------------------------
appimage_tool="${APPIMAGETOOL:-$(command -v appimagetool || true)}"
if [ "$skip_appimage" -eq 1 ]; then
  echo "skipped AppImage (--skip-appimage)"
elif [ -z "$appimage_tool" ]; then
  echo "error: appimagetool not found (pass --skip-appimage or set APPIMAGETOOL)" >&2
  exit 1
else
  appdir="$stage/TGCloud.AppDir"
  mkdir -p "$appdir/usr/bin" "$appdir/usr/lib"
  install -m 0755 "$staged_bin" "$appdir/usr/bin/tgcloud"
  install -m 0755 "$tba_bin" "$appdir/usr/bin/telegram-bot-api"
  install -m 0755 "$td_real" "$appdir/usr/lib/$td_soname"
  install -m 0755 "$wgpu_lib" "$appdir/usr/lib/libwgpu_native.so"
  install -m 0644 "$desktop_file" "$appdir/tgcloud.desktop"
  install -m 0644 "$icons_dir/256x256/tgcloud.png" "$appdir/tgcloud.png"
  ln -s tgcloud.png "$appdir/.DirIcon"
  cat > "$appdir/AppRun" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
HERE="$(dirname "$(readlink -f "$0")")"
exec "$HERE/usr/bin/tgcloud" "$@"
EOF
  chmod 0755 "$appdir/AppRun"

  appimage_path="$out_abs/TGCloud-v${version}-${appimage_arch}.AppImage"
  ARCH="$appimage_arch" APPIMAGE_EXTRACT_AND_RUN=1 "$appimage_tool" --no-appstream "$appdir" "$appimage_path"
  echo "created $appimage_path"
fi

# ---------------------------------------------------------------------------
# 4. SHA-256 checksums
# ---------------------------------------------------------------------------
(
  cd "$out_abs"
  rm -f SHA256SUMS.txt
  shopt -s nullglob
  files=( *.tar.gz *.deb *.AppImage )
  sha256sum "${files[@]}" > SHA256SUMS.txt
)
echo "created $out_abs/SHA256SUMS.txt"
