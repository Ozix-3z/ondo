#!/bin/bash
# Teste automático do Ondo: builda, roda uma cópia isolada (bundle ID próprio, sem mexer nas suas
# preferências nem no fundo do sistema) e confere janelas, formatos, memória, leaks, CPU, alerta e instância única.
# Uso: scripts/smoke.sh [--login]   (--login também testa "Abrir no login"; o macOS mostra um aviso de item de login)
set -uo pipefail
cd "$(dirname "$0")/.."
FAILS=0
ok() { echo "  ok     $1"; }
fail() { echo "  FALHA  $1"; FAILS=$((FAILS + 1)); }
check() { if eval "$2"; then ok "$1"; else fail "$1"; fi; }

echo "== mídia de teste (testmedia/)"
M=testmedia
mkdir -p "$M"
gif() { ffmpeg -loglevel error -y -f lavfi -i "testsrc2=size=$2:rate=$3:duration=$4" \
          -vf "split[a][b];[a]palettegen[p];[b][p]paletteuse" "$M/$1"; }
[ -f "$M/test.gif" ] || gif test.gif 1280x720 15 4
[ -f "$M/quadrado.gif" ] || gif quadrado.gif 720x720 10 3
[ -f "$M/test.mp4" ] || ffmpeg -loglevel error -y -f lavfi -i "mandelbrot=size=1920x1080:rate=30" -t 6 -c:v h264 -pix_fmt yuv420p "$M/test.mp4"
[ -f "$M/test.png" ] || ffmpeg -loglevel error -y -f lavfi -i "testsrc2=size=640x360:rate=10:duration=2" -plays 0 -f apng "$M/test.png"
if command -v gif2webp >/dev/null; then [ -f "$M/test.webp" ] || gif2webp -quiet "$M/quadrado.gif" -o "$M/test.webp"; fi
echo "não é uma imagem" > "$M/broken.gif"

echo "== build"
./build.sh >/dev/null 2>&1 || { echo "  FALHA  build (rode ./build.sh para ver o erro)"; exit 1; }
ok "build ($(lipo -archs build/Ondo.app/Contents/MacOS/Ondo))"

TMP=$(mktemp -d)
APP="$TMP/OndoSmoke.app"
ID=app.ondo.smoketest
cp -R build/Ondo.app "$APP"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $ID" "$APP/Contents/Info.plist"
codesign --force --sign - "$APP" 2>/dev/null
defaults delete "$ID" >/dev/null 2>&1

# Janelas do processo: "<no nível do desktop> <monitores> <alertas>" (alerta = janela visível de nível 1…19).
cat > "$TMP/win.swift" <<'SWIFT'
import AppKit
let pid = Int32(CommandLine.arguments[1])!
let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
let mine = all.filter { $0[kCGWindowOwnerPID as String] as? Int32 == pid }.map { $0[kCGWindowLayer as String] as? Int ?? 0 }
print(mine.filter { $0 == Int(CGWindowLevelForKey(.desktopWindow)) }.count, NSScreen.screens.count, mine.filter { (1..<20).contains($0) }.count)
SWIFT
swiftc -o "$TMP/win" "$TMP/win.swift" 2>/dev/null
# Menor escala entre as telas (1 = não-Retina).
cat > "$TMP/env.swift" <<'SWIFT'
import AppKit
print(Int(NSScreen.screens.map(\.backingScaleFactor).min() ?? 2))
SWIFT
swiftc -o "$TMP/env" "$TMP/env.swift" 2>/dev/null
SCALE=$("$TMP/env")
# Tela não-Retina: o GIF ganha quadros no tamanho exato da tela (Lanczos), até 256 MB a mais (ver README).
MEM_LIMIT=$([ "${SCALE:-2}" -lt 2 ] && echo 656 || echo 400)
echo "   tela @${SCALE:-?}x"

ONDO_SMOKE=1 "$APP/Contents/MacOS/Ondo" >"$TMP/log" 2>&1 &
PID=$!
trap 'kill $PID 2>/dev/null; cp "$TMP/log" build/smoke-last.log 2>/dev/null; defaults delete $ID >/dev/null 2>&1; rm -f ~/Library/Preferences/$ID.plist; rm -rf "$TMP" ~/Library/Caches/$ID' EXIT
sleep 2
# Abre o arquivo no app e espera (até 10 s) o log dizer que carregou; falha se não carregar.
use() {
    local before
    before=$(grep -c "loaded .*/$1" "$TMP/log")
    open -a "$APP" "$M/$1"
    for _ in $(seq 40); do
        [ "$(grep -c "loaded .*/$1" "$TMP/log")" -gt "$before" ] && { sleep 1; return 0; }
        sleep 0.25
    done
    return 1
}
cpu_seconds() { ps -o cputime= -p "$PID" | awk -F: '{ print $(NF-1) * 60 + $NF }'; }
footprint_mb() { footprint "$PID" 2>/dev/null | awk '/phys_footprint:/ { v = $2; if ($3 == "GB") v *= 1024; if ($3 == "KB") v /= 1024; print int(v); exit }'; }

