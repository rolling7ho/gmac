#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
REPO_ROOT="$(cd "$APP_DIR/.." && pwd)"
DEST_APP="${GMAC_INSTALL_PATH:-/Applications/Gmac.app}"
DEST_PARENT="$(dirname "$DEST_APP")"
SAME_VOLUME_STAGE=0
if [ -d "$DEST_PARENT" ] && [ -w "$DEST_PARENT" ]; then
  STAGE_ROOT="$(mktemp -d "$DEST_PARENT/.gmac-package.XXXXXX")"
  SAME_VOLUME_STAGE=1
else
  STAGE_ROOT="$(mktemp -d /tmp/gmac-package.XXXXXX)"
fi
TMP_APP="$STAGE_ROOT/Gmac.app"

cleanup() {
  rm -rf "$STAGE_ROOT"
}
trap cleanup EXIT

copy_tree() {
  cp -cR "$1" "$2" 2>/dev/null || cp -R "$1" "$2"
}

echo "Building release GmacBridge, GmacCmd, Electron bundle, and IPv6 shim in parallel..."
(
  swift build -c release --package-path "$REPO_ROOT/GmacKit" --product gmac-bridge
  swift build -c release --package-path "$REPO_ROOT/GmacKit" --product GmacCmd
) &
SWIFT_PID=$!

(
  cd "$APP_DIR"
  npm run typecheck
  npm run build
) &
NODE_PID=$!

"$REPO_ROOT/scripts/build-noipv6-shim.sh" "$REPO_ROOT/build/noipv6-shim/libgmac-noipv6.dylib" &
SHIM_PID=$!

BUILD_FAIL=0
wait "$SWIFT_PID" || BUILD_FAIL=1
wait "$NODE_PID" || BUILD_FAIL=1
wait "$SHIM_PID" || BUILD_FAIL=1
if [ "$BUILD_FAIL" -ne 0 ]; then
  exit 1
fi

if [ ! -d "$APP_DIR/node_modules/electron/dist/Electron.app" ]; then
  echo "Electron.app not found under node_modules/electron/dist/" >&2
  exit 1
fi

echo "Assembling Gmac.app..."
copy_tree "$APP_DIR/node_modules/electron/dist/Electron.app" "$TMP_APP"
rm -f "$TMP_APP/Contents/Resources/default_app.asar"

mkdir -p "$TMP_APP/Contents/Resources/app"
copy_tree "$APP_DIR/out" "$TMP_APP/Contents/Resources/app/out"
cp "$APP_DIR/package.json" "$TMP_APP/Contents/Resources/app/package.json"
copy_tree "$APP_DIR/resources" "$TMP_APP/Contents/Resources/app/resources"

cp "$APP_DIR/resources/icon.icns" "$TMP_APP/Contents/Resources/icon.icns"
cp "$APP_DIR/resources/icon.png" "$TMP_APP/Contents/Resources/icon.png"
rm -f "$TMP_APP/Contents/Resources/electron.icns"

BRIDGE_DIR="$(swift build -c release --package-path "$REPO_ROOT/GmacKit" --show-bin-path)"
BRIDGE_BIN="$BRIDGE_DIR/gmac-bridge"
if [ ! -x "$BRIDGE_BIN" ]; then
  BRIDGE_BIN="$REPO_ROOT/GmacKit/.build/release/gmac-bridge"
  BRIDGE_DIR="$(dirname "$BRIDGE_BIN")"
fi
cp "$BRIDGE_BIN" "$TMP_APP/Contents/Resources/gmac-bridge"
chmod +x "$TMP_APP/Contents/Resources/gmac-bridge"

CMD_BIN="$BRIDGE_DIR/GmacCmd"
if [ ! -x "$CMD_BIN" ]; then
  CMD_BIN="$REPO_ROOT/GmacKit/.build/release/GmacCmd"
fi
cp "$CMD_BIN" "$TMP_APP/Contents/Resources/GmacCmd"
chmod +x "$TMP_APP/Contents/Resources/GmacCmd"
if [ -d "$BRIDGE_DIR/GmacKit_GmacKit.bundle" ]; then
  copy_tree "$BRIDGE_DIR/GmacKit_GmacKit.bundle" "$TMP_APP/Contents/Resources/GmacKit_GmacKit.bundle"
fi

NOIPV6_SHIM="$REPO_ROOT/build/noipv6-shim/libgmac-noipv6.dylib"
if [ ! -f "$NOIPV6_SHIM" ]; then
  echo "libgmac-noipv6.dylib not found at $NOIPV6_SHIM" >&2
  exit 1
fi
cp "$NOIPV6_SHIM" "$TMP_APP/Contents/Resources/libgmac-noipv6.dylib"

# Gmac's DirectX 12 layer, staged by scripts/build-gmac-d3d12.sh. Without it
# the games that would use it run on D3DMetal.
D3D12="${GMAC_D3D12:-$REPO_ROOT/build/gmac-d3d12}"
if [ -f "$D3D12/unix/gmacmetal.so" ]; then
  rm -rf "$TMP_APP/Contents/Resources/GmacD3D12"
  ditto "$D3D12" "$TMP_APP/Contents/Resources/GmacD3D12"
  codesign --force --sign - "$TMP_APP/Contents/Resources/GmacD3D12/unix/gmacmetal.so"
fi

if [ -d "$REPO_ROOT/Libraries" ]; then
  mkdir -p "$TMP_APP/Contents/Resources/Libraries"
  for asset in winetricks cabextract verbs.txt; do
    if [ -f "$REPO_ROOT/Libraries/$asset" ]; then
      cp "$REPO_ROOT/Libraries/$asset" "$TMP_APP/Contents/Resources/Libraries/$asset"
    fi
  done
  chmod +x "$TMP_APP/Contents/Resources/Libraries/winetricks" "$TMP_APP/Contents/Resources/Libraries/cabextract" 2>/dev/null || true
fi

mv "$TMP_APP/Contents/MacOS/Electron" "$TMP_APP/Contents/MacOS/Gmac"

PLIST="$TMP_APP/Contents/Info.plist"
/usr/libexec/PlistBuddy \
  -c "Set :CFBundleExecutable Gmac" \
  -c "Set :CFBundleName Gmac" \
  -c "Set :CFBundleDisplayName Gmac" \
  -c "Set :CFBundleIdentifier com.rolling7ho.Gmac" \
  -c "Set :CFBundleIconFile icon.icns" \
  -c "Set :CFBundleShortVersionString 0.1.0" \
  -c "Set :CFBundleVersion 1" \
  "$PLIST"

echo "Ad-hoc signing $TMP_APP..."
codesign --force --deep --sign - "$TMP_APP"

echo "Installing to $DEST_APP..."
rm -rf "$DEST_APP"
if [ "$SAME_VOLUME_STAGE" -eq 1 ]; then
  mv "$TMP_APP" "$DEST_APP"
else
  copy_tree "$TMP_APP" "$DEST_APP"
fi

echo "Installed $DEST_APP successfully."
