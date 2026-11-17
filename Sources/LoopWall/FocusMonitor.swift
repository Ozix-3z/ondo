import AppKit

/// Descobre em qual monitor está a janela do app em foco (nil = desktop/Finder sem janela, ou desligado).
@MainActor
final class FocusMonitor: NSObject {
    var onChange: (() -> Void)?
    private(set) var focusedScreenFrame: CGRect?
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
        let frame = isEnabled ? currentFrame() : nil
        guard frame != focusedScreenFrame else { return }
        focusedScreenFrame = frame
        onChange?()
    }

    private func currentFrame() -> CGRect? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]]
        else { return nil }

        // A lista vem de frente para trás: a primeira janela normal do app é a que está em foco.
        // Posição e PID não exigem permissão de Gravação de Tela (só o título exigiria).
        let window = windows.lazy.compactMap { w -> CGRect? in
            guard w[kCGWindowOwnerPID as String] as? pid_t == app.processIdentifier,
                  w[kCGWindowLayer as String] as? Int == 0,
                  (w[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let dict = w[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: dict),
                  rect.width > 100, rect.height > 100
            else { return nil }
            return rect
        }.first
        guard let window, let primary = NSScreen.screens.first else { return nil }

        // Coordenadas do CGWindowList têm origem no topo da tela principal; as do NSScreen, embaixo.
        let flipped = CGRect(x: window.minX, y: primary.frame.height - window.maxY, width: window.width, height: window.height)
        func overlap(_ s: NSScreen) -> CGFloat {
            let i = s.frame.intersection(flipped)
            return i.isNull ? 0 : i.width * i.height
        }
        guard let screen = NSScreen.screens.max(by: { overlap($0) < overlap($1) }), overlap(screen) > 0 else { return nil }
        return screen.frame
    }
}
