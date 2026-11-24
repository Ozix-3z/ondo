#!/bin/bash
# Teste automático do Ondo (sempre em português: os checks leem o status do log): builda, roda uma cópia isolada (bundle ID próprio, sem mexer nas suas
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
[ -f "$M/test60.mp4" ] || ffmpeg -loglevel error -y -f lavfi -i "testsrc2=size=1920x1080:rate=60" -t 4 -c:v h264 -pix_fmt yuv420p "$M/test60.mp4"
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
# O Mac do CI vem com Acessibilidade › Reduzir movimento ligado, e o Ondo (certo) ficaria pausado o tempo todo.
# A opção fica desligada no teste, menos na etapa que confere justamente essa pausa.
defaults write "$ID" respectReduceMotion -bool false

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

ONDO_SMOKE=1 "$APP/Contents/MacOS/Ondo" -AppleLanguages "(pt-BR)" >"$TMP/log" 2>&1 &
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
# Raízes de vazamento de serviços do sistema, fora do código do Ondo. Só entra aqui com evidência no relatório:
# - com.apple.linkd: conexão XPC do Atalhos (App Intents) presa num ciclo, no Mac virtual do CI ("[no process]").
SYSTEM='com\.apple\.linkd\.'
# Raízes do relatório: linhas com 6 espaços e um número (as de baixo, mais recuadas, são o que elas seguram).
ROOTS=$(grep -E '^      [0-9]+ \(' "$TMP/leaks")
OWN=$(echo "$ROOTS" | grep -vE "$SYSTEM" | awk '{ s += $1 } END { print s + 0 }')
check "0 leaks do Ondo depois de 10 trocas (${OWN}; total ${LEAKS:-?}, o resto é de serviços do sistema)" "[ -n '$LEAKS' ] && [ '$OWN' = 0 ]"
echo "         raízes FigLayerSynchronizer (player de vídeo): $(echo "$ROOTS" | grep -c FigLayerSynchronizer) em 5 trocas para vídeo"
if [ "${LEAKS:-x}" != 0 ] && [ -n "$ROOTS" ]; then
    echo "         raízes do relatório do leaks:"
    echo "$ROOTS" | cut -c1-170 | sed 's/^/         /'
fi
# test.mp4 tem 6 s: tocando 8 s, tem que dar a volta (loop por fila, sem o AVPlayerLooper).
use test.mp4; sleep 8
check "vídeo repete sozinho (deu a volta)" "grep -q 'deu a volta' '$TMP/log'"
use test.gif
A=$(cpu_seconds); sleep 20; B=$(cpu_seconds)
PCT=$(echo "$A $B" | awk '{ printf "%.2f", ($2 - $1) / 20 * 100 }')
check "CPU < 1% em 20 s com o GIF (${PCT}%)" "awk 'BEGIN { exit !($PCT < 1) }'"

echo "== robustez"
ONDO_SMOKE=1 "$APP/Contents/MacOS/Ondo" -AppleLanguages "(pt-BR)" >/dev/null 2>&1 &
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
restart() { ONDO_SMOKE=1 "$APP/Contents/MacOS/Ondo" -AppleLanguages "(pt-BR)" >>"$TMP/log" 2>&1 & PID=$!; sleep 2; }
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

echo "== Mac quente (ONDO_FAKE_THERMAL)"
kill "$PID" 2>/dev/null; wait "$PID" 2>/dev/null; sleep 1
ONDO_SMOKE=1 ONDO_FAKE_THERMAL=serious "$APP/Contents/MacOS/Ondo" -AppleLanguages "(pt-BR)" >>"$TMP/log" 2>&1 & PID=$!
for _ in $(seq 30); do grep -q 'Pausado — Mac quente' "$TMP/log" && break; sleep 0.5; done
check "pausa com o Mac quente" "grep -q 'Pausado — Mac quente' '$TMP/log'"
kill "$PID" 2>/dev/null; wait "$PID" 2>/dev/null; sleep 1
defaults write "$ID" respectReduceMotion -bool true
ONDO_SMOKE=1 ONDO_FAKE_REDUCE_MOTION=1 "$APP/Contents/MacOS/Ondo" -AppleLanguages "(pt-BR)" >>"$TMP/log" 2>&1 & PID=$!
for _ in $(seq 30); do grep -q 'Pausado — Reduzir movimento' "$TMP/log" && break; sleep 0.5; done
check "pausa com Reduzir movimento" "grep -q 'Pausado — Reduzir movimento' '$TMP/log'"
defaults write "$ID" respectReduceMotion -bool false

