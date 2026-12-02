#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CONFIG="${1:-release}"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/Rune.app"
CONTENTS="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS/MacOS"
RESOURCES_DIR="$CONTENTS/Resources"
FRAMEWORKS_DIR="$CONTENTS/Frameworks"

APP_VERSION="${RUNE_VERSION:-1.0.0}"
APP_BUILD="${RUNE_BUILD:-1}"
CODESIGN_IDENTITY="${CODESIGN_IDENTITY:--}"
DEFAULT_APPCAST_URL="https://rune-app.dev-744.workers.dev/appcast.xml"
DEFAULT_SPARKLE_PUBLIC_KEY="Nw9OqhOgHDmNN2fQU4rvcWxMOq9l0JhRj4ozoIdfFAA="
if [[ "$CONFIG" == "release" ]]; then
  APPCAST_URL="${RUNE_APPCAST_URL-$DEFAULT_APPCAST_URL}"
  SPARKLE_PUBLIC_KEY="${RUNE_SPARKLE_PUBLIC_KEY-$DEFAULT_SPARKLE_PUBLIC_KEY}"
else
  APPCAST_URL="${RUNE_APPCAST_URL:-}"
  SPARKLE_PUBLIC_KEY="${RUNE_SPARKLE_PUBLIC_KEY:-}"
fi

SWIFT_EXTRA_ARGS=()
# CommandLineTools-only setups on macOS 27 lack Xcode's SwiftUIMacros plugin in MacOSX27.2.sdk;
# automatically select MacOSX26.5.sdk when Xcode.app isn't active.
ACTIVE_DEV_DIR="$(xcode-select -p 2>/dev/null || true)"
if [[ "$ACTIVE_DEV_DIR" == "/Library/Developer/CommandLineTools" ]] && [[ -d "/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk" ]]; then
  export SDKROOT="/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk"
  SWIFT_EXTRA_ARGS+=(--build-system native)
fi

echo "▸ Building Rune & rune-cli ($CONFIG)..."
cd "$ROOT_DIR"
swift build -c "$CONFIG" "${SWIFT_EXTRA_ARGS[@]}" --product Rune
swift build -c "$CONFIG" "${SWIFT_EXTRA_ARGS[@]}" --product rune-cli
BIN_DIR="$(swift build -c "$CONFIG" "${SWIFT_EXTRA_ARGS[@]}" --show-bin-path)"
BIN_PATH="$BIN_DIR/Rune"
CLI_PATH="$BIN_DIR/rune-cli"

echo "▸ Assembling $APP_BUNDLE ($APP_VERSION build $APP_BUILD)..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR" "$FRAMEWORKS_DIR"
cp "$BIN_PATH" "$MACOS_DIR/Rune"
cp "$CLI_PATH" "$MACOS_DIR/rune-cli"
chmod +x "$MACOS_DIR/Rune" "$MACOS_DIR/rune-cli"

if [[ "$CONFIG" == "release" ]]; then
  echo "▸ Stripping release binaries..."
  strip -x "$MACOS_DIR/Rune" || true
  strip -x "$MACOS_DIR/rune-cli" || true
fi

if ! otool -l "$MACOS_DIR/Rune" | grep -q "@executable_path/../Frameworks"; then
  install_name_tool -add_rpath "@executable_path/../Frameworks" "$MACOS_DIR/Rune"
fi

echo "▸ Embedding linked frameworks..."
if otool -L "$MACOS_DIR/Rune" | grep -q "Sparkle.framework"; then
  if [[ -d "$BIN_DIR/Sparkle.framework" ]]; then
    ditto "$BIN_DIR/Sparkle.framework" "$FRAMEWORKS_DIR/Sparkle.framework"
  else
    echo "error: Rune links Sparkle.framework but $BIN_DIR/Sparkle.framework was not found" >&2
    exit 1
  fi
fi

echo "▸ Copying Runtime Logo Icons..."
if [[ -d "$ROOT_DIR/Assets/RuntimeIcons" ]]; then
  mkdir -p "$RESOURCES_DIR/RuntimeIcons"
  cp "$ROOT_DIR/Assets/RuntimeIcons/"*.{svg,png} "$RESOURCES_DIR/RuntimeIcons/"
fi

echo "▸ Generating Rune AppIcon.icns..."
ICONSET_DIR="$BUILD_DIR/AppIcon.iconset"
rm -rf "$ICONSET_DIR"
swift "$ROOT_DIR/Scripts/generate-icon.swift" "$ICONSET_DIR"
iconutil -c icns "$ICONSET_DIR" -o "$RESOURCES_DIR/AppIcon.icns"
rm -rf "$ICONSET_DIR"

