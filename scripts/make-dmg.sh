#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/dist/SlyWriter.app"
PLIST="$ROOT/Support/Info.plist"
VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$PLIST")"
DMG="$ROOT/dist/SlyWriter-${VERSION}.dmg"
STAGE="$(mktemp -d "${TMPDIR:-/tmp}/slywriter-dmg.XXXXXX")"

cleanup() {
  rm -rf "$STAGE"
}
trap cleanup EXIT

cd "$ROOT"
if [[ "${SKIP_APP_BUILD:-0}" != "1" ]]; then
  "$ROOT/scripts/build-app.sh" release
fi

[[ -d "$APP" ]] || { echo "Missing $APP" >&2; exit 1; }

ditto "$APP" "$STAGE/SlyWriter.app"
ln -s /Applications "$STAGE/Applications"

rm -f "$DMG"
hdiutil create \
  -volname "slywriter" \
  -srcfolder "$STAGE" \
  -ov \
  -format UDZO \
  "$DMG"

echo "Created DMG: $DMG"
