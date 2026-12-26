import AVFoundation
import AppKit
import UniformTypeIdentifiers

extension URL {
    /// Vídeo vai para o AVPlayer; o resto (GIF, APNG, WebP, HEIC…) para o ImageIO.
    var isVideo: Bool { UTType(filenameExtension: pathExtension)?.conforms(to: .movie) ?? false }
}

/// Cada monitor começa com um player próprio. Com "Sincronizar monitores", ao voltar de uma pausa junto com outro
/// monitor que já toca este arquivo, o layer passa a usar o **mesmo player** do outro: o vídeo é decodificado uma
/// vez só e os quadros são idênticos. Se um monitor pausa sozinho (app em foco só nele), ganha de novo um player
/// próprio, parado no mesmo instante. Com um monitor só, nada disso acontece.
final class VideoRenderer: Renderer {
    private let asset: AVURLAsset
    private let naturalSize: CGSize
    private let duration: Double
    private let layers = NSHashTable<LoopingPlayerLayer>.weakObjects() // um por monitor com este arquivo

    private init(asset: AVURLAsset, naturalSize: CGSize, duration: Double) {
        self.asset = asset
        self.naturalSize = naturalSize
        self.duration = duration
    }

    static func load(url: URL) async throws -> VideoRenderer {
        let asset = AVURLAsset(url: url)
        guard try await asset.load(.isPlayable),
              let track = try await asset.loadTracks(withMediaType: .video).first
        else { throw LoadError.invalid }
        let (size, transform) = try await track.load(.naturalSize, .preferredTransform)
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration > 0 else { throw LoadError.invalid }
        let r = size.applying(transform)
        return VideoRenderer(asset: asset, naturalSize: CGSize(width: abs(r.width), height: abs(r.height)), duration: duration)
    }

    func makeLayer() -> CALayer {
        let layer = LoopingPlayerLayer()
        layer.attach(LoopPlayer(asset: asset))
        layers.add(layer)
        layer.backgroundColor = NSColor.black.cgColor
        return layer
    }

    func layout(_ layer: CALayer, in bounds: CGRect, fit: FitMode, scale: CGFloat) {
        guard let layer = layer as? LoopingPlayerLayer else { return }
        layer.videoGravity = fit.videoGravity
        if fit == .center {
            let size = CGSize(width: naturalSize.width / scale, height: naturalSize.height / scale)
            layer.frame = CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                                 width: size.width, height: size.height)
        } else {
            layer.frame = bounds
        }
    }

    /// Antes da rampa de pausa/retomada: se o layer divide o player com um monitor que não vai pelo mesmo caminho,
    /// separa (player próprio, no mesmo instante e na mesma velocidade) para cada um pausar sozinho.
    func willSetPaused(_ paused: Bool, layer: CALayer) {
        guard let layer = layer as? LoopingPlayerLayer, let loop = layer.loop else { return }
        layer.wantsPaused = paused
        let partners = layers.allObjects.filter { $0 !== layer && $0.loop === loop }
        guard partners.contains(where: { $0.wantsPaused != paused }) else { return }
        layer.attach(LoopPlayer(asset: asset, at: loop.player.currentTime(), rate: loop.player.rate))
        ondoLog("%@: monitor com player próprio de novo (pausa só nele)", name)
    }

    func setRate(_ rate: Double, layer: CALayer) {
        guard let layer = layer as? LoopingPlayerLayer else { return }
        layer.pendingSync = false
        layer.loop?.player.rate = Float(rate) // 0 = pausado
        if rate == 0 { layer.freeze(asset) } else { layer.unfreeze() }
    }

    func sync(_ layer: CALayer) {
        guard let layer = layer as? LoopingPlayerLayer, let loop = layer.loop else { return }
        // Já divide o player com outro monitor: só segue tocando.
        if layers.allObjects.contains(where: { $0 !== layer && $0.loop === loop }) {
            layer.pendingSync = false
            loop.player.rate = 1
            layer.unfreeze()
            return
        }
        // Outro monitor tocando este arquivo: usa o player dele (mesmo quadro, decodificado uma vez só).
        if let leader = layers.allObjects.first(where: { $0 !== layer && $0.wantsPaused == false
                                                         && $0.loop?.player.timeControlStatus == .playing }),
           let shared = leader.loop {
            layer.pendingSync = false
            layer.attach(shared)
            layer.unfreeze()
            ondoLog("%@: monitores dividindo o mesmo player", name)
            return
        }
        // Ninguém tocando: continua de onde parou (player recém-criado ainda carregando: tenta de novo em 50 ms).
        guard loop.player.currentItem?.status == .readyToPlay else {
            layer.pendingSync = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self, weak layer] in
                guard let self, let layer, layer.pendingSync else { return }
                self.sync(layer)
            }
            return
        }
        layer.pendingSync = false
        loop.player.rate = 1
        layer.unfreeze()
    }

    func whenReady(_ layer: CALayer, _ done: @escaping () -> Void) {
        guard let layer = layer as? LoopingPlayerLayer else { return done() }
        layer.onReadyForDisplay(done)
    }

    func teardown(_ layer: CALayer) {
        guard let layer = layer as? LoopingPlayerLayer else { return }
        layers.remove(layer)
        layer.stop()
    }

    private var name: String { asset.url.lastPathComponent }
}

