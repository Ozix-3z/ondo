import AppKit

protocol Renderer: AnyObject {
    func makeLayer() -> CALayer
    func layout(_ layer: CALayer, in bounds: CGRect, fit: FitMode, scale: CGFloat)
    /// Velocidade contínua da animação: 0 = parado, 1 = normal.
    func setRate(_ rate: Double, layer: CALayer)
    /// Ao voltar de uma pausa com "Sincronizar monitores": entra no mesmo ponto dos outros monitores com este arquivo.
    func sync(_ layer: CALayer)
    /// Chama `done` (na main) quando o layer já tem imagem para mostrar — evita fade a partir do preto.
    func whenReady(_ layer: CALayer, _ done: @escaping () -> Void)
    /// Libera o que o layer usa (animação, player). Chamado ao trocar de arquivo ou fechar a janela.
    func teardown(_ layer: CALayer)
    /// Antes de pausar ou retomar este layer (o vídeo separa um player dividido entre monitores).
    func willSetPaused(_ paused: Bool, layer: CALayer)
}

extension Renderer {
    func willSetPaused(_ paused: Bool, layer: CALayer) {}
}

extension NSScreen {
    /// ID estável do monitor (o mesmo depois de reiniciar ou reconectar), para lembrar o arquivo de cada um.
    var uuid: String {
        let id = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0
        guard let u = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return "display-\(id)" } // i18n-ignore
        return CFUUIDCreateString(nil, u) as String
    }
}

/// Uma janela borderless no nível do desktop, cobrindo um monitor inteiro.
@MainActor
final class WallpaperWindowController: NSObject {
    private let window: NSWindow
    private(set) var scale: CGFloat
    private(set) var frame: CGRect // frame do monitor
    let uuid: String
    let name: String
    private(set) var renderer: Renderer?
    private var mediaLayer: CALayer?
    private var retiring: [(layer: CALayer, renderer: Renderer)] = [] // saindo no crossfade
    private var showToken = 0
    private var isPaused: Bool? // nil = layer novo, ainda sem estado
    private var rate = 1.0
    private var ramp: Timer?
    private let onOcclusionChange: () -> Void

    init(screen: NSScreen, onOcclusionChange: @escaping () -> Void) {
        self.onOcclusionChange = onOcclusionChange
        scale = screen.backingScaleFactor
        frame = screen.frame
        uuid = screen.uuid
        name = screen.localizedName
        window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        super.init()

        window.setFrame(screen.frame, display: false)
        // Acima da imagem de fundo do sistema, abaixo dos ícones (que ficam em .desktopIconWindow).
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.hasShadow = false
        window.isOpaque = true
        window.backgroundColor = .black

        let view = NSView(frame: CGRect(origin: .zero, size: screen.frame.size))
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.black.cgColor
        window.contentView = view

        NotificationCenter.default.addObserver(self, selector: #selector(occlusionChanged),
                                               name: NSWindow.didChangeOcclusionStateNotification, object: window)
        NotificationCenter.default.addObserver(self, selector: #selector(movedToScreen),
                                               name: NSWindow.didChangeScreenNotification, object: window)
    }

    /// Visível de verdade: na tela e não totalmente coberto por outras janelas.
    var isVisible: Bool { window.isVisible && window.occlusionState.contains(.visible) }

    /// Quando o monitor desta janela some (tampa do Mac fechada), o macOS joga a janela para outro monitor antes de
    /// avisar que a tela saiu. Sem esconder na hora, ela aparece menor no canto do outro monitor ("fantasma")
    /// até `screensChanged` fechá-la.
    @objc private func movedToScreen() {
        guard let screen = window.screen, screen.uuid != uuid else { return }
        window.alphaValue = 0
        window.orderOut(nil)
    }

    @objc private func occlusionChanged() {
        onOcclusionChange()
    }

    private static let fadeDuration = 0.5

