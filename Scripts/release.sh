#!/usr/bin/env bash
# Production release script for Rune:
#   1. Runs unit tests
#   2. Builds & Developer-ID-signs Rune.app (with Hardened Runtime + Sparkle + bundled `rune-cli`)
#   3. Packages a clean drag-to-Applications DMG
#   4. Submits to Apple Notarization, staples, and verifies with Gatekeeper (spctl)
#
# Required environment variables:
#   CODESIGN_IDENTITY         e.g. "Developer ID Application: Jordan Gilliam (TEAMID)"
#   NOTARY_KEYCHAIN_PROFILE   keychain profile saved with `xcrun notarytool store-credentials`
#
# Optional environment variables:
#   RUNE_VERSION              default: 1.0.0
#   RUNE_BUILD                default: 1
#   RUNE_APPCAST_URL          Sparkle appcast.xml URL (enables automatic updates in Info.plist)
#   RUNE_SPARKLE_PUBLIC_KEY   Sparkle EdDSA public key (from Sparkle's `generate_keys`)
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="${RUNE_VERSION:-1.0.0}"
BUILD_NUM="${RUNE_BUILD:-1}"
IDENTITY="${CODESIGN_IDENTITY:-}"
NOTARY_PROFILE="${NOTARY_KEYCHAIN_PROFILE:-}"

if [[ -z "$IDENTITY" || "$IDENTITY" == "-" ]]; then
  echo "error: Set CODESIGN_IDENTITY to your 'Developer ID Application: ...' certificate." >&2
  exit 1
fi
if [[ -z "$NOTARY_PROFILE" ]]; then
  echo "error: Set NOTARY_KEYCHAIN_PROFILE (create once with: xcrun notarytool store-credentials)." >&2
  exit 1
fi

echo "▸ Running test suite..."
"$ROOT_DIR/Scripts/test.sh"

echo "▸ Building signed release Rune.app ($VERSION build $BUILD_NUM)..."
RUNE_VERSION="$VERSION" \
RUNE_BUILD="$BUILD_NUM" \
CODESIGN_IDENTITY="$IDENTITY" \
RUNE_APPCAST_URL="${RUNE_APPCAST_URL:-https://rune-app.dev-744.workers.dev/appcast.xml}" \
RUNE_SPARKLE_PUBLIC_KEY="${RUNE_SPARKLE_PUBLIC_KEY:-Nw9OqhOgHDmNN2fQU4rvcWxMOq9l0JhRj4ozoIdfFAA=}" \
  "$ROOT_DIR/Scripts/build-app.sh" release

APP_BUNDLE="$ROOT_DIR/build/Rune.app"
DMG_STAGING="$ROOT_DIR/build/dmg-staging"
DMG_PATH="$ROOT_DIR/build/Rune-${VERSION}-arm64.dmg"

echo "▸ Creating DMG at $DMG_PATH..."
rm -rf "$DMG_STAGING" "$DMG_PATH"
mkdir -p "$DMG_STAGING"
ditto "$APP_BUNDLE" "$DMG_STAGING/Rune.app"
ln -s /Applications "$DMG_STAGING/Applications"
hdiutil create -volname "Rune ${VERSION}" -srcfolder "$DMG_STAGING" -ov -format UDZO "$DMG_PATH"
rm -rf "$DMG_STAGING"

echo "▸ Signing DMG..."
codesign --force --sign "$IDENTITY" --timestamp "$DMG_PATH"

echo "▸ Submitting DMG for Apple Notarization..."
xcrun notarytool submit "$DMG_PATH" --keychain-profile "$NOTARY_PROFILE" --wait

echo "▸ Stapling notarization ticket..."
xcrun stapler staple "$DMG_PATH"
xcrun stapler staple "$APP_BUNDLE"
cp "$DMG_PATH" "$ROOT_DIR/build/Rune.dmg"

echo "▸ Verifying Gatekeeper acceptance..."
spctl --assess --type execute -vv "$APP_BUNDLE"
spctl --assess --type open --context context:primary-signature -vv "$DMG_PATH"
spctl --assess --type open --context context:primary-signature -vv "$ROOT_DIR/build/Rune.dmg"

echo ""
echo "✓ Release ready: $DMG_PATH"
echo "  SHA-256: $(shasum -a 256 "$DMG_PATH" | awk '{print $1}')"
if [[ -x "$ROOT_DIR/.build/artifacts/sparkle/Sparkle/bin/generate_appcast" ]]; then
  echo "  Next: upload $DMG_PATH to GitHub Release v${VERSION}, then refresh appcast & deploy:"
  echo "    .build/artifacts/sparkle/Sparkle/bin/generate_appcast --download-url-prefix \"https://github.com/nolly-studio/rune/releases/download/v${VERSION}/\" -o site/public/appcast.xml build/"
  echo "    (cd site && cf deploy ./public)"
fi