/// Um AVQueuePlayer que repete o vídeo sem parar, com uma fila de cópias do item (o que o AVPlayerLooper faz por
/// dentro). Não usamos o AVPlayerLooper: ele vaza um FigLayerSynchronizer por player, mesmo fora do Ondo
/// (0 raízes sem ele, 5 com ele, em 5 players). Pode alimentar vários layers (monitores sincronizados);
/// é desmontado quando o último solta.
private final class LoopPlayer {
    let player = AVQueuePlayer()
    private let asset: AVAsset
    private let ownItems = NSHashTable<AVPlayerItem>.weakObjects()
    private var endObserver: NSObjectProtocol?
    private var loggedLoop = false
    private var users = 0

    init(asset: AVAsset, at time: CMTime? = nil, rate: Float = 0) {
        self.asset = asset
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false // não impedir o repouso do monitor
        player.automaticallyWaitsToMinimizeStalling = false
        player.actionAtItemEnd = .advance
        // Sempre um item pronto atrás do que toca: a emenda do loop não pausa.
        for _ in 0..<2 { enqueue() }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: nil,
                                                             queue: .main) { [weak self] note in
            guard let self, let item = note.object as? AVPlayerItem, self.ownItems.contains(item) else { return }
            self.enqueue()
            if !self.loggedLoop {
                self.loggedLoop = true
                ondoLog("%@ deu a volta", (self.asset as? AVURLAsset)?.url.lastPathComponent ?? "vídeo")
            }
        }
        if let time { player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) }
        player.rate = rate
    }

    private func enqueue() {
        let item = AVPlayerItem(asset: asset)
        ownItems.add(item)
        player.insert(item, after: nil)
    }

    func retain() { users += 1 }

    func release() {
        users -= 1
        guard users <= 0 else { return }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        player.pause()
        player.removeAllItems()
    }
}

/// Layer de um monitor: mostra um LoopPlayer (próprio ou dividido com outro monitor) num AVPlayerLayer interno.
/// Trocar de player num AVPlayerLayer apaga a imagem até o novo ter quadro (piscava preto ao pausar ou voltar
/// com dois monitores). Aqui o player novo entra num AVPlayerLayer por cima, transparente até ter imagem, e só
/// então o antigo sai.
private final class LoopingPlayerLayer: CALayer {
    private(set) var loop: LoopPlayer?
    var pendingSync = false
    var wantsPaused = false
    var videoGravity: AVLayerVideoGravity = .resizeAspectFill {
        didSet {
            for layer in videoLayers { layer.videoGravity = videoGravity }
            still?.contentsGravity = stillGravity
        }
    }
    private var current: AVPlayerLayer? // o que está na tela
    private var incoming: (layer: AVPlayerLayer, loop: LoopPlayer, observation: NSKeyValueObservation)?
    private var outgoing: LoopPlayer?
    private var readyObservation: NSKeyValueObservation?
    private var readyCallback: (() -> Void)?
    private var still: CALayer?
    private var stillGenerator: AVAssetImageGenerator?
    private var stillToken = 0

    private var videoLayers: [AVPlayerLayer] { [current, incoming?.layer].compactMap { $0 } }
    var isReadyForDisplay: Bool { current?.isReadyForDisplay ?? false }

    override func layoutSublayers() {
        super.layoutSublayers()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for layer in videoLayers { layer.frame = bounds }
        still?.frame = bounds
        CATransaction.commit()
    }

    private func makeVideoLayer(_ loop: LoopPlayer) -> AVPlayerLayer {
        let layer = AVPlayerLayer(player: loop.player)
        layer.videoGravity = videoGravity
        layer.frame = bounds
        return layer
    }

