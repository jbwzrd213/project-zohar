#!/bin/bash
# Wraps the Project Zohar macOS release folder into Zohar.app.
#
# Usage: bash make-app.sh [--install] [--version X.Y.Z] [RELEASE_FOLDER]
#
#   RELEASE_FOLDER  the extracted zohar-X.Y.Z-macos-arm64 folder
#                   (default: the current folder, or else the folder this
#                   script is in)
#   --install       also copy Zohar.app to /Applications, replacing an older copy
#   --version       the version to write into the app (default: read from the
#                   release folder's name)
#   --icon          the icon to use (default: zohar.ico in the release folder,
#                   else app/package/zohar.ico in the repo, else beside this
#                   script; without one the app has the default icon)
#
# Example: cd ~/PATH/TO/zohar-X.Y.Z-macos-arm64; bash make-app.sh --install
#
# Requires an Apple Silicon Mac and the macOS release of Project Zohar.
set -euo pipefail
shopt -s nullglob

INSTALL=0
VERSION=""
SRC=""
ICON=""

while [ $# -gt 0 ]; do
  case "$1" in
    --install) INSTALL=1 ;;
    --version) VERSION="${2:?--version needs a value}"; shift ;;
    --icon) ICON="${2:?--icon needs a value}"; shift ;;
    -h|--help) sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    -*) echo "Unknown option: $1 (see --help)" >&2; exit 1 ;;
    *) SRC="$1" ;;
  esac
  shift
done

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
if [ -z "$SRC" ]; then
  if [ -e "./zohar" ]; then SRC="."; else SRC="$SCRIPT_DIR"; fi
fi
SRC="$(cd "$SRC" && pwd)"
APP="$SRC/Zohar.app"

# Check that this is a complete macOS release before building anything.
missing=()
for item in zohar zconv zmod lib ui lang; do
  [ -e "$SRC/$item" ] || missing+=("$item")
