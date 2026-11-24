import AVFoundation
import CoreVideo
import CryptoKit
import ImageIO

/// GIF grande (quadros decodificados acima de `threshold`) vira um vídeo HEVC, uma vez, num cache em disco.
/// O GIFRenderer guarda todos os quadros decodificados (até 256 MB por arquivo); o vídeo é decodificado pelo
/// hardware conforme toca e fica em algumas dezenas de MB. A transparência é achatada sobre preto, que já é o
/// fundo do GIFRenderer. Opção "Otimizar GIFs grandes" nas Preferências.
enum GIFTranscoder {
    static let threshold = 64.0 * 1024 * 1024

    private static let maxAge: TimeInterval = 30 * 24 * 3600

    static let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent(Bundle.main.bundleIdentifier ?? "app.ondo.Ondo", isDirectory: true)
        .appendingPathComponent("transcoded", isDirectory: true)

    /// Nome muda quando o arquivo muda (caminho + data) ou a maior tela muda de tamanho.
    static func cacheURL(for source: URL, maxPixel: CGFloat) -> URL {
        let date = (try? source.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?
            .timeIntervalSince1970 ?? 0
        let key = "\(source.path)|\(date)|\(Int(maxPixel))"
        let hash = SHA256.hash(data: Data(key.utf8)).prefix(10).map { String(format: "%02x", $0) }.joined()
        return folder.appendingPathComponent("\(hash).mov")
    }

    /// Vídeo já convertido, se existir. Marca como usado agora (para a limpeza de 30 dias).
    static func cached(for source: URL, maxPixel: CGFloat) -> URL? {
        let url = cacheURL(for: source, maxPixel: maxPixel)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
        return url
    }

    /// Só imagem animada cujos quadros decodificados passariam do limite.
    static func worthTranscoding(_ url: URL, maxPixel: CGFloat) -> Bool {
        (GIFRenderer.decodedBytes(url: url, maxPixelSize: maxPixel) ?? 0) > threshold
    }

    /// Converte `source` em `dest`. Lê e grava um quadro de cada vez (memória constante). Cancelável.
    static func transcode(_ source: URL, to dest: URL, maxPixel: CGFloat) async throws {
        guard let src = CGImageSourceCreateWithURL(source as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(src) > 1, case let (w, h)? = GIFRenderer.pixelSize(src)
        else { throw LoadError.invalid }
        let count = CGImageSourceGetCount(src)
        let side = min(max(w, h), Double(maxPixel))
        let scale = side / max(w, h)
        let width = max(2, Int((w * scale).rounded()) & ~1) // H.264/HEVC pedem dimensões pares
        let height = max(2, Int((h * scale).rounded()) & ~1)

        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let partial = dest.deletingPathExtension().appendingPathExtension("partial.mov")
        try? FileManager.default.removeItem(at: partial)
        let writer = try AVAssetWriter(outputURL: partial, fileType: .mov)

        var settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
            // Generoso: GIF costuma ter bordas duras e poucas cores, que sofrem com bitrate baixo.
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: min(width * height * 6, 40_000_000)],
        ]
        if !writer.canApply(outputSettings: settings, forMediaType: .video) {
            settings[AVVideoCodecKey] = AVVideoCodecType.h264 // Mac sem encoder HEVC
        }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        ])
        guard writer.canAdd(input) else { throw LoadError.invalid }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? LoadError.invalid }
        writer.startSession(atSourceTime: .zero)

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: max(Int(side), 1),
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        func time(_ seconds: Double) -> CMTime { CMTime(value: Int64((seconds * 600).rounded()), timescale: 600) }

        do {
            var t = 0.0
            var last = CMTime.invalid
            for i in 0..<count {
                try Task.checkCancellation()
                let delay = GIFRenderer.delay(src, i)
                defer { t += delay }
                guard let image = CGImageSourceCreateThumbnailAtIndex(src, i, options as CFDictionary) else { continue }
                let pts = time(t)
                guard !last.isValid || pts > last else { continue } // dois quadros no mesmo instante: fica o primeiro
                while !input.isReadyForMoreMediaData {
                    try Task.checkCancellation()
                    try await Task.sleep(nanoseconds: 5_000_000)
                }
                guard let buffer = pixelBuffer(image, pool: adaptor.pixelBufferPool, width: width, height: height),
                      adaptor.append(buffer, withPresentationTime: pts)
                else { throw writer.error ?? LoadError.invalid }
                last = pts
            }
            guard last.isValid else { throw LoadError.invalid }
            input.markAsFinished()
            writer.endSession(atSourceTime: time(t)) // o último quadro dura o delay dele, para o loop fechar certo
            await writer.finishWriting()
            guard writer.status == .completed else { throw writer.error ?? LoadError.invalid }
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.moveItem(at: partial, to: dest)
        } catch {
            if writer.status == .writing { writer.cancelWriting() }
            try? FileManager.default.removeItem(at: partial)
            throw error
        }
    }

    /// Desenha o quadro sobre preto num buffer BGRA do tamanho do vídeo.
    private static func pixelBuffer(_ image: CGImage, pool: CVPixelBufferPool?, width: Int, height: Int) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        if let pool { CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) }
        if buffer == nil {
            CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA,
                                [kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()] as CFDictionary, &buffer)
        }
        guard let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let ctx = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height,
                                  bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return buffer
    }

    // MARK: - Cache

    static func cacheSize() -> Int64 {
        files().reduce(0) { total, url in
            total + Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
    }

    /// Apaga tudo. O que está tocando continua (o arquivo aberto segue válido) e é convertido de novo no próximo uso.
    static func clearCache() {
        for url in files() where !url.lastPathComponent.hasSuffix(".partial.mov") { // conversão em andamento fica
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Na abertura: apaga conversões interrompidas e vídeos sem uso há 30 dias.
    static func prune() {
        let limit = Date().addingTimeInterval(-maxAge)
        for url in files() {
            let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            if url.lastPathComponent.hasSuffix(".partial.mov") || date < limit { try? FileManager.default.removeItem(at: url) }
        }
    }

    private static func files() -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]))
            ?? []
    }
}
