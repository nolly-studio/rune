#!/usr/bin/env bash
# Opens Rune the way someone sees it for the first time, beside your own copy.
# It gets its own app name, settings, home folder, vault and skills, so nothing of yours is read or changed.
#
#   Scripts/new-user.sh            start from nothing, at the welcome screen
#   Scripts/new-user.sh --blank    skip the welcome screen: an empty library, with no skills
#   Scripts/new-user.sh --resume   reopen the last new-user session as it was left
set -euo pipefail

MODE="${1:-}"
case "$MODE" in
  ""|--blank|--resume) ;;
  *) sed -n '2,8p' "$0"; exit 1 ;;
esac

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
WORK_DIR="$ROOT_DIR/build/NewUser"
APP="$WORK_DIR/Rune New User.app"
FAKE_HOME="$WORK_DIR/home"
BUNDLE_ID="com.jordangilliam.rune.newuser"

SWIFT_ARGS=(-c debug)
# Same SDK selection as build-app.sh
if [[ "$(xcode-select -p 2>/dev/null || true)" == "/Library/Developer/CommandLineTools" ]] \
  && [[ -d "/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk" ]]; then
  export SDKROOT="/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk"
  SWIFT_ARGS+=(--build-system native)
fi

cd "$ROOT_DIR"
swift build "${SWIFT_ARGS[@]}" --product Rune
swift build "${SWIFT_ARGS[@]}" --product rune-cli
BIN_DIR="$(swift build "${SWIFT_ARGS[@]}" --show-bin-path)"
BIN="$BIN_DIR/Rune"
CLI="$BIN_DIR/rune-cli"

# Only the new-user copy: matched by its full path
pkill -f "^$APP/Contents/MacOS/Rune" 2>/dev/null && sleep 1 || true

rm -rf "$APP"
if [[ "$MODE" != "--resume" ]]; then
  # The preferences daemon remembers settings after their file is gone
  CFFIXED_USER_HOME="$FAKE_HOME" defaults delete "$BUNDLE_ID" 2>/dev/null || true
  rm -rf "$FAKE_HOME"
fi
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Frameworks" "$APP/Contents/Resources/RuntimeIcons" \
  "$FAKE_HOME/Documents" "$FAKE_HOME/Library/Preferences" "$FAKE_HOME/.claude"
cp "$BIN" "$APP/Contents/MacOS/Rune"
cp "$CLI" "$APP/Contents/MacOS/rune-cli"
chmod +x "$APP/Contents/MacOS/Rune" "$APP/Contents/MacOS/rune-cli"

if ! otool -l "$APP/Contents/MacOS/Rune" | grep -q "@executable_path/../Frameworks"; then
  install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP/Contents/MacOS/Rune"
fi
if otool -L "$APP/Contents/MacOS/Rune" | grep -q "Sparkle.framework" && [[ -d "$BIN_DIR/Sparkle.framework" ]]; then
  ditto "$BIN_DIR/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"
fi

cp "$ROOT_DIR/Assets/RuntimeIcons/"* "$APP/Contents/Resources/RuntimeIcons/"
[[ -f "$ROOT_DIR/build/Rune.app/Contents/Resources/AppIcon.icns" ]] \
  && cp "$ROOT_DIR/build/Rune.app/Contents/Resources/AppIcon.icns" "$APP/Contents/Resources/"

# No URL scheme, services or file types: those stay with the real app
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>Rune</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleName</key><string>Rune New User</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
SPARKLE_FW="$APP/Contents/Frameworks/Sparkle.framework"
if [[ -d "$SPARKLE_FW" ]]; then
  for xpc in "$SPARKLE_FW"/Versions/B/XPCServices/*.xpc; do
    [[ -d "$xpc" ]] && codesign --force --sign - "$xpc" 2>/dev/null || true
  done
  [[ -f "$SPARKLE_FW/Versions/B/Autoupdate" ]] && codesign --force --sign - "$SPARKLE_FW/Versions/B/Autoupdate" 2>/dev/null || true
  [[ -d "$SPARKLE_FW/Versions/B/Updater.app" ]] && codesign --force --sign - "$SPARKLE_FW/Versions/B/Updater.app" 2>/dev/null || true
  codesign --force --sign - "$SPARKLE_FW" 2>/dev/null || true
fi
codesign --force --sign - "$APP/Contents/MacOS/rune-cli" 2>/dev/null || true
codesign --force --sign - "$APP" 2>/dev/null

if [[ "$MODE" == "--blank" ]]; then
  CFFIXED_USER_HOME="$FAKE_HOME" defaults write "$BUNDLE_ID" rune.onboarded.v1 -bool true
  CFFIXED_USER_HOME="$FAKE_HOME" defaults write "$BUNDLE_ID" rune.vaultPath.v1 "$FAKE_HOME/Documents/Rune"
fi

open -n ${RUNE_OPEN_FLAGS:-} --env CFFIXED_USER_HOME="$FAKE_HOME" "$APP"
echo "Opened Rune as a new user. Quit it when you are done; your own Rune is untouched."
echo "Both copies answer the same keyboard shortcut while they are open."
