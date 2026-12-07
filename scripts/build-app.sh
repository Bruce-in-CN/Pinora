#!/usr/bin/env bash
# Builds Shot.app into ./build.
#
# Signing: macOS keeps the Screen Recording grant per code signature. An ad-hoc
# signature changes on every build, so the grant is lost each time. Set
# SIGN_IDENTITY to a stable certificate (an Apple Development cert, or a
# self-signed code-signing cert from Keychain Access) to keep it across builds.
set -euo pipefail

cd "$(dirname "$0")/.."
CONFIG="${CONFIG:-release}"
# Default to the local self-signed dev cert when present (see README).
if [ -z "${SIGN_IDENTITY:-}" ] && security find-identity -p codesigning 2>/dev/null | grep -q '"Shot Dev Signing"'; then
  SIGN_IDENTITY="Shot Dev Signing"
fi
APP="build/Shot.app"

swift build -c "$CONFIG"
BIN="$(swift build -c "$CONFIG" --show-bin-path)/Shot"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Shot"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns Resources/MenuBarIcon.png "Resources/MenuBarIcon@2x.png" "$APP/Contents/Resources/"

codesign --force --options runtime --sign "${SIGN_IDENTITY:--}" "$APP"
echo "Built $APP (signed with: ${SIGN_IDENTITY:-ad-hoc})"
