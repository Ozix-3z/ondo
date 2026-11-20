#!/bin/sh
# Gera o DMG e o appcast.xml de uma versão (o CI chama quando a release é criada).
# Local: scripts/release.sh (assina o appcast com a chave "ozix" do Keychain).
# No CI a chave privada vem em SPARKLE_ED_KEY.
set -eu
cd "$(dirname "$0")/.."
NAME=Ondo
REPO=Ozix-3z/releases
MIN_OS=13.0
OUT=build
VERSION="${VERSION:-$(cat version.txt)}"
BUILD=$(git rev-list --count HEAD)

VERSION="$VERSION" BUILD="$BUILD" ./build.sh >/dev/null

DMG="$OUT/$NAME-$VERSION.dmg"
STAGE="$OUT/dmg-stage"
rm -rf "$OUT/dmg-stage" "$DMG"
mkdir "$STAGE"
cp -R "$OUT/$NAME.app" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "$NAME" -srcfolder "$STAGE" -format UDZO -ov "$DMG" >/dev/null
rm -rf "$OUT/dmg-stage"

SPARKLE_BIN=.build/artifacts/sparkle/Sparkle/bin
if [ -n "${SPARKLE_ED_KEY:-}" ]; then
  SIG=$(printf %s "$SPARKLE_ED_KEY" | "$SPARKLE_BIN/sign_update" --ed-key-file - "$DMG")
else
  SIG=$("$SPARKLE_BIN/sign_update" --account ozix "$DMG")
fi

cat > "$OUT/appcast.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>$NAME</title>
    <item>
      <title>$VERSION</title>
      <pubDate>$(LC_ALL=C date -u "+%a, %d %b %Y %H:%M:%S +0000")</pubDate>
      <sparkle:version>$BUILD</sparkle:version>
      <sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>$MIN_OS</sparkle:minimumSystemVersion>
      <sparkle:releaseNotesLink>https://github.com/$REPO/releases/tag/ondo-v$VERSION</sparkle:releaseNotesLink>
      <enclosure url="https://github.com/$REPO/releases/download/ondo-v$VERSION/$NAME-$VERSION.dmg" $SIG type="application/octet-stream"/>
    </item>
  </channel>
</rss>
XML
echo "$DMG"
