#!/bin/bash
# Compila (Apple Silicon + Intel) e gera build/LoopWall.app com assinatura ad-hoc.
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release --arch arm64 --arch x86_64
BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/LoopWall"

APP=build/LoopWall.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/LoopWall"
cp Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$APP"

echo "OK: $APP ($(lipo -archs "$APP/Contents/MacOS/LoopWall"))"
