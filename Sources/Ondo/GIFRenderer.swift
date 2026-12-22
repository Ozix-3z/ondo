import AppKit
import ImageIO
import IOSurface
import CoreVideo
import Accelerate

/// Imagens animadas (GIF, APNG, WebP, HEIC) via ImageIO. Imagem de 1 quadro vira fundo estático.
/// Frames decodificados uma vez e compartilhados entre os layers de todos os monitores.
/// Em telas não-Retina, cada layer ganha frames próprios no tamanho exato da tela (ver `layout`).
/// Imutável depois do init, por isso pode ser usado fora da main thread.
final class GIFRenderer: Renderer, @unchecked Sendable {
    private let frames: [IOSurface] // um por troca de quadro; quadros iguais são a mesma IOSurface
    private let uniqueCount: Int // quantas IOSurfaces distintas (a memória de verdade)
    private let keyTimes: [NSNumber]
    private let duration: CFTimeInterval
    /// Relógio compartilhado: todos os layers medem a fase da animação a partir daqui.
    private let epoch = CACurrentMediaTime()

    /// Teto de memória para os frames decodificados (bytes).
    private static let memoryBudget = 256.0 * 1024 * 1024

    init(url: URL, maxPixelSize: CGFloat) throws {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) > 0, case let (width, height)? = Self.pixelSize(source)
        else { throw LoadError.invalid }

