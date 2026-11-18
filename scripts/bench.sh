#!/bin/bash
# Mede o custo do Ondo no Mac: CPU e memória do app, CPU do WindowServer (quem compõe a tela),
# uso da GPU e impacto de energia, por cenário (sem Ondo, cada monitor sozinho, todos), por arquivo.
# Usa uma cópia isolada (bundle próprio, ONDO_SMOKE=1: não mexe no fundo nem nas suas preferências).
# O Ondo instalado é fechado durante a medição e reaberto no fim.
# Uso: scripts/bench.sh arquivo1 [arquivo2 …]   (SECS=30 por cenário)
set -uo pipefail
cd "$(dirname "$0")/.."
SECS=${SECS:-30}
[ $# -gt 0 ] || { echo "uso: $0 arquivo…"; exit 1; }
./build.sh >/dev/null 2>&1 || { echo "build falhou"; exit 1; }

TMP=$(mktemp -d); APP="$TMP/OndoBench.app"; ID=app.ondo.bench
cp -R build/Ondo.app "$APP"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $ID" "$APP/Contents/Info.plist"
codesign --force --sign - "$APP" 2>/dev/null
WAS_RUNNING=$(pgrep -x Ondo >/dev/null && echo 1)
pkill -x Ondo; sleep 1
trap 'pkill -f OndoBench.app; defaults delete $ID >/dev/null 2>&1; rm -rf "$TMP"; [ -n "$WAS_RUNNING" ] && open /Applications/Ondo.app' EXIT

secs() { ps -o cputime= -p "$1" | awk -F: '{ print $(NF-1) * 60 + $NF }'; }
WS=$(pgrep -x WindowServer)
SCREEN_IDX=$(seq 0 $(($(system_profiler SPDisplaysDataType 2>/dev/null | grep -c "Resolution:") - 1)))

# Mede por SECS: "ondo_cpu% ondo_MB ws_cpu% gpu% energia"
measure() {
    local pid=$1 a b wa wb gpu energy mb top=""
    a=$([ -n "$pid" ] && secs "$pid" || echo 0); wa=$(secs "$WS")
    [ -n "$pid" ] && top -l $((SECS + 1)) -s 1 -pid "$pid" -stats power > "$TMP/top" 2>/dev/null & top=$!
    gpu=0
    for _ in $(seq "$SECS"); do
        gpu=$((gpu + $(ioreg -r -d 1 -c IOAccelerator | grep -o '"Device Utilization %"=[0-9]*' | head -1 | cut -d= -f2)))
        sleep 1
    done
    [ -n "$top" ] && wait "$top"
    b=$([ -n "$pid" ] && secs "$pid" || echo 0); wb=$(secs "$WS")
    energy=$([ -n "$pid" ] && awk '/^POWER/ { getline; if (++n > 1) { s += $1; c++ } } END { printf "%.1f", c ? s / c : 0 }' "$TMP/top" || echo -)
    mb=$([ -n "$pid" ] && footprint "$pid" 2>/dev/null | awk '/phys_footprint:/ { v = $2; if ($3 == "GB") v *= 1024; if ($3 == "KB") v /= 1024; print int(v); exit }' || echo -)
    awk -v a="$a" -v b="$b" -v wa="$wa" -v wb="$wb" -v g="$gpu" -v s="$SECS" -v e="$energy" -v m="$mb" -v p="$pid" \
        'BEGIN { printf "%s|%s|%.1f|%.1f|%s", (p ? sprintf("%.2f", (b - a) / s * 100) : "-"), m, (wb - wa) / s * 100, g / s, e }'
}

# Roda o Ondo com o arquivo $1, só no monitor $2 ("" = todos), pausado se $3 = 1.
run() {
    defaults delete $ID >/dev/null 2>&1
    defaults write $ID focusPause off; defaults write $ID pauseOnBattery -bool false
    [ "${3:-}" = 1 ] && defaults write $ID userPaused -bool true
    ONDO_SMOKE=1 ONDO_ONLY_SCREEN="$2" "$APP/Contents/MacOS/Ondo" > "$TMP/log" 2>&1 &
    local pid=$!
    sleep 1.5; open -a "$APP" "$1"
    for _ in $(seq 60); do grep -q "loaded" "$TMP/log" && break; sleep 0.25; done
    sleep 5 # assenta (decodificação, auto-ajuste)
    measure "$pid"
    kill "$pid"; wait "$pid" 2>/dev/null; sleep 2
}

# Monitores que o Ondo realmente usou, pelo log ("Ondo: <monitor> -> <arquivo>").
names() { sed -n 's/.*Ondo: \(.*\) -> .*/\1/p' "$TMP/log" | sort -u | paste -sd+ - | sed 's/+/ + /g'; }
row() { printf "| %s | %s | %s |\n" "$1" "$2" "$(echo "$3" | sed 's/|/ | /g')"; }
echo "Cada cenário: média de ${SECS} s. Energia = coluna POWER do top (mesma do Monitor de Atividade)."
echo
echo "| arquivo | monitores | CPU Ondo % | memória Ondo MB | CPU WindowServer % | GPU % | energia |"
echo "|---|---|---|---|---|---|---|"
row "—" "sem Ondo" "$(measure "")"
for f in "$@"; do
    name=$(basename "$f")
    i=0
    for _ in $SCREEN_IDX; do m=$(run "$f" "$i"); row "$name" "$(names)" "$m"; i=$((i + 1)); done
    m=$(run "$f" ""); row "$name" "$(names)" "$m"
done
m=$(run "$1" "" 1); row "$(basename "$1")" "$(names), pausado" "$m"
row "—" "sem Ondo (de novo)" "$(measure "")"
