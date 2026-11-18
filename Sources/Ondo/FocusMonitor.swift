import AppKit

/// Descobre em quais monitores o app em foco tem janela (vazio = desktop/Finder sem janela, ou desligado).
@MainActor
final class FocusMonitor: NSObject {
    var onChange: (() -> Void)?
    private(set) var focusedScreenFrames: [CGRect] = []
    private var timer: Timer?

    func start() {
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification,
                     NSWorkspace.didHideApplicationNotification, NSWorkspace.didUnhideApplicationNotification,
                     NSWorkspace.didTerminateApplicationNotification] {
            ws.addObserver(self, selector: #selector(refresh), name: name, object: nil)
        }
    }

    var isEnabled = false {
        didSet {
            timer?.invalidate()
            timer = nil
            if isEnabled {
                // ponytail: polling leve (2 s) pega janela movida/fechada/minimizada sem pedir permissão de
                // Acessibilidade; um AXObserver deixaria instantâneo, mas exige essa permissão.
                let t = Timer(timeInterval: 2, target: self, selector: #selector(refresh), userInfo: nil, repeats: true)
                t.tolerance = 1
                RunLoop.main.add(t, forMode: .common)
                timer = t
            }
            refresh()
        }
    }

    @objc func refresh() {
        let frames = isEnabled ? currentFrames() : []
        guard frames != focusedScreenFrames else { return }
        focusedScreenFrames = frames
        onChange?()
    }

    /// Todos os monitores com janela do app em foco. Não dá para saber qual janela dele recebe os cliques sem a
    /// permissão de Acessibilidade, e a ordem da lista não ajuda: uma janela em tela cheia num monitor vem sempre
    /// na frente das do outro. Então pausa todos os monitores em que o app aparece.
    private func currentFrames() -> [CGRect] {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]],
              let primary = NSScreen.screens.first
        else { return [] }

        // Posição e PID não exigem permissão de Gravação de Tela (só o título exigiria).
        var frames: [CGRect] = []
        for w in windows {
            guard w[kCGWindowOwnerPID as String] as? pid_t == app.processIdentifier,
                  w[kCGWindowLayer as String] as? Int == 0,
                  (w[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let dict = w[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: dict),
                  rect.width > 100, rect.height > 100
            else { continue }
            // Coordenadas do CGWindowList têm origem no topo da tela principal; as do NSScreen, embaixo.
            // Janela fora de todas as telas é a miniatura do Stage Manager: não conta.
            let flipped = CGRect(x: rect.minX, y: primary.frame.height - rect.maxY, width: rect.width, height: rect.height)
            func overlap(_ s: NSScreen) -> CGFloat {
                let i = s.frame.intersection(flipped)
                return i.isNull ? 0 : i.width * i.height
            }
            if let screen = NSScreen.screens.max(by: { overlap($0) < overlap($1) }), overlap(screen) > 0,
               !frames.contains(screen.frame) {
                frames.append(screen.frame)
            }
        }
        return frames.sorted { ($0.minX, $0.minY) < ($1.minX, $1.minY) }
    }
}