SPARKLE_PLIST_BLOCK=""
if [[ -n "$APPCAST_URL" && -n "$SPARKLE_PUBLIC_KEY" ]]; then
  SPARKLE_PLIST_BLOCK="    <key>SUFeedURL</key>
    <string>${APPCAST_URL}</string>
    <key>SUPublicEDKey</key>
    <string>${SPARKLE_PUBLIC_KEY}</string>
    <key>SUEnableAutomaticChecks</key>
    <true/>"
fi

cat > "$CONTENTS/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>Rune</string>
    <key>CFBundleExecutable</key>
    <string>Rune</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.jordangilliam.rune</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Rune</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${APP_BUILD}</string>
    <key>NSHumanReadableCopyright</key>
    <string>Copyright © 2026 Jordan Gilliam. All rights reserved.</string>
    <key>CFBundleURLTypes</key>
    <array>
        <dict>
            <key>CFBundleURLName</key>
            <string>com.jordangilliam.rune</string>
            <key>CFBundleURLSchemes</key>
            <array>
                <string>rune</string>
            </array>
        </dict>
    </array>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.developer-tools</string>
    <key>LSMinimumSystemVersion</key>
    <string>15.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>NSServices</key>
    <array>
        <dict>
            <key>NSMenuItem</key>
            <dict>
                <key>default</key>
                <string>Save Selection to Rune</string>
            </dict>
            <key>NSMessage</key>
            <string>saveSelectionToRune</string>
            <key>NSPortName</key>
            <string>Rune</string>
            <key>NSSendTypes</key>
            <array>
                <string>NSStringPboardType</string>
            </array>
        </dict>
    </array>
    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeName</key>
            <string>Rune Pack</string>
            <key>CFBundleTypeRole</key>
            <string>Viewer</string>
            <key>LSHandlerRank</key>
            <string>Owner</string>
            <key>LSItemContentTypes</key>
            <array>
                <string>com.jordangilliam.rune.pack</string>
            </array>
        </dict>
    </array>
    <key>UTExportedTypeDeclarations</key>
    <array>
        <dict>
            <key>UTTypeConformsTo</key>
            <array>
                <string>public.json</string>
            </array>
            <key>UTTypeDescription</key>
            <string>Rune Prompt &amp; Skill Pack</string>
            <key>UTTypeIdentifier</key>
            <string>com.jordangilliam.rune.pack</string>
            <key>UTTypeTagSpecification</key>
            <dict>
                <key>public.filename-extension</key>
                <array>
                    <string>runepack</string>
                </array>
                <key>public.mime-type</key>
                <string>application/vnd.rune.pack+json</string>
            </dict>
        </dict>
    </array>
${SPARKLE_PLIST_BLOCK}
</dict>
</plist>
EOF

SIGN_FLAGS=(--force --sign "$CODESIGN_IDENTITY")
if [[ "$CODESIGN_IDENTITY" != "-" ]]; then
  echo "▸ Code-signing Rune.app inside-out with Developer ID & Hardened Runtime..."
  SIGN_FLAGS+=(--options runtime --timestamp)
else
  echo "▸ Code-signing Rune.app (ad-hoc for local run)..."
fi

# Sign nested Sparkle helpers inside-out (required for Apple notarization)
SPARKLE_FW="$FRAMEWORKS_DIR/Sparkle.framework"
if [[ -d "$SPARKLE_FW" ]]; then
  for xpc in "$SPARKLE_FW"/Versions/B/XPCServices/*.xpc; do
    [[ -d "$xpc" ]] && codesign "${SIGN_FLAGS[@]}" "$xpc"
  done
  [[ -f "$SPARKLE_FW/Versions/B/Autoupdate" ]] && codesign "${SIGN_FLAGS[@]}" "$SPARKLE_FW/Versions/B/Autoupdate"
  [[ -d "$SPARKLE_FW/Versions/B/Updater.app" ]] && codesign "${SIGN_FLAGS[@]}" "$SPARKLE_FW/Versions/B/Updater.app"
  codesign "${SIGN_FLAGS[@]}" "$SPARKLE_FW"
fi

# Sign bundled CLI binary and main app bundle
codesign "${SIGN_FLAGS[@]}" "$MACOS_DIR/rune-cli"
codesign "${SIGN_FLAGS[@]}" "$APP_BUNDLE"

echo "▸ Verifying signature..."
codesign --verify --deep --strict "$APP_BUNDLE"

echo "✓ Built: $APP_BUNDLE (with bundled CLI at Contents/MacOS/rune-cli)"