    /// Troca o conteúdo com crossfade: o layer novo entra transparente por cima e aparece
    /// quando já tem imagem; o antigo continua tocando por baixo até o fade terminar.
    func show(_ renderer: Renderer, fit: FitMode) {
        stopRamp()
        if let mediaLayer, let old = self.renderer { retiring.append((mediaLayer, old)) }
        isPaused = nil
        rate = 1
        self.renderer = renderer
        let layer = renderer.makeLayer()
        layer.opacity = 0
        window.contentView?.layer?.addSublayer(layer)
        mediaLayer = layer
        apply(fit)

        let firstShow = !window.isVisible || window.alphaValue < 1 // fora da tela ou saindo num fade
        if firstShow {
            window.alphaValue = 0 // aparece em fade sobre o fundo do sistema
            window.orderFront(nil)
        }
        showToken += 1
        let token = showToken
        renderer.whenReady(layer) { [weak self] in
            guard let self, self.showToken == token else { return } // outra troca já começou
            let old = self.retiring
            self.retiring.removeAll()
            // Sem a animação implícita do Core Animation: ela (0,25 s) terminava antes do fade (0,5 s) e a
            // opacidade voltava de 1 para ~0,6, fazendo o arquivo anterior piscar por trás.
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.opacity = 1
            if firstShow {
                NSAnimationContext.runAnimationGroup { $0.duration = Self.fadeDuration; self.window.animator().alphaValue = 1 }
            } else {
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 0
                fade.toValue = 1
                fade.duration = Self.fadeDuration
                fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                layer.add(fade, forKey: "fadeIn")
            }
            CATransaction.commit()
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.fadeDuration) {
                for item in old { item.renderer.teardown(item.layer); item.layer.removeFromSuperlayer() }
            }
        }
    }

    var hasMedia: Bool { renderer != nil }

    /// Some com fade e libera tudo ("Remover wallpaper" ou monitor sem arquivo).
    func hide() {
        guard let renderer else { return }
        showToken += 1
        stopRamp()
        if let mediaLayer { retiring.append((mediaLayer, renderer)) }
        mediaLayer = nil
        self.renderer = nil
        NSAnimationContext.runAnimationGroup({ $0.duration = Self.fadeDuration; window.animator().alphaValue = 0 }) {
            MainActor.assumeIsolated {
                guard self.renderer == nil else { return } // voltou a mostrar algo durante o fade
                self.window.orderOut(nil)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.fadeDuration) { [weak self] in
            guard let self, self.renderer == nil else { return }
            self.removeMedia()
        }
    }

    /// O monitor continua ligado, mas mudou de posição, tamanho ou escala (ex.: a tampa do Mac abriu ou fechou
    /// e o macOS rearrumou as telas). Ajusta a janela no lugar: recriar faria fade e reiniciaria o vídeo.
    func move(to screen: NSScreen, fit: FitMode) {
        guard screen.frame != frame || screen.backingScaleFactor != scale else { return }
        frame = screen.frame
        scale = screen.backingScaleFactor
        window.setFrame(screen.frame, display: false)
        apply(fit)
    }

    /// O monitor desligou (tampa fechada): esconde e pausa, mas mantém janela e player para `unpark`.
    func park() {
        window.alphaValue = 0
        window.orderOut(nil)
        setPaused(true, synced: false)
    }

    /// O monitor voltou: devolve a janela à tela dele e mostra na hora (a tela ainda está acendendo).
    /// O `updatePlayback` seguinte retoma o vídeo, sincronizado com os outros monitores.
    func unpark(on screen: NSScreen, fit: FitMode) {
        frame = screen.frame
        scale = screen.backingScaleFactor
        window.setFrame(screen.frame, display: false) // o macOS tinha jogado a janela para outro monitor
        apply(fit)
        guard hasMedia else { return }
        window.alphaValue = 1
        window.orderFront(nil)
    }

    func apply(_ fit: FitMode) {
        guard let renderer, let mediaLayer, let bounds = window.contentView?.bounds else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        renderer.layout(mediaLayer, in: bounds, fit: fit, scale: scale)
        CATransaction.commit()
    }

    /// Pausa/retoma com rampa de velocidade (desacelera até parar, acelera ao voltar).
    /// Sincronizado: ao voltar, entra direto na posição do relógio compartilhado.
    func setPaused(_ paused: Bool, synced: Bool) {
        guard let renderer, let mediaLayer, paused != isPaused else { return }
        for item in retiring { item.renderer.setRate(paused ? 0 : 1, layer: item.layer) } // o antigo acompanha
        let isNew = isPaused == nil
        isPaused = paused
        stopRamp()
        renderer.willSetPaused(paused, layer: mediaLayer)
        if isNew {
            // Camada nova: só liga ou desliga. Sincronizar aqui faria o vídeo pular logo depois do primeiro
            // quadro, no meio do crossfade, e o arquivo antigo piscaria por baixo. (O GIF já nasce no relógio comum.)
            rate = paused ? 0 : 1
            renderer.setRate(rate, layer: mediaLayer)
        } else if !paused && synced {
            rate = 1
            renderer.sync(mediaLayer)
        } else {
            rampRate(to: paused ? 0 : 1)
        }
    }

    /// Ligar a sincronização com o monitor tocando: alinha ao relógio compartilhado.
    func resync() {
        guard isPaused == false, let renderer, let mediaLayer else { return }
        stopRamp()
        rate = 1
        renderer.sync(mediaLayer)
    }

    private static let rampDuration = 0.45

    private func rampRate(to target: Double) {
        let from = rate, start = CACurrentMediaTime()
        let duration = Self.rampDuration * abs(target - from)
        guard duration > 0 else { return }
        // ponytail: Timer a 60 Hz só durante a rampa (<0,5 s); CVDisplayLink seria mais preciso, mas não precisa.
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let renderer = self.renderer, let layer = self.mediaLayer else { return }
                let t = min((CACurrentMediaTime() - start) / duration, 1)
                let eased = t * t * (3 - 2 * t) // smoothstep
                self.rate = from + (target - from) * eased
                renderer.setRate(self.rate, layer: layer)
                if t >= 1 { self.stopRamp() }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        ramp = timer
    }

    private func stopRamp() {
        ramp?.invalidate()
        ramp = nil
    }

    func close() {
        stopRamp()
        NotificationCenter.default.removeObserver(self)
        showToken += 1
        removeMedia()
        renderer = nil
        window.orderOut(nil)
        window.close()
    }

    /// Libera o layer atual e os que estavam saindo no crossfade.
    private func removeMedia() {
        stopRamp()
        if let mediaLayer, let renderer { retiring.append((mediaLayer, renderer)) }
        for item in retiring { item.renderer.teardown(item.layer); item.layer.removeFromSuperlayer() }
        retiring.removeAll()
        mediaLayer = nil
    }
}
