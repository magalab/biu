#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
DIST_DIR="$PROJECT_DIR/dist"

VERSION="${VERSION:-}"
BUILD_NUMBER="${BUILD_NUMBER:-1}"
BUNDLE_ID="${BUNDLE_ID:-dev.biu.api-client}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
HOST_ARCH="$(uname -m)"

if [[ -z "$VERSION" ]]; then
  VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' \
    "$PROJECT_DIR/Sources/BiuApp/Resources/Biu-Info.plist")"
fi

case "$HOST_ARCH" in
  arm64 | x86_64) ;;
  *)
    echo "Error: unsupported architecture $HOST_ARCH; set TARGET manually." >&2
    exit 1
    ;;
esac

TARGET="${TARGET:-${HOST_ARCH}-apple-macosx}"
TARGET_ARCH="${TARGET%%-*}"
case "$TARGET_ARCH" in
  arm64 | x86_64) ;;
  *)
    echo "Error: TARGET must begin with arm64 or x86_64: $TARGET" >&2
    exit 1
    ;;
esac

if [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+([-.][0-9A-Za-z.-]+)?$ ]]; then
  echo "Error: VERSION must be a semantic version, got $VERSION" >&2
  exit 1
fi

APP_NAME="Biu"
APP_DIR="$DIST_DIR/${APP_NAME}.app"
DMG_PATH="$DIST_DIR/${APP_NAME}_${VERSION}_${TARGET_ARCH}.dmg"
DMG_STAGING_DIR="$DIST_DIR/dmg-root"
BUILD_RELEASE_DIR="$PROJECT_DIR/.build/$TARGET/release"
ICON_SOURCE="$PROJECT_DIR/logo.png"
ICON_PATH="$PROJECT_DIR/AppIcon.icns"

cleanup() {
  if [[ -d "$DMG_STAGING_DIR" ]]; then
    rm -rf "$DMG_STAGING_DIR"
  fi
}
trap cleanup EXIT HUP INT TERM

echo "Building $APP_NAME $VERSION for $TARGET..."
cd "$PROJECT_DIR"

if [[ ! -f "$ICON_PATH" ]]; then
  echo "Error: app icon not found at $ICON_PATH" >&2
  echo "Run Scripts/create-icon.sh once on macOS to regenerate it, then commit AppIcon.icns." >&2
  exit 1
fi
if [[ -f "$ICON_SOURCE" && "$ICON_SOURCE" -nt "$ICON_PATH" ]]; then
  echo "Warning: logo.png is newer than AppIcon.icns; using the checked-in icon." >&2
  echo "Run Scripts/create-icon.sh and commit AppIcon.icns if the logo change is intentional." >&2
fi

swift build -c release --triple "$TARGET" --package-path "$PROJECT_DIR"

if [[ ! -d "$BUILD_RELEASE_DIR" ]]; then
  if [[ -d "$PROJECT_DIR/.build/$HOST_ARCH-apple-macosx/release" && "$TARGET" == "$HOST_ARCH-apple-macosx" ]]; then
    BUILD_RELEASE_DIR="$PROJECT_DIR/.build/$HOST_ARCH-apple-macosx/release"
  elif [[ -d "$PROJECT_DIR/.build/release" ]]; then
    BUILD_RELEASE_DIR="$PROJECT_DIR/.build/release"
  else
    echo "Error: release build directory not found at $BUILD_RELEASE_DIR" >&2
    find "$PROJECT_DIR/.build" -maxdepth 3 -type d -name release -print >&2 || true
    exit 1
  fi
fi

for binary in biu; do
  if [[ ! -x "$BUILD_RELEASE_DIR/$binary" ]]; then
    echo "Error: release binary not found or not executable: $BUILD_RELEASE_DIR/$binary" >&2
    exit 1
  fi
done

rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
cp "$PROJECT_DIR/Sources/BiuApp/Resources/Biu-Info.plist" "$APP_DIR/Contents/Info.plist"
if [[ ! -f "$ICON_PATH" ]]; then
  echo "Error: app icon not found at $ICON_PATH" >&2
  exit 1
fi
cp "$ICON_PATH" "$APP_DIR/Contents/Resources/AppIcon.icns"
for localization_directory in "$PROJECT_DIR"/Sources/BiuApp/Resources/*.lproj; do
  if [[ -d "$localization_directory" ]]; then
    cp -R "$localization_directory" "$APP_DIR/Contents/Resources/"
  fi
done
cp "$BUILD_RELEASE_DIR/biu" "$APP_DIR/Contents/MacOS/biu"
chmod 755 "$APP_DIR/Contents/MacOS/biu"

/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $BUNDLE_ID" "$APP_DIR/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP_DIR/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$APP_DIR/Contents/Info.plist"

strip -x "$APP_DIR/Contents/MacOS/biu" || echo "Warning: unable to strip biu"

echo "Signing app bundle with identity: $SIGN_IDENTITY"
codesign --force --sign "$SIGN_IDENTITY" "$APP_DIR/Contents/MacOS/biu"
codesign --force --deep --sign "$SIGN_IDENTITY" "$APP_DIR"
codesign --verify --deep --strict "$APP_DIR"

rm -f "$DMG_PATH"
rm -rf "$DMG_STAGING_DIR"
mkdir -p "$DMG_STAGING_DIR"
cp -R "$APP_DIR" "$DMG_STAGING_DIR/"
cp "$PROJECT_DIR/Sources/BiuApp/Resources/README.txt" "$DMG_STAGING_DIR/README.txt"
hdiutil create \
  -volname "$APP_NAME $VERSION" \
  -srcfolder "$DMG_STAGING_DIR" \
  -ov \
  -format UDZO \
  "$DMG_PATH"

echo "Done."
echo "App: $APP_DIR"
echo "DMG: $DMG_PATH"
