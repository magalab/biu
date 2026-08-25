#!/usr/bin/env bash
# Generate AppIcon.icns from the project-root logo.png without Xcode.
#
# This is a maintainer command. Normal builds use the checked-in AppIcon.icns and
# do not invoke this script.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
SOURCE_LOGO="$PROJECT_DIR/logo.png"
ICON_SET_ROOT="$PROJECT_DIR/.build/icon-generation"
APP_ICONSET_DIR="$ICON_SET_ROOT/AppIcon.iconset"
GENERATED_ICNS="$ICON_SET_ROOT/AppIcon.icns"
OUTPUT_ICNS="$PROJECT_DIR/AppIcon.icns"

if [[ ! -f "$SOURCE_LOGO" ]]; then
  echo "Error: logo.png not found at $SOURCE_LOGO" >&2
  exit 1
fi
if ! command -v sips >/dev/null 2>&1; then
  echo "Error: sips is required and is provided by macOS Command Line Tools." >&2
  exit 1
fi
if ! command -v iconutil >/dev/null 2>&1; then
  echo "Error: iconutil is required and is provided by macOS Command Line Tools." >&2
  exit 1
fi
echo "Creating macOS icon from $SOURCE_LOGO..."
rm -rf "$ICON_SET_ROOT"
mkdir -p "$APP_ICONSET_DIR"

create_icon() {
  local size="$1"
  local output="$2"
  sips -z "$size" "$size" "$SOURCE_LOGO" --out "$APP_ICONSET_DIR/$output" >/dev/null
}

create_icon 16 "icon_16x16.png"
create_icon 32 "icon_16x16@2x.png"
create_icon 32 "icon_32x32.png"
create_icon 64 "icon_32x32@2x.png"
create_icon 128 "icon_128x128.png"
create_icon 256 "icon_128x128@2x.png"
create_icon 256 "icon_256x256.png"
create_icon 512 "icon_256x256@2x.png"
create_icon 512 "icon_512x512.png"
create_icon 1024 "icon_512x512@2x.png"

# Generate into .build first so a failure never replaces the checked-in icon.
if ! iconutil -c icns "$APP_ICONSET_DIR" -o "$GENERATED_ICNS"; then
  echo "Error: iconutil could not compile the generated iconset." >&2
  echo "The existing AppIcon.icns was left unchanged." >&2
  exit 1
fi
mv "$GENERATED_ICNS" "$OUTPUT_ICNS"

echo "Icon created: $OUTPUT_ICNS"
