#!/bin/bash
# Diagnóstico: o AVPlayerLayer vaza um FigLayerSynchronizer por player, mesmo fora do Ondo?
# Cria e destrói N players num layer, sem código do Ondo, em três variantes, e conta as raízes no `leaks`.
# Uso: scripts/avplayer-leak-repro.sh video.mp4
set -uo pipefail
VIDEO=${1:?uso: $0 video.mp4}
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
cat > "$TMP/repro.swift" <<'SWIFT'
import AppKit
import AVFoundation
let url = URL(fileURLWithPath: CommandLine.arguments[1])
let variant = CommandLine.arguments[2] // plain | looper | detached
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 180), styleMask: .borderless, backing: .buffered, defer: false)
window.contentView!.wantsLayer = true
window.orderFront(nil)
func spin(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
for _ in 0..<5 {
    autoreleasepool {
        let player = AVQueuePlayer()
        player.isMuted = true
        var looper: AVPlayerLooper?
        if variant == "plain" { player.insert(AVPlayerItem(url: url), after: nil) }
        else { looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url)) }
        let layer = AVPlayerLayer(player: player)
        layer.frame = window.contentView!.bounds
        if variant != "detached" { window.contentView!.layer!.addSublayer(layer) }
        player.play()
        spin(1)
        player.pause()
        layer.player = nil
        looper?.disableLooping()
        looper = nil
        player.removeAllItems()
        layer.removeFromSuperlayer()
    }
    spin(0.3)
}
print("pronto")
fflush(stdout)
spin(600)
SWIFT
swiftc -O -o "$TMP/repro" "$TMP/repro.swift" || exit 1
for variant in plain looper detached; do
    "$TMP/repro" "$VIDEO" "$variant" > "$TMP/out" 2>/dev/null &
    PID=$!
    for _ in $(seq 60); do grep -q pronto "$TMP/out" && break; sleep 0.5; done
    sleep 1
    leaks "$PID" > "$TMP/leaks" 2>/dev/null
    FIG=$(grep -cE '^      [0-9]+ \(.*FigLayerSynchronizer' "$TMP/leaks")
    TOTAL=$(awk '/leaks for/ { print $3; exit }' "$TMP/leaks")
    echo "AVPlayerLayer sem Ondo, variante $variant: $FIG raízes FigLayerSynchronizer em 5 players (leaks total ${TOTAL:-?})"
    kill "$PID" 2>/dev/null; wait "$PID" 2>/dev/null
done
exit 0
