import AVFoundation
import CryptoKit

/// Cópias mais leves geradas uma vez e guardadas em ~/Library/Caches/<bundle>/:
/// - `transcoded/`: GIF grande convertido em vídeo (GIFTranscoder, opção "Otimizar GIFs grandes");
/// - `optimized/`: vídeo reduzido ao tamanho da tela e/ou ao fps escolhido (VideoOptimizer).
enum MediaCache {
    private static let maxAge: TimeInterval = 30 * 24 * 3600
    private static let root = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent(Bundle.main.bundleIdentifier ?? "app.ondo.Ondo", isDirectory: true)
    private static let subfolders = ["transcoded", "optimized"]

    static func folder(_ name: String) -> URL { root.appendingPathComponent(name, isDirectory: true) }

    /// Nome estável para (arquivo de origem + data de modificação + parâmetros da cópia).
    static func name(for source: URL, _ parameters: String) -> String {
        let date = (try? source.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?
            .timeIntervalSince1970 ?? 0
        let key = "\(source.path)|\(date)|\(parameters)" // i18n-ignore
        return SHA256.hash(data: Data(key.utf8)).prefix(10).map { String(format: "%02x", $0) }.joined() + ".mov" // i18n-ignore
    }

    /// A cópia, se existir. Marca como usada agora (para a limpeza de 30 dias).
    static func touch(_ url: URL) -> URL? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
        return url
    }

    /// `.partial.mov` ao lado do destino: as conversões gravam nele e renomeiam no fim.
    static func partial(for dest: URL) -> URL { dest.deletingPathExtension().appendingPathExtension("partial.mov") }

    static func finish(_ partial: URL, as dest: URL) throws {
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.moveItem(at: partial, to: dest)
    }

    static func size() -> Int64 {
        files().reduce(0) { total, url in
            total + Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
    }

    /// Apaga tudo. O que está tocando continua (o arquivo aberto segue válido) e é gerado de novo no próximo uso.
    static func clear() {
        for url in files() where !url.lastPathComponent.hasSuffix(".partial.mov") { // conversão em andamento fica
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Na abertura: apaga conversões interrompidas e cópias sem uso há 30 dias.
    static func prune() {
        let limit = Date().addingTimeInterval(-maxAge)
        for url in files() {
            let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            if url.lastPathComponent.hasSuffix(".partial.mov") || date < limit { try? FileManager.default.removeItem(at: url) }
        }
    }

    private static func files() -> [URL] {
        subfolders.flatMap { name in
            (try? FileManager.default.contentsOfDirectory(at: folder(name),
                                                          includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey])) ?? []
        }
    }
}

/// Opções que decidem se um arquivo ganha uma cópia mais leve. Capturadas na main e usadas em segundo plano.
struct LighterCopySettings: Equatable, Sendable {
    var optimizeGIFs: Bool
    var videoFPS: Double? // nil = fps original
    var limitVideoToScreen: Bool
    var maxPixel: CGFloat // maior lado entre as telas, em pixels
    var screenPixels: CGSize // maior largura e maior altura entre as telas, em pixels
}

/// Uma cópia mais leve de um arquivo: onde fica e como gerar.
struct LighterCopy: Sendable {
    enum Kind: Sendable {
        case gif(maxPixel: CGFloat)
        case video(VideoOptimizer.Target)
    }

    let source: URL
    let dest: URL
    let kind: Kind

    /// Cópia que vale a pena para `url` com essas opções, ou nil (o original já é o mais leve que dá).
    static func plan(for url: URL, settings: LighterCopySettings) async -> LighterCopy? {
        if url.isVideo {
            guard let target = await VideoOptimizer.target(for: url, settings: settings) else { return nil }
            return LighterCopy(source: url, dest: VideoOptimizer.cacheURL(for: url, target: target), kind: .video(target))
        }
        guard settings.optimizeGIFs, GIFTranscoder.worthTranscoding(url, maxPixel: settings.maxPixel) else { return nil }
        return LighterCopy(source: url, dest: GIFTranscoder.cacheURL(for: url, maxPixel: settings.maxPixel),
                           kind: .gif(maxPixel: settings.maxPixel))
    }

    /// Já gerada antes (e marcada como usada agora)?
    var cached: URL? { MediaCache.touch(dest) }

    func make() async throws {
        switch kind {
        case .gif(let maxPixel): try await GIFTranscoder.transcode(source, to: dest, maxPixel: maxPixel)
        case .video(let target): try await VideoOptimizer.optimize(source, target: target, to: dest)
        }
    }

    var summary: String {
        switch kind {
        case .gif: return "convertido em vídeo" // i18n-ignore (só vai para o log)
        case .video(let t): return "otimizado para \(Int(t.size.width))x\(Int(t.size.height)) \(t.fpsLabel)" // i18n-ignore
        }
    }
}
