import AVFoundation
import CryptoKit

/// Cópias mais leves geradas uma vez e guardadas em ~/Library/Caches/<bundle>/:
/// - `optimized/`: vídeo reduzido ao tamanho da tela e/ou ao fps escolhido (VideoOptimizer).
enum MediaCache {
    private static let maxAge: TimeInterval = 30 * 24 * 3600
    private static let root = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent(Bundle.main.bundleIdentifier ?? "app.ondo.Ondo", isDirectory: true)
    private static let subfolders = ["optimized"]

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
        // A conversão de GIF em vídeo (até a 1.6) foi removida: apaga as cópias que ela deixou.
        try? FileManager.default.removeItem(at: folder("transcoded"))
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
    var videoFPS: Double? // nil = fps original
    var limitVideoToScreen: Bool
    var maxPixel: CGFloat // maior lado entre as telas, em pixels
    var screenPixels: CGSize // maior largura e maior altura entre as telas, em pixels
}

/// Uma cópia mais leve de um arquivo: onde fica e como gerar.
struct LighterCopy: Sendable {
    let source: URL
    let dest: URL
    let target: VideoOptimizer.Target

    /// Cópia que vale a pena para `url` com essas opções, ou nil (o original já é o mais leve que dá).
    static func plan(for url: URL, settings: LighterCopySettings) async -> LighterCopy? {
        guard url.isVideo, let target = await VideoOptimizer.target(for: url, settings: settings) else { return nil }
        return LighterCopy(source: url, dest: VideoOptimizer.cacheURL(for: url, target: target), target: target)
    }

    /// Já gerada antes (e marcada como usada agora)?
    var cached: URL? { MediaCache.touch(dest) }

    func make() async throws {
        try await VideoOptimizer.optimize(source, target: target, to: dest)
    }

    var summary: String {
        "otimizado para \(Int(target.size.width))x\(Int(target.size.height)) \(target.fpsLabel)" // i18n-ignore
    }
}