echo "== vídeo otimizado (tamanho da tela e 30 fps, padrão)"
kill "$PID" 2>/dev/null; wait "$PID" 2>/dev/null; sleep 1
defaults delete "$ID" optimizeLargeGIFs
restart
check "vídeo de 60 fps carregado" "use test60.mp4"
for _ in $(seq 120); do grep -q 'test60.mp4 otimizado para' "$TMP/log" && break; sleep 0.5; done
check "cópia otimizada gerada ($(grep -o 'test60.mp4 otimizado para [^ ]* [0-9]* fps' "$TMP/log" | tail -1))" \
    "grep -q 'test60.mp4 otimizado para .* 30 fps' '$TMP/log'"
COPY=$(ls -t ~/Library/Caches/$ID/optimized/*.mov 2>/dev/null | head -1)
PROBE=$([ -n "$COPY" ] && ffprobe -v error -select_streams v:0 -show_entries stream=width,height,avg_frame_rate -of csv=p=0 "$COPY")
check "cópia em disco: ${PROBE:-nenhuma} (esperado ≤ 30 fps e menor que 1920x1080)" \
    "echo '$PROBE' | awk -F, '{ split(\$3, f, \"/\"); exit !(\$1 < 1920 && f[1] / f[2] <= 30.5) }'"
grep -q 'test60.mp4 agora toca a cópia otimizada' "$TMP/log" && sleep 2
A=$(cpu_seconds); sleep 10; B=$(cpu_seconds)
echo "  info   CPU com a cópia otimizada: $(echo "$A $B" | awk '{ printf "%.2f", ($2 - $1) / 10 * 100 }')% (Mac virtual: sem decodificador de hardware)"
kill "$PID" 2>/dev/null; wait "$PID" 2>/dev/null; sleep 1
restart
for _ in $(seq 40); do grep -q 'test60.mp4 (vídeo otimizado)' "$TMP/log" && break; sleep 0.25; done
check "reaberto direto da cópia otimizada" "grep -q 'test60.mp4 (vídeo otimizado)' '$TMP/log'"
defaults write "$ID" videoFrameRate original
defaults write "$ID" limitVideoToScreen -bool false
kill "$PID" 2>/dev/null; wait "$PID" 2>/dev/null; sleep 1
restart
for _ in $(seq 40); do [ "$(grep -c 'loaded .*/test60.mp4$' "$TMP/log")" -ge 2 ] && break; sleep 0.25; done
check "opções desligadas: toca o original" "[ \"\$(grep -c 'loaded .*/test60.mp4\$' '$TMP/log')\" -ge 2 ]"

echo "== coleção (pasta que troca sozinha)"
kill "$PID" 2>/dev/null; wait "$PID" 2>/dev/null; sleep 1
mkdir -p "$TMP/colecao"; cp "$M/quadrado.gif" "$TMP/colecao/1-quadrado.gif"; cp "$M/test.mp4" "$TMP/colecao/2-video.mp4"
BEFORE=$(defaults read "$ID" recentFiles 2>/dev/null | grep -c "length =")
ONDO_SMOKE=1 ONDO_COLLECTION_FOLDER="$TMP/colecao" ONDO_COLLECTION_SECONDS=4 "$APP/Contents/MacOS/Ondo" -AppleLanguages "(pt-BR)" >>"$TMP/log" 2>&1 & PID=$!
for _ in $(seq 40); do grep -q 'coleção -> 1-quadrado.gif' "$TMP/log" && break; sleep 0.25; done
check "coleção começa pelo primeiro arquivo" "grep -q 'coleção -> 1-quadrado.gif' '$TMP/log'"
for _ in $(seq 40); do grep -q 'coleção -> 2-video.mp4' "$TMP/log" && break; sleep 0.25; done
check "troca sozinha para o segundo" "grep -q 'coleção -> 2-video.mp4' '$TMP/log'"
for _ in $(seq 40); do [ "$(grep -c 'coleção -> 1-quadrado.gif' "$TMP/log")" -ge 2 ] && break; sleep 0.25; done
check "volta para o primeiro" "[ \"\$(grep -c 'coleção -> 1-quadrado.gif' '$TMP/log')\" -ge 2 ]"
AFTER=$(defaults read "$ID" recentFiles 2>/dev/null | grep -c "length =")
check "trocas da coleção não entram nos Recentes ($BEFORE → $AFTER)" "[ '$BEFORE' = '$AFTER' ]"

if [ "${1:-}" = "--login" ]; then
    echo "== abrir no login"
    kill "$PID" 2>/dev/null; sleep 1 # senão a trava de instância única encerra a checagem
    OUT=$(ONDO_CHECK_LOGIN=1 "$APP/Contents/MacOS/Ondo" -AppleLanguages "(pt-BR)" 2>/dev/null)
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
