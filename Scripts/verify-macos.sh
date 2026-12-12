#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
APP_PATH="${1:-$PROJECT_DIR/dist/Biu.app}"

if [[ $# -gt 2 ]]; then
  echo "Usage: $0 [app-path] [dmg-path]" >&2
  exit 2
fi

if [[ $# -eq 2 ]]; then
  DMG_PATH="$2"
else
  DMGS=("$PROJECT_DIR"/dist/Biu_*.dmg)
  if [[ ! -f "${DMGS[0]}" || "${#DMGS[@]}" -ne 1 ]]; then
    echo "Error: provide a DMG path when dist does not contain exactly one Biu_*.dmg" >&2
    exit 2
  fi
  DMG_PATH="${DMGS[0]}"
fi

[[ -d "$APP_PATH" ]] || { echo "Error: app not found: $APP_PATH" >&2; exit 1; }
[[ -f "$DMG_PATH" ]] || { echo "Error: DMG not found: $DMG_PATH" >&2; exit 1; }
[[ -f "$APP_PATH/Contents/Resources/AppIcon.icns" ]] || {
  echo "Error: app is missing its icon resource: $APP_PATH/Contents/Resources/AppIcon.icns" >&2
  exit 1
}
LOCALIZATIONS=()
for localization_dir in "$PROJECT_DIR"/Sources/BiuApp/Resources/*.lproj; do
  [[ -d "$localization_dir" ]] && LOCALIZATIONS+=("$(basename "$localization_dir")")
done
if [[ "${#LOCALIZATIONS[@]}" -eq 0 ]]; then
  LOCALIZATIONS=(en.lproj zh-Hans.lproj)
fi

for localization in "${LOCALIZATIONS[@]}"; do
  [[ -f "$APP_PATH/Contents/Resources/$localization/Localizable.strings" ]] || {
    echo "Error: app is missing its localization resource: Contents/Resources/$localization/Localizable.strings" >&2
    exit 1
  }
done

echo "Verifying binary architecture: $APP_PATH/Contents/MacOS/biu"
lipo -archs "$APP_PATH/Contents/MacOS/biu" | grep -qw "arm64" || {
  echo "Error: app binary does not contain arm64 slice" >&2
  exit 1
}

echo "Verifying app signature: $APP_PATH"
codesign --verify --deep --strict --verbose=2 "$APP_PATH"

echo "Verifying DMG metadata: $DMG_PATH"
hdiutil imageinfo "$DMG_PATH" >/dev/null

MOUNT_DIR="$(mktemp -d "${TMPDIR:-/tmp}/biu-verify.XXXXXX")"
detach() {
  hdiutil detach "$MOUNT_DIR" -quiet >/dev/null 2>&1 || true
  rmdir "$MOUNT_DIR" 2>/dev/null || true
}
trap detach EXIT HUP INT TERM

hdiutil attach -readonly -nobrowse -mountpoint "$MOUNT_DIR" "$DMG_PATH" >/dev/null
[[ -d "$MOUNT_DIR/Biu.app" ]] || { echo "Error: DMG does not contain Biu.app" >&2; exit 1; }
[[ -f "$MOUNT_DIR/README.txt" ]] || { echo "Error: DMG does not contain README.txt" >&2; exit 1; }
[[ -f "$MOUNT_DIR/Biu.app/Contents/Resources/AppIcon.icns" ]] || {
  echo "Error: DMG app is missing its icon resource: Contents/Resources/AppIcon.icns" >&2
  exit 1
}
for localization in "${LOCALIZATIONS[@]}"; do
  [[ -f "$MOUNT_DIR/Biu.app/Contents/Resources/$localization/Localizable.strings" ]] || {
    echo "Error: DMG app is missing its localization resource: Contents/Resources/$localization/Localizable.strings" >&2
    exit 1
  }
done

while IFS= read -r entry; do
  case "$(basename "$entry")" in
    Biu.app|README.txt) ;;
    *) echo "Error: unexpected DMG entry: $(basename "$entry")" >&2; exit 1 ;;
  esac
done < <(find "$MOUNT_DIR" -mindepth 1 -maxdepth 1 -print)

echo "Release verification passed."
