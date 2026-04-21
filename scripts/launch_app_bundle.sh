#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PRODUCT_NAME="FMDeckMacApp"
BUNDLE_NAME="FMDeck Playground"
BUNDLE_ID="dev.fmdeck.mac.playground"
APP_VERSION="0.1.0"
APP_BUILD_NUMBER="1"
BUILD_DIR="$ROOT_DIR/.build"
DIST_DIR="$ROOT_DIR/dist"
APP_DIR="$DIST_DIR/$BUNDLE_NAME.app"
TARGET_TRIPLE="arm64-apple-macosx26.0"

cd "$ROOT_DIR"

echo "[1/4] Building $PRODUCT_NAME for arm64 only..."
swift build --configuration release --triple "$TARGET_TRIPLE" --product "$PRODUCT_NAME"

EXECUTABLE_PATH_CANDIDATES=(
  "$BUILD_DIR/$TARGET_TRIPLE/release/$PRODUCT_NAME"
  "$BUILD_DIR/arm64-apple-macosx/release/$PRODUCT_NAME"
)

EXECUTABLE_PATH=""
for candidate in "${EXECUTABLE_PATH_CANDIDATES[@]}"; do
  if [[ -f "$candidate" ]]; then
    EXECUTABLE_PATH="$candidate"
    break
  fi
done

if [[ -z "$EXECUTABLE_PATH" ]]; then
  echo "error: executable not found in expected arm64 build paths:" >&2
  for candidate in "${EXECUTABLE_PATH_CANDIDATES[@]}"; do
    echo "  - $candidate" >&2
  done
  exit 1
fi

ARCHS="$(lipo -archs "$EXECUTABLE_PATH")"
if [[ "$ARCHS" != "arm64" ]]; then
  echo "error: expected arm64-only binary, got: $ARCHS" >&2
  exit 1
fi

echo "[2/4] Creating app bundle structure..."
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

cp "$EXECUTABLE_PATH" "$APP_DIR/Contents/MacOS/$PRODUCT_NAME"
chmod +x "$APP_DIR/Contents/MacOS/$PRODUCT_NAME"

echo "[3/4] Writing Info.plist..."
cat > "$APP_DIR/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleExecutable</key>
  <string>$PRODUCT_NAME</string>
  <key>CFBundleIdentifier</key>
  <string>$BUNDLE_ID</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>$BUNDLE_NAME</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>$APP_VERSION</string>
  <key>CFBundleVersion</key>
  <string>$APP_BUILD_NUMBER</string>
  <key>LSMinimumSystemVersion</key>
  <string>26.0</string>
  <key>LSArchitecturePriority</key>
  <array>
    <string>arm64</string>
  </array>
  <key>NSHighResolutionCapable</key>
  <true/>
</dict>
</plist>
PLIST

echo "APPL????" > "$APP_DIR/Contents/PkgInfo"

echo "[4/4] Ad-hoc signing bundle..."
codesign --force --deep --sign - "$APP_DIR"

echo "Done: $APP_DIR"
echo "Launching app bundle..."
open "$APP_DIR"
