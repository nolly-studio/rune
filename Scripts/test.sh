#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"

SWIFT_EXTRA_ARGS=()
# CommandLineTools-only setups on macOS 27 cannot build this package against MacOSX27.2.sdk
# (see build-app.sh); select MacOSX26.5.sdk when Xcode.app isn't active.
ACTIVE_DEV_DIR="$(xcode-select -p 2>/dev/null || true)"
if [[ "$ACTIVE_DEV_DIR" == "/Library/Developer/CommandLineTools" ]] && [[ -d "/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk" ]]; then
  export SDKROOT="/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk"
  # CommandLineTools keeps the Swift Testing macros outside the compiler's default plugin search path.
  # Without this the test target only "passes" from a warm build cache and fails on a clean compile.
  TESTING_PLUGIN_DIR="$ACTIVE_DEV_DIR/usr/lib/swift/host/plugins/testing"
  if [[ -d "$TESTING_PLUGIN_DIR" ]]; then
    SWIFT_EXTRA_ARGS+=(-Xswiftc -plugin-path -Xswiftc "$TESTING_PLUGIN_DIR")
  fi
fi

cd "$ROOT_DIR"
swift test ${SWIFT_EXTRA_ARGS[@]+"${SWIFT_EXTRA_ARGS[@]}"} "$@"
