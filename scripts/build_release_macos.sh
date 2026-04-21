#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PRODUCT_NAME="FMDeckMacApp"
BUNDLE_NAME="FMDeck Playground"
BUNDLE_ID="dev.fmdeck.mac.playground"
TARGET_TRIPLE="arm64-apple-macosx26.0"

APP_VERSION="${APP_VERSION:-0.1.0}"
APP_BUILD_NUMBER="${APP_BUILD_NUMBER:-1}"
SIGN_IDENTITY="${SIGN_IDENTITY:-}"
NOTARY_KEYCHAIN_PROFILE="${NOTARY_KEYCHAIN_PROFILE:-}"

BUILD_DIR="$ROOT_DIR/.build"
RELEASE_DIR="$ROOT_DIR/dist/release"
APP_DIR="$RELEASE_DIR/${BUNDLE_NAME}.app"
BIN_PATH="$RELEASE_DIR/${PRODUCT_NAME}-${APP_VERSION}-arm64"
DMG_PATH="$RELEASE_DIR/FMDeck-${APP_VERSION}.dmg"

cd "$ROOT_DIR"
mkdir -p "$RELEASE_DIR"

echo "[1/8] Build release binary ($TARGET_TRIPLE)..."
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
  echo "error: executable not found in expected build paths." >&2
  exit 1
fi

ARCHS="$(lipo -archs "$EXECUTABLE_PATH")"
if [[ "$ARCHS" != "arm64" ]]; then
  echo "error: expected arm64-only binary, got: $ARCHS" >&2
  exit 1
fi

echo "[2/8] Prepare app bundle..."
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
cp "$EXECUTABLE_PATH" "$APP_DIR/Contents/MacOS/$PRODUCT_NAME"
chmod +x "$APP_DIR/Contents/MacOS/$PRODUCT_NAME"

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

echo "[3/8] Export standalone binary..."
cp "$EXECUTABLE_PATH" "$BIN_PATH"
chmod +x "$BIN_PATH"

if [[ -n "$SIGN_IDENTITY" ]]; then
  echo "[4/8] Codesign app and binary with Developer ID..."
  codesign --force --deep --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP_DIR"
  codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$BIN_PATH"
else
  echo "[4/8] No SIGN_IDENTITY provided. Applying ad-hoc signature..."
  codesign --force --deep --sign - "$APP_DIR"
  codesign --force --sign - "$BIN_PATH"
fi

echo "[5/8] Build DMG..."
rm -f "$DMG_PATH"
hdiutil create -volname "FMDeck ${APP_VERSION}" -srcfolder "$APP_DIR" -ov -format UDZO "$DMG_PATH"

if [[ -n "$SIGN_IDENTITY" ]]; then
  echo "[6/8] Codesign DMG..."
  codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG_PATH"
else
  echo "[6/8] Skip DMG Developer ID signature (no SIGN_IDENTITY)."
fi

if [[ -n "$NOTARY_KEYCHAIN_PROFILE" ]]; then
  if [[ -z "$SIGN_IDENTITY" ]]; then
    echo "error: NOTARY_KEYCHAIN_PROFILE requires SIGN_IDENTITY." >&2
    exit 1
  fi
  echo "[7/8] Notarize DMG (this requires network access)..."
  xcrun notarytool submit "$DMG_PATH" --keychain-profile "$NOTARY_KEYCHAIN_PROFILE" --wait
  xcrun stapler staple "$DMG_PATH"
else
  echo "[7/8] Skip notarization (NOTARY_KEYCHAIN_PROFILE not set)."
fi

echo "[8/8] Verify signatures..."
codesign --verify --deep --strict --verbose=2 "$APP_DIR"
codesign --verify --strict --verbose=2 "$BIN_PATH"
if [[ -n "$SIGN_IDENTITY" ]]; then
  spctl -a -vv "$APP_DIR" || true
  spctl -a -vv "$DMG_PATH" || true
fi

echo
echo "Release artifacts:"
echo "  App:    $APP_DIR"
echo "  Binary: $BIN_PATH"
echo "  DMG:    $DMG_PATH"
