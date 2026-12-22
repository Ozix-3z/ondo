// Testes da regra de foco (Sources/Ondo/FocusRules.swift), sem XCTest nem AppKit.
// Uso: swiftc Sources/Ondo/FocusRules.swift Tests/FocusRules/main.swift -o build/focus-tests && build/focus-tests
// (main.swift: o swiftc só aceita código solto no arquivo com esse nome)
import CoreGraphics
import Foundation

var failures = 0
func check(_ name: String, _ ok: Bool) {
    print(ok ? "  ok     \(name)" : "  FALHA  \(name)")
    if !ok { failures += 1 }
}

// Dois monitores lado a lado, em coordenadas do NSScreen: A (principal) e B à direita.
let a = CGRect(x: 0, y: 0, width: 1512, height: 982)
let b = CGRect(x: 1512, y: 0, width: 1920, height: 1080)
let screens = [a, b]
let H = a.height // altura da principal (o CGWindowList tem origem no topo dela)
func win(_ pid: Int32, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat = 800, _ h: CGFloat = 600,
         layer: Int = 0, alpha: Double = 1) -> FocusRules.Window {
    FocusRules.Window(pid: pid, layer: layer, alpha: alpha, bounds: CGRect(x: x, y: y, width: w, height: h))
}
let finder: Int32 = 100, safari: Int32 = 200, gather: Int32 = 300
func front(_ pid: Int32, _ windows: [FocusRules.Window]) -> [CGRect] {
    FocusRules.frontScreens(of: [pid], windows: windows, screens: screens, primaryHeight: H).map(\.frame)
}

print("== regra de foco (app em foco só conta onde está na frente)")
// Lista do CGWindowList: da frente para trás.
check("Finder atrás do Safari no mesmo monitor não pausa (clique na mesa)",
      front(finder, [win(safari, 100, 100), win(finder, 200, 150)]) == [])
check("Finder na frente pausa aquele monitor",
      front(finder, [win(finder, 200, 150), win(safari, 100, 100)]) == [a])
check("app só no monitor B pausa só o B",
      front(safari, [win(safari, 1600, 100)]) == [b])
check("app na frente em A e atrás em B: só A",
      front(safari, [win(safari, 100, 100), win(gather, 1600, 100), win(safari, 1700, 200)]) == [a])
check("janela pequena (< 100 px) não conta",
      front(finder, [win(finder, 10, 10, 80, 80)]) == [])
check("janela invisível (alpha 0) não conta",
      front(finder, [win(finder, 10, 10, alpha: 0)]) == [])
check("janela de outra camada (painel flutuante) não conta",
      front(finder, [win(finder, 10, 10, layer: 3)]) == [])
check("janela fora de todas as telas (Stage Manager) não conta",
      front(finder, [win(finder, -5000, -5000)]) == [])
check("painel flutuante de outro app não esconde a janela de trás",
      front(finder, [win(safari, 10, 10, layer: 3), win(finder, 200, 150)]) == [a])

print("== vídeo tocando (qualquer janela do app no monitor conta)")
let video = FocusRules.screens(of: [gather], windows: [win(safari, 100, 100), win(gather, 200, 150), win(gather, 1700, 200)],
                               screens: screens, primaryHeight: H)
check("vídeo em A (atrás) e em B", video.map(\.frame) == [a, b])
check("o app responsável vem junto", video.allSatisfy { $0.pid == gather })

print(failures == 0 ? "PASSOU" : "\(failures) FALHA(S)")
exit(failures == 0 ? 0 : 1)