    /// Troca o player do layer sem apagar a imagem. Desliga o layer do antigo antes de soltá-lo (soltar um
    /// player ainda ligado a um layer prendia memória do CoreMedia).
    func attach(_ new: LoopPlayer) {
        cancelIncoming()
        guard new !== loop else { return }
        new.retain()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard let current, current.isReadyForDisplay else {
            // Nada na tela ainda: liga direto.
            let old = loop
            self.current?.player = nil
            self.current?.removeFromSuperlayer()
            let layer = makeVideoLayer(new)
            insertSublayer(layer, at: 0)
            self.current = layer
            loop = new
            old?.release()
            return
        }
        let layer = makeVideoLayer(new)
        insertSublayer(layer, above: current)
        outgoing = loop
        loop = new
        let observation = layer.observe(\.isReadyForDisplay) { [weak self] _, _ in
            DispatchQueue.main.async { self?.finishIncoming() }
        }
        incoming = (layer, new, observation)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self, weak layer] in
            guard let self, let layer, self.incoming?.layer === layer else { return }
            self.finishIncoming(force: true)
        }
    }

    private func finishIncoming(force: Bool = false) {
        guard let incoming, force || incoming.layer.isReadyForDisplay else { return }
        self.incoming = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        current?.player = nil
        current?.removeFromSuperlayer()
        current = incoming.layer
        CATransaction.commit()
        outgoing?.release()
        outgoing = nil
    }

    /// Outra troca antes da anterior terminar: o player que estava entrando sai, o da tela continua.
    private func cancelIncoming() {
        guard let pending = incoming else { return }
        incoming = nil
        pending.layer.player = nil
        pending.layer.removeFromSuperlayer()
        // O da tela (outgoing) volta a ser o atual; o que entrava é solto.
        if let outgoing {
            loop = outgoing
            self.outgoing = nil
        }
        pending.loop.release()
    }

    /// Pausado, o AVPlayerLayer não redesenha: se o macOS descarta a imagem dele (a janela do wallpaper ficou
    /// coberta ou trocou de app pelo Dock), o quadro some e fica só o fundo preto até o vídeo voltar a tocar.
    /// Um quadro parado por cima, idêntico ao do instante da pausa, segura a imagem. Custa decodificar um quadro
    /// por pausa; sai assim que o vídeo volta a andar.
    func freeze(_ asset: AVAsset) {
        guard still == nil, stillGenerator == nil, let item = loop?.player.currentItem else { return }
        stillToken += 1
        let token = stillToken
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        stillGenerator = generator
        generator.generateCGImageAsynchronously(for: item.currentTime()) { image, _, _ in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.stillToken == token else { return }
                self.stillGenerator = nil
                guard let image, self.loop?.player.rate == 0 else { return }
                let still = CALayer()
                still.contents = image
                still.contentsGravity = self.stillGravity
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                still.frame = self.bounds
                self.addSublayer(still)
                CATransaction.commit()
                self.still = still
            }
        }
    }

    func unfreeze() {
        guard still != nil || stillGenerator != nil else { return }
        stillToken += 1
        stillGenerator?.cancelAllCGImageGeneration()
        stillGenerator = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        still?.removeFromSuperlayer()
        CATransaction.commit()
        still = nil
    }

    private var stillGravity: CALayerContentsGravity {
        switch videoGravity {
        case .resize: return .resize
        case .resizeAspect: return .resizeAspect
        default: return .resizeAspectFill
        }
    }

    /// Primeiro frame pronto (ou 2 s, para nunca travar a troca).
    func onReadyForDisplay(_ done: @escaping () -> Void) {
        guard let current, !current.isReadyForDisplay else { return done() }
        readyCallback = done
        readyObservation = current.observe(\.isReadyForDisplay) { [weak self] layer, _ in
            guard layer.isReadyForDisplay else { return }
            DispatchQueue.main.async { self?.fireReady() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.fireReady() }
    }

    private func fireReady() {
        readyObservation = nil
        guard let done = readyCallback else { return }
        readyCallback = nil
        done()
    }

    func stop() {
        unfreeze()
        cancelIncoming()
        pendingSync = false
        readyObservation?.invalidate()
        readyObservation = nil
        readyCallback = nil
        // Pausa só se o player for só deste layer; dividido, o outro monitor continua tocando.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        current?.player = nil
        current?.removeFromSuperlayer()
        current = nil
        CATransaction.commit()
        loop?.release()
        loop = nil
    }
}
