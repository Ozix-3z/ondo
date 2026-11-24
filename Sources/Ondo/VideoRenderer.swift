import AVFoundation
import AppKit
import UniformTypeIdentifiers

extension URL {
    /// Vídeo vai para o AVPlayer; o resto (GIF, APNG, WebP, HEIC…) para o ImageIO.
    var isVideo: Bool { UTType(filenameExtension: pathExtension)?.conforms(to: .movie) ?? false }
}

/// Um player por monitor, para cada um poder pausar sozinho (ex.: só o monitor com o app em foco).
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
        layer.start(asset)
        layers.add(layer)
        layer.backgroundColor = NSColor.black.cgColor
        return layer
    }

    func layout(_ layer: CALayer, in bounds: CGRect, fit: FitMode, scale: CGFloat) {
        guard let layer = layer as? AVPlayerLayer else { return }
        layer.videoGravity = fit.videoGravity
        if fit == .center {
            let size = CGSize(width: naturalSize.width / scale, height: naturalSize.height / scale)
            layer.frame = CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                                 width: size.width, height: size.height)
        } else {
            layer.frame = bounds
        }
    }

    func setRate(_ rate: Double, layer: CALayer) {
        guard let layer = layer as? LoopingPlayerLayer else { return }
        layer.pendingSync = false
        layer.player?.rate = Float(rate) // 0 = pausado
    }

    func sync(_ layer: CALayer) {
        guard let layer = layer as? LoopingPlayerLayer, let player = layer.player else { return }
        // Player recém-criado ainda carregando: tenta de novo em 50 ms (cancelado se pausarem antes).
        guard player.currentItem?.status == .readyToPlay else {
            layer.pendingSync = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self, weak layer] in
                guard let self, let layer, layer.pendingSync else { return }
                self.sync(layer)
            }
            return
        }
        layer.pendingSync = false
        // Alinha com outro monitor que esteja tocando este arquivo; sem nenhum, só continua de onde parou.
        guard let leader = layers.allObjects.first(where: { $0 !== layer && $0.player?.timeControlStatus == .playing }),
              let leaderPlayer = leader.player else { player.rate = 1; return }
        // Começa daqui a 100 ms, no mesmo instante de host, na posição em que o outro estará.
        let lead = CMTime(seconds: 0.1, preferredTimescale: 600)
        let start = CMTimeAdd(CMClockGetTime(CMClockGetHostTimeClock()), lead)
        let position = CMTimeAdd(leaderPlayer.currentTime(), lead).seconds.truncatingRemainder(dividingBy: duration)
        player.setRate(1, time: CMTime(seconds: position, preferredTimescale: 600), atHostTime: start)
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
}

/// AVPlayerLayer que guarda o próprio looper (o AVPlayerLooper precisa ficar vivo para o loop continuar).
private final class LoopingPlayerLayer: AVPlayerLayer {
    private var looper: AVPlayerLooper?
    var pendingSync = false
    private var readyObservation: NSKeyValueObservation?
    private var readyCallback: (() -> Void)?

    /// Primeiro frame pronto (ou 2 s, para nunca travar a troca).
    func onReadyForDisplay(_ done: @escaping () -> Void) {
        if isReadyForDisplay { return done() }
        readyCallback = done
        readyObservation = observe(\.isReadyForDisplay) { [weak self] layer, _ in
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

    func start(_ asset: AVAsset) {
        let player = AVQueuePlayer()
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false // não impedir o repouso do monitor
        player.automaticallyWaitsToMinimizeStalling = false // exigido pelo setRate(_:time:atHostTime:)
        looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(asset: asset))
        self.player = player
    }

    /// Desliga o layer do player antes de desmontar o player: soltar o player com ele ainda ligado ao layer
    /// deixava um FigLayerSynchronizer (CoreMedia) preso a cada troca de vídeo (visto pelo `leaks` no smoke).
    func stop() {
        pendingSync = false
        readyObservation?.invalidate()
        readyObservation = nil
        readyCallback = nil
        let player = self.player as? AVQueuePlayer
        player?.pause()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.player = nil
        CATransaction.commit()
        looper?.disableLooping()
        looper = nil
        player?.removeAllItems()
    }
}
