#!/bin/bash
# Fotografa as boas-vindas e cada aba das Preferências, em português e em inglês, no modo claro e no escuro, em build/screenshots/.
# Usa uma cópia isolada (bundle próprio, ONDO_SMOKE=1: não mexe no fundo nem nas suas preferências).
# Uso: scripts/screenshots.sh   (depois do ./build.sh)
set -uo pipefail
cd "$(dirname "$0")/.."
OUT=build/screenshots
rm -rf "$OUT"; mkdir -p "$OUT"
TMP=$(mktemp -d); APP="$TMP/OndoShots.app"; ID=app.ondo.screenshots
cp -R build/Ondo.app "$APP"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $ID" "$APP/Contents/Info.plist"
codesign --force --sign - "$APP" 2>/dev/null
WAS_DARK=$(defaults read -g AppleInterfaceStyle 2>/dev/null)
trap 'pkill -f OndoShots.app; defaults delete $ID >/dev/null 2>&1; rm -rf "$TMP";
      if [ "$WAS_DARK" = Dark ]; then defaults write -g AppleInterfaceStyle Dark; else defaults delete -g AppleInterfaceStyle 2>/dev/null; fi' EXIT

# ID da maior janela normal (nível 0) do processo: a das Preferências.
cat > "$TMP/win.swift" <<'SWIFT'
import AppKit
let pid = Int32(CommandLine.arguments[1])!
let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
let mine = all.filter { $0[kCGWindowOwnerPID as String] as? Int32 == pid && $0[kCGWindowLayer as String] as? Int == 0 }
let area = { (w: [String: Any]) -> Double in
    let b = CGRect(dictionaryRepresentation: w[kCGWindowBounds as String] as! CFDictionary) ?? .zero
    return b.width * b.height
}
if let w = mine.max(by: { area($0) < area($1) }) { print(w[kCGWindowNumber as String] as! Int) }
SWIFT
swiftc -o "$TMP/win" "$TMP/win.swift" 2>/dev/null

for lang in pt-BR en; do
for mode in light dark; do
    if [ $mode = dark ]; then defaults write -g AppleInterfaceStyle Dark; else defaults delete -g AppleInterfaceStyle 2>/dev/null; fi
    for tab in welcome general display collection pauses performance about; do
        ONDO_SMOKE=1 ONDO_SETTINGS_TAB=$tab "$APP/Contents/MacOS/Ondo" -AppleLanguages "($lang)" >/dev/null 2>&1 &
        PID=$!
        WIN=""
        for _ in $(seq 20); do sleep 0.5; WIN=$("$TMP/win" "$PID"); [ -n "$WIN" ] && break; done
        sleep 1.5 # desenho e animações assentarem
        if [ -n "$WIN" ]; then screencapture -x -o -l "$WIN" "$OUT/$lang-$mode-$tab.png"; else screencapture -x "$OUT/$lang-$mode-$tab.png"; fi
        echo "$OUT/$lang-$mode-$tab.png ${WIN:+(janela $WIN)}"
        kill "$PID"; wait "$PID" 2>/dev/null || true
    done
done
done
exit 0
