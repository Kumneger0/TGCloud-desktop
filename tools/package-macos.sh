#!/usr/bin/env bash
# Package TGCloud for macOS (arm64) as a self-contained TGCloud.app inside a .dmg image.
#
# Usage: tools/package-macos.sh --version 0.1.0 [--out-dir dist]
set -euo pipefail

version=""
out_dir="dist"

while [ $# -gt 0 ]; do
  case "$1" in
    --version) version="${2#v}"; shift 2 ;;
    --out-dir) out_dir="$2"; shift 2 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

if [ -z "$version" ]; then
  echo "error: --version <X.Y.Z> is required" >&2
  exit 2
fi

if [ "$(uname -s)" != "Darwin" ]; then
  echo "error: tools/package-macos.sh must run on macOS" >&2
  exit 1
fi

root="$(cd -- "$(dirname -- "$0")/.." && pwd)"
case "$(uname -m)" in
  arm64)  vendor_arch=macos-arm64; dmg_arch=arm64 ;;
  x86_64) vendor_arch=macos-x86_64; dmg_arch=x86_64 ;;
  *) echo "unsupported macOS arch: $(uname -m)" >&2; exit 1 ;;
esac

tgcloud_bin="$root/tgcloud"
tba_bin="$root/vendor/telegram-bot-api/$vendor_arch/bin/telegram-bot-api"
td_lib_dir="$root/vendor/tdlib/$vendor_arch/lib"
icons_dir="$root/packaging/linux/icons"

for req in "$tgcloud_bin" "$tba_bin" "$icons_dir/512x512/tgcloud.png"; do
  if [ ! -f "$req" ]; then
    echo "error: required input missing: $req" >&2
    exit 1
  fi
done

td_real="$(find "$td_lib_dir" -maxdepth 1 -type f -name 'libtdjson*.dylib' ! -name 'libtdjson.dylib' | head -n 1 || true)"
if [ -z "$td_real" ]; then
  td_real="$(find "$td_lib_dir" -maxdepth 1 -type f -name 'libtdjson.dylib' | head -n 1 || true)"
fi
if [ -z "$td_real" ]; then
  echo "error: libtdjson*.dylib not found under $td_lib_dir" >&2
  exit 1
fi
td_name="$(basename "$td_real")"

mkdir -p "$out_dir"
out_abs="$(cd -- "$out_dir" && pwd)"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT

app="$stage/TGCloud.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Frameworks" "$app/Contents/Resources"

# 1. Build TGCloud.icns from existing high-res RGBA PNG icon.
iconset="$stage/TGCloud.iconset"
mkdir -p "$iconset"
src_icon="$icons_dir/512x512/tgcloud.png"
for sz in 16 32 128 256 512; do
  sips -z "$sz" "$sz" "$src_icon" --out "$iconset/icon_${sz}x${sz}.png" >/dev/null
  double=$((sz * 2))
  if [ "$double" -le 512 ]; then
    sips -z "$double" "$double" "$src_icon" --out "$iconset/icon_${sz}x${sz}@2x.png" >/dev/null
  fi
done
iconutil -c icns "$iconset" -o "$app/Contents/Resources/TGCloud.icns"

# 2. Copy binaries & libraries.
install -m 0755 "$tgcloud_bin" "$app/Contents/MacOS/tgcloud"
install -m 0755 "$tba_bin" "$app/Contents/MacOS/telegram-bot-api"
install -m 0755 "$td_real" "$app/Contents/Frameworks/$td_name"
if [ "$td_name" != "libtdjson.dylib" ]; then
  ln -sf "$td_name" "$app/Contents/Frameworks/libtdjson.dylib"
fi

# 3. Bundle non-system dynamic libraries (e.g. Homebrew OpenSSL) & rewrite load paths.
is_system_lib() {
  case "$1" in
    /System/*|/usr/lib/*|@*) return 0 ;;
    *) return 1 ;;
  esac
}

bundle_deps() {
  local target="$1"
  local dep base
  while IFS= read -r dep; do
    [ -z "$dep" ] && continue
    if is_system_lib "$dep"; then
      continue
    fi
    base="$(basename "$dep")"
    if [ ! -f "$app/Contents/Frameworks/$base" ] && [ -f "$dep" ]; then
      install -m 0755 "$dep" "$app/Contents/Frameworks/$base"
      chmod u+w "$app/Contents/Frameworks/$base"
      install_name_tool -id "@loader_path/$base" "$app/Contents/Frameworks/$base"
      bundle_deps "$app/Contents/Frameworks/$base"
    fi
    if [ "$target" = "$app/Contents/MacOS/tgcloud" ] || [ "$target" = "$app/Contents/MacOS/telegram-bot-api" ]; then
      install_name_tool -change "$dep" "@executable_path/../Frameworks/$base" "$target"
    else
      install_name_tool -change "$dep" "@loader_path/$base" "$target"
    fi
  done < <(otool -L "$target" | tail -n +2 | awk '{print $1}')
}

# Rewrite libtdjson reference on tgcloud explicitly first.
while IFS= read -r dep; do
  case "$dep" in
    *libtdjson*.dylib)
      install_name_tool -change "$dep" "@executable_path/../Frameworks/$td_name" "$app/Contents/MacOS/tgcloud"
      ;;
  esac
done < <(otool -L "$app/Contents/MacOS/tgcloud" | tail -n +2 | awk '{print $1}')

install_name_tool -id "@loader_path/$td_name" "$app/Contents/Frameworks/$td_name"
bundle_deps "$app/Contents/MacOS/tgcloud"
bundle_deps "$app/Contents/MacOS/telegram-bot-api"
bundle_deps "$app/Contents/Frameworks/$td_name"

# 4. Info.plist & BUILDINFO
cat > "$app/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key>
  <string>TGCloud</string>
  <key>CFBundleDisplayName</key>
  <string>TGCloud</string>
  <key>CFBundleIdentifier</key>
  <string>dev.tgcloud.desktop</string>
  <key>CFBundleVersion</key>
  <string>$version</string>
  <key>CFBundleShortVersionString</key>
  <string>$version</string>
  <key>CFBundleExecutable</key>
  <string>tgcloud</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleIconFile</key>
  <string>TGCloud</string>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>LSMinimumSystemVersion</key>
  <string>13.0</string>
</dict>
</plist>
EOF

{
  echo "tgcloud_version=v$version"
  echo "arch=$vendor_arch"
  echo "tdjson_file=$td_name"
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
} > "$app/Contents/Resources/BUILDINFO"

# 5. Ad-hoc sign (required for Apple Silicon after install_name_tool).
codesign --force --deep --sign - "$app"

# 6. Wrap in .dmg with /Applications shortcut.
dmg_root="$stage/dmg"
mkdir -p "$dmg_root"
cp -R "$app" "$dmg_root/TGCloud.app"
ln -s /Applications "$dmg_root/Applications"

dmg_path="$out_abs/TGCloud-v${version}-macos-${dmg_arch}.dmg"
rm -f "$dmg_path"
hdiutil create -volname "TGCloud" -srcfolder "$dmg_root" -ov -format UDZO "$dmg_path" >/dev/null
echo "created $dmg_path"
