#!/bin/bash
# Compila (Apple Silicon + Intel) e gera build/Ondo.app.
# VERSION vem de version.txt; BUILD é o número de commits (o Sparkle compara por ele).
# Assina com "Ozix Self-Signed" se o certificado estiver no Keychain, senão ad-hoc.
set -euo pipefail
cd "$(dirname "$0")"

VERSION="${VERSION:-$(cat version.txt)}"
BUILD="${BUILD:-$(git rev-list --count HEAD)}"
SIGN_ID="-"
security find-identity -p codesigning | grep -q "Ozix Self-Signed" && SIGN_ID="Ozix Self-Signed"

swift build -c release --arch arm64 --arch x86_64
PRODUCTS="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)"

APP=build/Ondo.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$PRODUCTS/Ondo" "$APP/Contents/MacOS/Ondo"
install_name_tool -add_rpath @executable_path/../Frameworks "$APP/Contents/MacOS/Ondo" 2>/dev/null || true
cp -R "$PRODUCTS/Sparkle.framework" "$APP/Contents/Frameworks/"
sed -e "s/VERSION/$VERSION/" -e "s/BUILD/$BUILD/" Info.plist > "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp -R Resources/*.lproj "$APP/Contents/Resources/" # traduções (pt-BR é o texto do código; en em en.lproj)

S="$APP/Contents/Frameworks/Sparkle.framework/Versions/B"
for nested in "$S/XPCServices/Installer.xpc" "$S/XPCServices/Downloader.xpc" "$S/Autoupdate" "$S/Updater.app"; do
    [ -e "$nested" ] && codesign --force --sign "$SIGN_ID" "$nested"
done
codesign --force --sign "$SIGN_ID" "$APP/Contents/Frameworks/Sparkle.framework"
codesign --force --sign "$SIGN_ID" "$APP"

echo "OK: $APP $VERSION ($BUILD) $(lipo -archs "$APP/Contents/MacOS/Ondo")"
