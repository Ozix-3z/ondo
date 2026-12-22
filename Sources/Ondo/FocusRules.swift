import CoreGraphics

/// Regras de "qual monitor tem qual app", sem AppKit, para poder testar (Tests/FocusRulesTests.swift).
/// As janelas vêm do CGWindowListCopyWindowInfo, da frente para trás, em coordenadas com origem no topo da tela
/// principal; os monitores, em coordenadas do NSScreen (origem embaixo).
enum FocusRules {
    struct Window {
        let pid: Int32
        let layer: Int
        let alpha: Double
        let bounds: CGRect
    }

    /// Janela normal de app: camada 0, visível e não minúscula (barras, ícones e painéis pequenos não contam).
    static func isNormal(_ w: Window) -> Bool {
        w.layer == 0 && w.alpha > 0 && w.bounds.width > 100 && w.bounds.height > 100
    }

    /// Monitor com a maior área da janela. Janela fora de todas as telas (miniatura do Stage Manager) não tem.
    static func screen(of w: Window, screens: [CGRect], primaryHeight: CGFloat) -> CGRect? {
        let r = w.bounds
        let flipped = CGRect(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height)
        func overlap(_ s: CGRect) -> CGFloat {
            let i = s.intersection(flipped)
            return i.isNull ? 0 : i.width * i.height
        }
        guard let best = screens.max(by: { overlap($0) < overlap($1) }), overlap(best) > 0 else { return nil }
        return best
    }

    /// Monitores com alguma janela normal desses apps, em qualquer posição na pilha (vídeo tocando).
    /// Devolve o monitor e o app dono da primeira janela encontrada nele.
    static func screens(of pids: Set<Int32>, windows: [Window], screens: [CGRect],
                        primaryHeight: CGFloat) -> [(frame: CGRect, pid: Int32)] {
        guard !pids.isEmpty else { return [] }
        var found: [(frame: CGRect, pid: Int32)] = []
        for w in windows where pids.contains(w.pid) && isNormal(w) {
            if let s = screen(of: w, screens: screens, primaryHeight: primaryHeight), !found.contains(where: { $0.frame == s }) {
                found.append((s, w.pid))
            }
        }
        return sorted(found)
    }

    /// Monitores em que a janela normal **mais à frente** é de um desses apps (app em foco). Uma janela do app
    /// escondida atrás de outras não conta: clicar na mesa põe o Finder em foco, mas uma janela do Finder
    /// atrás de outras não deve pausar o wallpaper.
    static func frontScreens(of pids: Set<Int32>, windows: [Window], screens: [CGRect],
                             primaryHeight: CGFloat) -> [(frame: CGRect, pid: Int32)] {
        guard !pids.isEmpty else { return [] }
        var seen: [CGRect] = []
        var found: [(frame: CGRect, pid: Int32)] = []
        for w in windows where isNormal(w) {
            guard let s = screen(of: w, screens: screens, primaryHeight: primaryHeight), !seen.contains(s) else { continue }
            seen.append(s) // a primeira janela normal deste monitor é a da frente
            if pids.contains(w.pid) { found.append((s, w.pid)) }
        }
        return sorted(found)
    }

    private static func sorted(_ list: [(frame: CGRect, pid: Int32)]) -> [(frame: CGRect, pid: Int32)] {
        list.sorted { ($0.frame.minX, $0.frame.minY) < ($1.frame.minX, $1.frame.minY) }
    }
}
