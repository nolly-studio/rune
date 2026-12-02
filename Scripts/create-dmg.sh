#!/usr/bin/env bash
# Creates a styled, Retina-ready drag-to-Applications DMG for Rune.
#
# Usage:
#   Scripts/create-dmg.sh <path/to/Rune.app> <output.dmg> [version] [volume-name]
set -euo pipefail

if [[ $# -lt 2 ]]; then
  echo "Usage: $0 <path/to/Rune.app> <output.dmg> [version] [volume-name]" >&2
  exit 1
fi

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_BUNDLE="$1"
OUTPUT_DMG="$2"
VERSION="${3:-1.0.0}"
VOL_NAME="${4:-Rune}"

if [[ ! -d "$APP_BUNDLE" ]]; then
  echo "error: App bundle not found at $APP_BUNDLE" >&2
  exit 1
fi

WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/rune-dmg.XXXXXX")"
STAGING="$WORK_DIR/staging"
BG_DIR="$WORK_DIR/bg"
RW_DMG="$WORK_DIR/rw.dmg"
MOUNT_DEV=""
MOUNT_DIR=""

cleanup() {
  if [[ -n "$MOUNT_DEV" ]]; then
    hdiutil detach "$MOUNT_DEV" -quiet >/dev/null 2>&1 || hdiutil detach "$MOUNT_DEV" -force -quiet >/dev/null 2>&1 || true
  fi
  rm -rf "$WORK_DIR"
}
trap cleanup EXIT

# Ensure no stale volume with the same name is currently mounted
if [[ -d "/Volumes/$VOL_NAME" ]]; then
  echo "▸ Detaching existing /Volumes/$VOL_NAME..."
  hdiutil detach "/Volumes/$VOL_NAME" -quiet || hdiutil detach "/Volumes/$VOL_NAME" -force -quiet || true
fi

echo "▸ Generating Retina DMG background artwork (v${VERSION})..."
mkdir -p "$BG_DIR" "$STAGING/.background"
swift "$ROOT_DIR/Scripts/generate-dmg-bg.swift" "$BG_DIR" "$VERSION"

if command -v tiffutil >/dev/null 2>&1; then
  tiffutil -cathidpicheck "$BG_DIR/background@1x.png" "$BG_DIR/background@2x.png" \
    -out "$STAGING/.background/background.tiff"
  BG_FILENAME="background.tiff"
else
  cp "$BG_DIR/background@2x.png" "$STAGING/.background/background.png"
  BG_FILENAME="background.png"
fi

echo "▸ Staging Rune.app and Applications alias..."
ditto "$APP_BUNDLE" "$STAGING/Rune.app"
ln -s /Applications "$STAGING/Applications"
touch "$STAGING/.metadata_never_index"

# Calculate generous writable DMG size (staging + 32MB headroom)
STAGING_MB="$(du -sm "$STAGING" | awk '{print $1}')"
DMG_MB="$((STAGING_MB + 32))"

echo "▸ Creating writable HFS+ image (${DMG_MB}MB)..."
hdiutil create \
  -srcfolder "$STAGING" \
  -volname "$VOL_NAME" \
  -fs HFS+ \
  -fsargs "-c c=64,a=16,e=16" \
  -format UDRW \
  -size "${DMG_MB}m" \
  "$RW_DMG" >/dev/null

echo "▸ Mounting image to configure Finder window layout..."
ATTACH_OUT="$(hdiutil attach -readwrite -noverify -noautoopen "$RW_DMG")"
MOUNT_DEV="$(echo "$ATTACH_OUT" | awk '/Apple_HFS/ {print $1; exit}')"
MOUNT_DIR="$(echo "$ATTACH_OUT" | awk '/\/Volumes\// {sub(/^.*\/Volumes\//, "/Volumes/"); print; exit}')"

if [[ -z "$MOUNT_DEV" || -z "$MOUNT_DIR" ]]; then
  echo "error: Failed to attach writable DMG" >&2
  echo "$ATTACH_OUT" >&2
  exit 1
fi

# Hide internal support files before Finder lays out the window
if command -v SetFile >/dev/null 2>&1; then
  SetFile -a V "$MOUNT_DIR/.background"
  SetFile -a V "$MOUNT_DIR/.metadata_never_index"
fi

# Window dimensions: 660x400 content + 28pt titlebar = 660x428 total window bounds.
# Coordinates must stay in sync with Scripts/generate-dmg-bg.swift.
osascript <<EOF
tell application "Finder"
    tell disk "$VOL_NAME"
        open
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set the bounds of container window to {220, 140, 880, 568}
        set viewOptions to the icon view options of container window
        set arrangement of viewOptions to not arranged
        set icon size of viewOptions to 128
        set text size of viewOptions to 13
        set label position of viewOptions to bottom
        set shows item info of viewOptions to false
        set background picture of viewOptions to file ".background:$BG_FILENAME"
        set position of item "Rune.app" of container window to {186, 198}
        set position of item "Applications" of container window to {474, 198}
        close
        open
        update without registering applications
        delay 2
        close
    end tell
end tell
EOF

if [[ ! -s "$MOUNT_DIR/.DS_Store" ]]; then
  echo "warning: .DS_Store was not written on first pass; retrying..." >&2
  sleep 2
fi

# Install custom volume icon AFTER Finder finishes updating (Finder's `update`
# clears .VolumeIcon.icns and the custom-icon bit if applied beforehand).
if [[ -f "$APP_BUNDLE/Contents/Resources/AppIcon.icns" ]]; then
  cp "$APP_BUNDLE/Contents/Resources/AppIcon.icns" "$MOUNT_DIR/.VolumeIcon.icns"
  if command -v SetFile >/dev/null 2>&1; then
    SetFile -a C "$MOUNT_DIR"
  fi
fi

# Keep image clean (no fseventsd / Spotlight clutter)
rm -rf "$MOUNT_DIR/.fseventsd" "$MOUNT_DIR/.Trashes" 2>/dev/null || true
chmod -Rf go-w "$MOUNT_DIR" 2>/dev/null || true
sync
sleep 1

echo "▸ Detaching writable image..."
for attempt in 1 2 3 4 5; do
  if hdiutil detach "$MOUNT_DEV" -quiet 2>/dev/null; then
    MOUNT_DEV=""
    break
  fi
  sleep 1
done
if [[ -n "$MOUNT_DEV" ]]; then
  hdiutil detach "$MOUNT_DEV" -force -quiet
  MOUNT_DEV=""
fi

echo "▸ Compressing final DMG at $OUTPUT_DMG..."
mkdir -p "$(dirname "$OUTPUT_DMG")"
rm -f "$OUTPUT_DMG"
hdiutil convert "$RW_DMG" \
  -format UDZO \
  -imagekey zlib-level=9 \
  -ov \
  -o "$OUTPUT_DMG" >/dev/null

echo "✓ Created styled DMG: $OUTPUT_DMG ($(du -h "$OUTPUT_DMG" | awk '{print $1}'))"