        let count = CGImageSourceGetCount(source)
        // Nunca maior que o GIF nem que a maior tela; reduz mais se estourar o orçamento de memória.
        var side = min(max(width, height), Double(maxPixelSize))
        let scale = side / max(width, height)
        let bytes = Double(count) * width * height * scale * scale * 4
        if bytes > Self.memoryBudget { side *= (Self.memoryBudget / bytes).squareRoot() }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: max(Int(side), 1),
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: false,
        ]

        var frames: [IOSurface] = []
        var delays: [Double] = []
        var unique: [Int: [IOSurface]] = [:] // hash dos bytes -> quadros distintos com esse hash
        frames.reserveCapacity(count)
        for i in 0..<count {
            guard let thumb = CGImageSourceCreateThumbnailAtIndex(source, i, options as CFDictionary),
                  var image = Self.surface(from: thumb) else { continue }
            let delay = Self.delay(source, i)
            // Quadro igual a um já decodificado: usa o mesmo (memória uma vez só, imagem idêntica).
            let hash = Self.hash(image)
            if let same = unique[hash]?.first(where: { Self.equal($0, image) }) {
                image = same
            } else {
                unique[hash, default: []].append(image)
            }
            // Igual ao anterior: só estende a duração dele (o Core Animation troca o conteúdo menos vezes).
            if let last = frames.last, last === image {
                delays[delays.count - 1] += delay
                continue
            }
            frames.append(image)
            delays.append(delay)
        }
        guard !frames.isEmpty else { throw LoadError.invalid }

        let total = delays.reduce(0, +)
        var t = 0.0
        var keyTimes: [NSNumber] = []
        for d in delays { keyTimes.append(NSNumber(value: t / total)); t += d }
        keyTimes.append(1) // modo discreto: um keyTime a mais que valores

        let distinct = Set(frames.map(ObjectIdentifier.init)).count
        if frames.count < count || distinct < frames.count {
            ondoLog("GIF %@: %d quadros, %d trocas, %d distintos", url.lastPathComponent, count, frames.count, distinct)
        }
        self.frames = frames
        self.uniqueCount = distinct
        self.keyTimes = keyTimes
        self.duration = total
    }

    /// Largura e altura do primeiro quadro, em pixels.
    static func pixelSize(_ source: CGImageSource) -> (Double, Double)? {
        guard let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Double,
              let height = props[kCGImagePropertyPixelHeight] as? Double, width > 0, height > 0 else { return nil }
        return (width, height)
    }

    /// Hash dos pixels do quadro (só no load). Colisão é resolvida por `equal`.
    private static func hash(_ surface: IOSurface) -> Int {
        surface.lock(options: .readOnly, seed: nil)
        defer { surface.unlock(options: .readOnly, seed: nil) }
        var hasher = Hasher()
        hasher.combine(bytes: UnsafeRawBufferPointer(start: surface.baseAddress, count: surface.bytesPerRow * surface.height))
        return hasher.finalize()
    }

    private static func equal(_ a: IOSurface, _ b: IOSurface) -> Bool {
        guard a.width == b.width, a.height == b.height, a.bytesPerRow == b.bytesPerRow else { return false }
        a.lock(options: .readOnly, seed: nil)
        b.lock(options: .readOnly, seed: nil)
        defer {
            b.unlock(options: .readOnly, seed: nil)
            a.unlock(options: .readOnly, seed: nil)
        }
        return memcmp(a.baseAddress, b.baseAddress, a.bytesPerRow * a.height) == 0
    }

    /// Copia o frame para uma IOSurface BGRA. O Core Animation usa IOSurface direto (zero-copy);
    /// com CGImage ele mantém uma segunda cópia convertida, dobrando a memória.
    private static func surface(from image: CGImage) -> IOSurface? {
        guard let surface = makeSurface(image.width, image.height) else { return nil }
        surface.lock(options: [], seed: nil)
        defer { surface.unlock(options: [], seed: nil) }
        guard let ctx = CGContext(data: surface.baseAddress, width: image.width, height: image.height,
                                  bitsPerComponent: 8, bytesPerRow: surface.bytesPerRow,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return surface
    }

    private static func makeSurface(_ width: Int, _ height: Int) -> IOSurface? {
        IOSurface(properties: [.width: width, .height: height, .bytesPerElement: 4, .pixelFormat: kCVPixelFormatType_32BGRA])
    }

    /// (dicionário, delay sem limite, delay) de cada formato animado que o ImageIO lê.
    private static let delayKeys: [(CFString, CFString, CFString)] = [
        (kCGImagePropertyGIFDictionary, kCGImagePropertyGIFUnclampedDelayTime, kCGImagePropertyGIFDelayTime),
        (kCGImagePropertyPNGDictionary, kCGImagePropertyAPNGUnclampedDelayTime, kCGImagePropertyAPNGDelayTime),
        (kCGImagePropertyWebPDictionary, kCGImagePropertyWebPUnclampedDelayTime, kCGImagePropertyWebPDelayTime),
        (kCGImagePropertyHEICSDictionary, kCGImagePropertyHEICSUnclampedDelayTime, kCGImagePropertyHEICSDelayTime),
    ]

    static func delay(_ source: CGImageSource, _ index: Int) -> Double {
        let props = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
        let value = delayKeys.lazy.compactMap { dict, unclamped, clamped -> Double? in
            guard let d = props?[dict] as? [CFString: Any] else { return nil }
            return (d[unclamped] as? Double) ?? (d[clamped] as? Double)
        }.first ?? 0.1
        // Mesmo comportamento dos navegadores: delays ~0 viram 100 ms.
        return value < 0.011 ? 0.1 : value
    }

    func makeLayer() -> CALayer {
        let layer = CALayer()
        layer.backgroundColor = NSColor.black.cgColor // GIF com transparência não deixa o arquivo anterior aparecer por baixo
        show(frames, on: layer, name: Self.sourceName)
        return layer
    }

    /// Troca os frames do layer mantendo a fase da animação (sem voltar ao frame 0).
    private func show(_ frames: [IOSurface], on layer: CALayer, name: String) {
        layer.name = name
        layer.contents = frames[0]
        guard frames.count > 1 else { return }
        let anim = CAKeyframeAnimation(keyPath: "contents")
        anim.values = frames
        anim.keyTimes = keyTimes
        anim.calculationMode = .discrete
        anim.duration = duration
        anim.repeatCount = .infinity
        anim.isRemovedOnCompletion = false
        anim.beginTime = layer.animation(forKey: "gif")?.beginTime ?? epoch
        layer.add(anim, forKey: "gif")
    }

    private static let sourceName = "source"
    private static let scaleQueue = DispatchQueue(label: "Ondo.gif-scale", qos: .utility)

    func layout(_ layer: CALayer, in bounds: CGRect, fit: FitMode, scale: CGFloat) {
        layer.frame = bounds
        layer.contentsGravity = fit.contentsGravity
        layer.contentsScale = scale // .center: 1 pixel do GIF = 1 pixel da tela

        // Auto-ajuste: em tela não-Retina o redimensionamento bilinear do Core Animation fica visivelmente
        // borrado, então geramos (em segundo plano, com Lanczos) frames no tamanho exato da tela.
        // No Retina a densidade já esconde isso e não vale a memória extra. ".center" já é 1:1.
        let width = Int(bounds.width * scale), height = Int(bounds.height * scale)
        let exact = scale < 2 && fit != .center
            && Double(uniqueCount * width * height * 4) <= Self.memoryBudget
        let wanted = exact ? "\(width)x\(height)-\(fit.rawValue)" : Self.sourceName
        guard layer.name != wanted else { return }

        // Mostra os frames originais já (com o novo ajuste) enquanto os exatos são gerados.
        if layer.name != Self.sourceName { show(frames, on: layer, name: Self.sourceName) }
        guard exact else { return }
        layer.name = wanted
        Self.scaleQueue.async { [self] in
            // Quadro repetido (mesma IOSurface) é redimensionado uma vez só e reaproveitado.
            var done: [ObjectIdentifier: IOSurface] = [:]
            let scaled = frames.compactMap { frame -> IOSurface? in
                if let ready = done[ObjectIdentifier(frame)] { return ready }
                let out = Self.resample(frame, width: width, height: height, fit: fit)
                done[ObjectIdentifier(frame)] = out
                return out
            }
            DispatchQueue.main.async { [self] in
                // Descarta se o ajuste mudou ou o layer saiu da tela enquanto gerava.
                guard scaled.count == frames.count, layer.name == wanted, layer.superlayer != nil else { return }
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                show(scaled, on: layer, name: wanted)
                CATransaction.commit()
            }
        }
    }

    /// Redimensiona com Lanczos (vImage) para uma superfície do tamanho da tela, aplicando o modo de ajuste.
    private static func resample(_ src: IOSurface, width: Int, height: Int, fit: FitMode) -> IOSurface? {
        guard let dst = makeSurface(width, height) else { return nil }
        src.lock(options: .readOnly, seed: nil)
        dst.lock(options: [], seed: nil)
        defer {
            dst.unlock(options: [], seed: nil)
            src.unlock(options: .readOnly, seed: nil)
        }
        var full = vImage_Buffer(data: dst.baseAddress, height: vImagePixelCount(height),
                                 width: vImagePixelCount(width), rowBytes: dst.bytesPerRow)
        var black: [UInt8] = [0, 0, 0, 255] // BGRA opaco: barras pretas no modo "Ajustar"
        vImageBufferFill_ARGB8888(&full, &black, vImage_Flags(kvImageNoFlags))

        let sw = Double(src.width), sh = Double(src.height), W = Double(width), H = Double(height)
        var srcRect = CGRect(x: 0, y: 0, width: sw, height: sh)
        var dstRect = CGRect(x: 0, y: 0, width: W, height: H)
        switch fit {
        case .fill: // recorta o centro da origem
            let s = max(W / sw, H / sh)
            srcRect = CGRect(x: (sw - W / s) / 2, y: (sh - H / s) / 2, width: W / s, height: H / s)
        case .fit: // encaixa no centro do destino
            let s = min(W / sw, H / sh)
            dstRect = CGRect(x: (W - sw * s) / 2, y: (H - sh * s) / 2, width: sw * s, height: sh * s)
        case .stretch, .center:
            break
        }

        func view(_ surface: IOSurface, _ r: CGRect) -> vImage_Buffer {
            let r = r.integral.intersection(CGRect(x: 0, y: 0, width: surface.width, height: surface.height))
            return vImage_Buffer(data: surface.baseAddress + Int(r.minY) * surface.bytesPerRow + Int(r.minX) * 4,
                                 height: vImagePixelCount(r.height), width: vImagePixelCount(r.width),
                                 rowBytes: surface.bytesPerRow)
        }
        var s = view(src, srcRect), d = view(dst, dstRect)
        return vImageScale_ARGB8888(&s, &d, nil, vImage_Flags(kvImageHighQualityResampling)) == kvImageNoError ? dst : nil
    }

    func setRate(_ rate: Double, layer: CALayer) {
        // Reancora o tempo local no instante atual para a velocidade mudar sem saltar de frame.
        let now = CACurrentMediaTime()
        let local = layer.convertTime(now, from: nil)
        let parent = layer.superlayer?.convertTime(now, from: nil) ?? now
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.beginTime = parent
        layer.timeOffset = local
        layer.speed = Float(rate)
        CATransaction.commit()
    }

    func sync(_ layer: CALayer) {
        // Tempo do layer = tempo global: a animação cai na mesma fase dos outros monitores.
        // Um fade curto disfarça o salto de frame.
        CATransaction.begin()
        let fade = CATransition()
        fade.type = .fade
        fade.duration = 0.35
        layer.add(fade, forKey: "resync")
        layer.speed = 1
        layer.timeOffset = 0
        layer.beginTime = 0
        CATransaction.commit()
    }

    func whenReady(_ layer: CALayer, _ done: @escaping () -> Void) { done() } // frames já decodificados

    func teardown(_ layer: CALayer) { layer.removeAllAnimations() }
}

enum LoadError: LocalizedError {
    case invalid
    case missing(String) // para quais monitores

    var errorDescription: String? {
        switch self {
        case .invalid: return L("O arquivo está corrompido ou não é uma imagem animada/vídeo suportado.")
        case .missing(let screens): return String(format: L("O arquivo salvo para %@ foi movido ou apagado. Escolha outro no menu."), screens)
        }
    }
}