echo "== reprodução"
check "GIF carregado" "use test.gif"
read -r DESK SCREENS _ <<<"$("$TMP/win" "$PID")"
check "1 janela por monitor no nível do desktop ($DESK/$SCREENS)" "[ '$DESK' = '$SCREENS' ]"
MB=$(footprint_mb)
check "memória com o GIF de teste < $MEM_LIMIT MB (${MB} MB)" "[ ${MB:-9999} -lt $MEM_LIMIT ]"
check "PNG animado (APNG) carregado" "use test.png"
if [ -f "$M/test.webp" ]; then check "WebP animado carregado" "use test.webp"; fi
check "MP4 carregado" "use test.mp4"

echo "== trocas e recursos"
for _ in 1 2 3 4 5; do use test.gif; use test.mp4; done
use test.gif
leaks "$PID" > "$TMP/leaks" 2>/dev/null
LEAKS=$(awk '/leaks for/ { print $3; exit }' "$TMP/leaks")
check "0 leaks depois de 10 trocas (${LEAKS:-?})" "[ '${LEAKS:-x}' = '0' ]"
if [ "${LEAKS:-x}" != 0 ]; then
    echo "         amostra do relatório do leaks:"
    grep -E '^(Leak|[0-9]+ \(|STACK|ROOT)' "$TMP/leaks" | head -25 | cut -c1-160 | sed 's/^/         /'
    grep -B2 -A12 'leaks for' "$TMP/leaks" | head -30 | cut -c1-160 | sed 's/^/         | /'
fi
A=$(cpu_seconds); sleep 20; B=$(cpu_seconds)
PCT=$(echo "$A $B" | awk '{ printf "%.2f", ($2 - $1) / 20 * 100 }')
check "CPU < 1% em 20 s com o GIF (${PCT}%)" "awk 'BEGIN { exit !($PCT < 1) }'"

echo "== robustez"
ONDO_SMOKE=1 "$APP/Contents/MacOS/Ondo" >/dev/null 2>&1 &
SECOND=$!
sleep 3
check "segunda instância encerra sozinha" "! kill -0 $SECOND 2>/dev/null"
kill "$SECOND" 2>/dev/null
# Checa logo: um clique seu enquanto o teste roda pode fechar o alerta.
open -a "$APP" "$M/broken.gif"
sleep 1.5
read -r _ _ ALERTS <<<"$("$TMP/win" "$PID")"
check "arquivo corrompido mostra alerta" "[ '${ALERTS:-0}' -ge 1 ]"
check "app continua rodando depois do erro" "kill -0 $PID 2>/dev/null"
EXPECTED=3; [ -f "$M/test.webp" ] && EXPECTED=4 # gif, png, mp4 (+ webp): sem repetir e sem o corrompido
RECENTS=$(defaults read "$ID" recentFiles 2>/dev/null | grep -c "length =")
check "recentes: $RECENTS arquivos (esperado $EXPECTED)" "[ '$RECENTS' = '$EXPECTED' ]"

echo "== GIF grande como vídeo (opção Otimizar GIFs grandes, desligada por padrão)"
check "padrão: GIF não foi convertido" "! grep -q 'convertido em vídeo' '$TMP/log'"
kill "$PID" 2>/dev/null; wait "$PID" 2>/dev/null; sleep 1
defaults write "$ID" optimizeLargeGIFs -bool true
restart() { ONDO_SMOKE=1 "$APP/Contents/MacOS/Ondo" >>"$TMP/log" 2>&1 & PID=$!; sleep 2; }
restart
# test.gif tem ~220 MB decodificado: passa do limite de 64 MB e vira vídeo em cache (GIFTranscoder).
for _ in $(seq 60); do grep -q 'test.gif agora toca como vídeo' "$TMP/log" && break; sleep 0.5; done
check "GIF grande convertido em vídeo" "grep -q 'convertido em vídeo' '$TMP/log'"
sleep 2 # crossfade e liberação dos quadros do GIF
MB=$(footprint_mb)
check "memória com o GIF já como vídeo < 150 MB (${MB} MB)" "[ ${MB:-9999} -lt 150 ]"
kill "$PID" 2>/dev/null; wait "$PID" 2>/dev/null; sleep 1
restart
for _ in $(seq 40); do grep -q 'test.gif (vídeo otimizado)' "$TMP/log" && break; sleep 0.25; done
check "reaberto direto do vídeo em cache" "grep -q 'test.gif (vídeo otimizado)' '$TMP/log'"

if [ "${1:-}" = "--login" ]; then
    echo "== abrir no login"
    kill "$PID" 2>/dev/null; sleep 1 # senão a trava de instância única encerra a checagem
    OUT=$(ONDO_CHECK_LOGIN=1 "$APP/Contents/MacOS/Ondo" 2>/dev/null)
    echo "         $OUT  (0=desligado 1=ligado 2=precisa aprovar)"
    check "registrar e desfazer o item de login" "echo '$OUT' | grep -qE 'registrado=(1|2) depois=0'"
fi

echo
if [ "$FAILS" -eq 0 ]; then echo "PASSOU"; else echo "$FAILS FALHA(S) — log do app em build/smoke-last.log"; fi
if [ "$FAILS" -ne 0 ] && [ -n "${GITHUB_ACTIONS:-}" ]; then
    echo "== log do app"
    sed 's/^[0-9-]* [0-9:.]* //' "$TMP/log" | grep 'Ondo' | tail -60
fi
exit "$FAILS"
