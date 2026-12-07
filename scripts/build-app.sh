#!/usr/bin/env bash
# Builds Pinora.app into ./build.
#
# Signing: macOS keeps the Screen Recording grant per code signature. An ad-hoc
# signature changes on every build, so the grant is lost each time. Set
# SIGN_IDENTITY to a stable certificate (an Apple Development cert, or a
# self-signed code-signing cert from Keychain Access) to keep it across builds.
set -euo pipefail

cd "$(dirname "$0")/.."
CONFIG="${CONFIG:-release}"
# Default to the local self-signed dev cert when present (see README).
if [ -z "${SIGN_IDENTITY:-}" ]; then
  IDS="$(security find-identity -p codesigning 2>/dev/null || true)"
  for id in "Pinora Dev Signing"; do
    if grep -q "\"$id\"" <<<"$IDS"; then SIGN_IDENTITY="$id"; break; fi
  done
fi
APP="build/Pinora.app"

swift build -c "$CONFIG"
BIN="$(swift build -c "$CONFIG" --show-bin-path)/Pinora"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Pinora"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns Resources/MenuBarIcon.png "Resources/MenuBarIcon@2x.png" "$APP/Contents/Resources/"

codesign --force --options runtime --sign "${SIGN_IDENTITY:--}" "$APP"
echo "Built $APP (signed with: ${SIGN_IDENTITY:-ad-hoc})"