done
PACKS=("$SRC"/*.project.zpk)
[ ${#PACKS[@]} -gt 0 ] || missing+=("*.project.zpk")
if [ ${#missing[@]} -gt 0 ]; then
  echo "Not a complete Project Zohar macOS release folder: $SRC" >&2
  echo "Missing: ${missing[*]}" >&2
  exit 1
fi

# Version: from --version, else from a folder name like zohar-X.Y.Z-macos-arm64.
if [ -z "$VERSION" ]; then
  if [[ "$(basename "$SRC")" =~ ^zohar-([0-9]+(\.[0-9]+)*)- ]]; then
    VERSION="${BASH_REMATCH[1]}"
  else
    echo "Could not read the version from the folder name; pass --version X.Y.Z" >&2
    exit 1
  fi
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

# Programs and the FFmpeg libraries go in Contents/MacOS (the binary loads
# FFmpeg from @executable_path/lib). Inside a bundle the program looks for
# its data files (ui/, lang/, the *.project.zpk packs) in Contents/Resources,
# so those go there, with links beside the programs for zconv and zmod.
# ditto keeps the dylib symlinks and permissions intact.
for item in zohar zconv zmod lib; do
  ditto "$SRC/$item" "$APP/Contents/MacOS/$item"
done
chmod +x "$APP/Contents/MacOS/zohar" "$APP/Contents/MacOS/zconv" "$APP/Contents/MacOS/zmod"

RES_ITEMS=(ui lang licenses LICENSE.txt README.txt)
for f in "${PACKS[@]}"; do RES_ITEMS+=("$(basename "$f")"); done
for item in "${RES_ITEMS[@]}"; do
  if [ -e "$SRC/$item" ]; then
    ditto "$SRC/$item" "$APP/Contents/Resources/$item"
  fi
done
for item in ui lang "${PACKS[@]}"; do
  name="$(basename "$item")"
  ln -s "../Resources/$name" "$APP/Contents/MacOS/$name"
done

# Icon: the project's Windows icon (zohar.ico), converted to a macOS .icns.
# A .ico holds several sizes; take the largest. Sizes of 256 and up are
# stored as plain PNG data, which is cut out directly. Otherwise sips
# converts the .ico (it reads its first image).
ico_u16() { od -An -tu2 -j "$2" -N2 "$1" | tr -d ' '; }
ico_u32() { od -An -tu4 -j "$2" -N4 "$1" | tr -d ' '; }
ico_to_png() {  # ico_to_png IN.ico OUT.png
  local ico="$1" out="$2" count i e w best=-1 bw=0 size off
  [ "$(ico_u16 "$ico" 2)" = "1" ] || return 1
  count="$(ico_u16 "$ico" 4)"
  for ((i = 0; i < count; i++)); do
    e=$((6 + i * 16))
    w="$(od -An -tu1 -j "$e" -N1 "$ico" | tr -d ' ')"
    [ "$w" = "0" ] && w=256
    if [ "$w" -gt "$bw" ]; then bw="$w"; best="$i"; fi
  done
  [ "$best" -ge 0 ] || return 1
  e=$((6 + best * 16))
  size="$(ico_u32 "$ico" $((e + 8)))"
  off="$(ico_u32 "$ico" $((e + 12)))"
  dd if="$ico" of="$out" bs=1 skip="$off" count="$size" 2>/dev/null
  if [ "$(head -c 4 "$out" | od -An -tx1 | tr -d ' ')" != "89504e47" ]; then
    sips -s format png "$ico" --out "$out" >/dev/null 2>&1 || return 1
  fi
}

if [ -z "$ICON" ]; then
  # The release folder, the repo (when run as tools/build/make-app.sh),
  # then beside this script.
  for f in "$SRC/zohar.ico" "$SCRIPT_DIR/../../app/package/zohar.ico" "$SCRIPT_DIR/zohar.ico"; do
    if [ -f "$f" ]; then ICON="$f"; break; fi
  done
fi
ICON_KEY=""
if [ -n "$ICON" ]; then
  [ -f "$ICON" ] || { echo "Icon not found: $ICON" >&2; exit 1; }
  TMP="$(mktemp -d)"
  ICONSET="$TMP/Zohar.iconset"
  mkdir -p "$ICONSET"
  if ico_to_png "$ICON" "$TMP/icon.png"; then
    for s in 16 32 128 256 512; do
      sips -z $s $s "$TMP/icon.png" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
      sips -z $((s*2)) $((s*2)) "$TMP/icon.png" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
    done
    iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/Zohar.icns"
    ICON_KEY="<key>CFBundleIconFile</key><string>Zohar</string>"
    echo "Icon: $ICON"
  else
    echo "Could not read $ICON; the app gets the default icon." >&2
  fi
  rm -rf "$TMP"
fi

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Zohar</string>
  <key>CFBundleDisplayName</key><string>Project Zohar</string>
  <key>CFBundleIdentifier</key><string>io.github.Opokxeno.zohar</string>
  <key>CFBundleExecutable</key><string>zohar</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>11.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.games</string>
  <key>LSArchitecturePriority</key><array><string>arm64</string></array>
  <key>NSHighResolutionCapable</key><true/>
  <key>GCSupportsControllerUserInteraction</key><true/>
  $ICON_KEY
</dict>
</plist>
EOF

# The release's files carry the "downloaded from the internet" quarantine
# flag, and the bundle has no Developer ID signature, so Gatekeeper would
# report the app as damaged. Clearing the flag and signing the whole bundle
# ad hoc lets it open. Only do this with a release downloaded from the
# official release page.
xattr -cr "$APP"
codesign --force --deep --sign - "$APP"
codesign --verify --deep "$APP"
echo "Built: $APP (version $VERSION)"

if [ "$INSTALL" -eq 1 ]; then
  if [ ! -w /Applications ]; then
    echo "Cannot write to /Applications with this account." >&2
    echo "Move $APP there in Finder, or into ~/Applications instead." >&2
    exit 1
  fi
  rm -rf "/Applications/Zohar.app"
  ditto "$APP" "/Applications/Zohar.app"
  echo "Installed: /Applications/Zohar.app"
  echo "The release folder is no longer needed."
else
  echo "Move Zohar.app to /Applications, or run again with --install."
fi
echo "Settings, saves and converted discs are kept in ~/Library/Application Support/zohar/."
