#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CONFIG="${1:-debug}"
BIN="$ROOT/.build/$CONFIG/SlyWriter"
APP="$ROOT/dist/SlyWriter.app"

cd "$ROOT"
swift build -c "$CONFIG"
[[ -f "$BIN" ]] || { echo "Missing $BIN" >&2; exit 1; }

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN" "$APP/Contents/MacOS/SlyWriter"
chmod +x "$APP/Contents/MacOS/SlyWriter"
cp "$ROOT/Support/Info.plist" "$APP/Contents/Info.plist"
codesign -f -s - --entitlements "$ROOT/Support/SlyWriter.entitlements" "$APP" 2>/dev/null \
  || codesign -f -s - "$APP" 2>/dev/null || true

echo "Built: $APP"
echo "Run:   open \"$APP\""