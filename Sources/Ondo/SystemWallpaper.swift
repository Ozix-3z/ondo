import AppKit
import AVFoundation
import CryptoKit
import ImageIO
import UniformTypeIdentifiers

/// Põe um quadro parado do wallpaper animado como fundo do sistema, para a tela de bloqueio,
/// o Mission Control e o desktop com o app fechado combinarem. Guarda o fundo original para restaurar.
/// Opcional (menu "Tela de bloqueio"). Limites do macOS: `setDesktopImageURL` só muda o Space atual de cada
/// monitor, e o degradê da barra de menus é re-amostrado com atraso; trocas seguidas são agrupadas e ignoradas
/// pelo sistema, por isso as trocas aqui esperam a escolha assentar e saem uma de cada vez.
@MainActor
enum SystemWallpaper {
    /// O teste automático (scripts/smoke.sh) não pode mexer no fundo do usuário.
    private static let enabled = ProcessInfo.processInfo.environment["ONDO_SMOKE"] == nil

    private static let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Ondo", isDirectory: true)

    static func apply(_ source: URL, screen uuid: String, fit: FitMode) {
        guard enabled, Preferences.stillAsSystemWallpaper, let screen = screen(uuid) else { return }
        saveOriginalIfNeeded(screen)
        let png = stillURL(for: source, screen: uuid)
        if FileManager.default.fileExists(atPath: png.path) { return schedule(png, uuid: uuid, fit: fit) }
        Task.detached(priority: .utility) {
            guard let image = await still(of: source), write(image, to: png) else { return }
            await schedule(png, uuid: uuid, fit: fit)
        }
    }

    // MARK: - Trocas agrupadas

    private static var pending: [String: (png: URL, fit: FitMode)] = [:]
    private static var debounce: Timer?

    /// Espera 2 s sem novas trocas (você pode estar passando pelos Recentes) antes de mexer no fundo.
    private static func schedule(_ png: URL, uuid: String, fit: FitMode) {
        pending[uuid] = (png, fit)
        debounce?.invalidate()
        debounce = Timer.scheduledTimer(withTimeInterval: 2, repeats: false) { _ in
            MainActor.assumeIsolated { flush(staggered: true) }
        }
    }

    /// Aplica o que estiver pendente. Escalonado: um monitor por segundo, para o macOS não descartar.
    /// Sem escalonar: na hora de bloquear, dormir, desligar ou sair.
    static func flush(staggered: Bool = false) {
        debounce?.invalidate()
        debounce = nil
        let items = pending
        pending.removeAll()
        for (i, item) in items.sorted(by: { $0.key < $1.key }).enumerated() {
            guard staggered, i > 0 else { set(item.value.png, uuid: item.key, fit: item.value.fit); continue }
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i)) { set(item.value.png, uuid: item.key, fit: item.value.fit) }
        }
    }

    /// Volta ao fundo que o monitor tinha antes do Ondo e apaga os quadros gerados.
    static func restoreOriginal(screen uuid: String) {
        pending[uuid] = nil // troca agendada não pode voltar depois de restaurar
        guard enabled, let original = Preferences.originalWallpaper(screen: uuid), let screen = screen(uuid) else { return }
        do {
            try NSWorkspace.shared.setDesktopImageURL(original.url, for: screen, options: [
                .imageScaling: original.scaling, .allowClipping: original.clipping,
            ])
        } catch {
            ondoLog("não deu para restaurar o fundo original: %@", error.localizedDescription)
        }
        Preferences.setOriginalWallpaper(nil, screen: uuid)
        current[uuid] = nil
        // Os quadros não são apagados aqui: outros Spaces podem ainda apontar para eles, e sem o arquivo o macOS
        // mostraria o fundo padrão (inclusive na tela de bloqueio). pruneStills() limpa os antigos.
    }

    /// Devolve o fundo original de todos os monitores que o Ondo alterou.
    static func restoreAll() {
        for screen in NSScreen.screens { restoreOriginal(screen: screen.uuid) }
    }

    // MARK: - Internos

    private static func screen(_ uuid: String) -> NSScreen? { NSScreen.screens.first { $0.uuid == uuid } }

    private static func saveOriginalIfNeeded(_ screen: NSScreen) {
        let uuid = screen.uuid
        guard Preferences.originalWallpaper(screen: uuid) == nil,
              let current = NSWorkspace.shared.desktopImageURL(for: screen),
              !current.path.hasPrefix(folder.path) // já é um quadro nosso: o original se perdeu, não sobrescreve
        else { return }
        let options = NSWorkspace.shared.desktopImageOptions(for: screen) ?? [:]
        Preferences.setOriginalWallpaper(.init(
            url: current,
            scaling: (options[.imageScaling] as? NSNumber)?.intValue ?? Int(NSImageScaling.scaleProportionallyUpOrDown.rawValue),
            clipping: (options[.allowClipping] as? NSNumber)?.boolValue ?? true), screen: uuid)
    }

    /// Nome muda quando o arquivo muda (caminho + data), para o macOS não reaproveitar o cache.
    private static func stillURL(for source: URL, screen uuid: String) -> URL {
        let date = (try? source.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?
            .timeIntervalSince1970 ?? 0
        let hash = SHA256.hash(data: Data("\(source.path)|\(date)".utf8)).prefix(6).map { String(format: "%02x", $0) }.joined() // i18n-ignore
        return folder.appendingPathComponent("still-\(uuid)-\(hash).png")
    }

    /// Quadro atual de cada monitor (uuid), para ensureCurrent() conferir o Space em que você está.
    private static var current: [String: (png: URL, fit: FitMode)] = [:]

    private static func set(_ png: URL, uuid: String, fit: FitMode) {
        guard let screen = screen(uuid) else { return }
        do {
            try NSWorkspace.shared.setDesktopImageURL(png, for: screen, options: options(fit))
            current[uuid] = (png, fit)
        } catch {
            ondoLog("não deu para definir o fundo do sistema: %@", error.localizedDescription)
        }
    }

    private static func options(_ fit: FitMode) -> [NSWorkspace.DesktopImageOptionKey: Any] {
        switch fit {
        case .fill: return [.imageScaling: NSImageScaling.scaleProportionallyUpOrDown.rawValue, .allowClipping: true]
        case .fit: return [.imageScaling: NSImageScaling.scaleProportionallyUpOrDown.rawValue, .allowClipping: false,
                           .fillColor: NSColor.black]
        case .stretch: return [.imageScaling: NSImageScaling.scaleAxesIndependently.rawValue, .allowClipping: true]
        case .center: return [.imageScaling: NSImageScaling.scaleNone.rawValue, .allowClipping: false,
                              .fillColor: NSColor.black]
        }
    }

    /// `setDesktopImageURL` só muda o Space atual. Ao trocar de Space, acordar ou desbloquear, confere se o Space em
    /// que você está tem o quadro atual; se não tiver (Space novo, ou o macOS trocou), aplica de novo. Assim a tela de
    /// bloqueio, que segue o Space atual, mostra o quadro do Ondo e não o fundo padrão.
    static func ensureCurrent() {
        guard enabled, Preferences.stillAsSystemWallpaper else { return }
        for (uuid, item) in current {
            guard let screen = screen(uuid), FileManager.default.fileExists(atPath: item.png.path) else { continue }
            let shown = NSWorkspace.shared.desktopImageURL(for: screen)?.standardizedFileURL.path
            guard shown != item.png.standardizedFileURL.path else { continue }
            ondoLog("fundo do sistema: Space atual de %@ sem o quadro do Ondo; aplicando de novo", screen.localizedName)
            set(item.png, uuid: uuid, fit: item.fit)
        }
    }

    /// No launch: apaga quadros com mais de 7 dias que não são o atual de nenhum monitor. Antes eram apagados na hora
    /// de cada troca, e Spaces que ainda apontavam para eles caíam no fundo padrão do macOS.
    static func pruneStills() {
        let inUse = Set(NSScreen.screens.compactMap { NSWorkspace.shared.desktopImageURL(for: $0)?.standardizedFileURL.path })
        let limit = Date().addingTimeInterval(-7 * 24 * 3600)
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for f in files where f.lastPathComponent.hasPrefix("still-") && !inUse.contains(f.standardizedFileURL.path) {
            let date = (try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            if date < limit { try? FileManager.default.removeItem(at: f) }
        }
    }

    // i18n:off — diagnóstico, sempre em português.
    /// Para o "Copiar diagnóstico": o fundo do sistema agora, se é quadro do Ondo e se o arquivo existe.
    static func describe(screen uuid: String) -> String {
        guard let screen = screen(uuid) else { return "-" }
        guard let url = NSWorkspace.shared.desktopImageURL(for: screen) else { return "fundo do sistema: nenhum" }
        let ours = url.path.hasPrefix(folder.path)
        let exists = FileManager.default.fileExists(atPath: url.path)
        let original = Preferences.originalWallpaper(screen: uuid)?.url.lastPathComponent ?? "-"
        return "fundo do sistema: \(url.lastPathComponent) (\(ours ? "quadro do Ondo" : "não é do Ondo"), "
            + "\(exists ? "arquivo existe" : "ARQUIVO SUMIU")), original guardado: \(original)"
    }
    // i18n:on

    private nonisolated static func still(of url: URL) async -> CGImage? {
        if url.isVideo {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            return try? await generator.image(at: .zero).image
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    /// Grava o quadro como está. Sem escurecer o topo: isso evitava a barra de menus presa no modo claro, mas deixava
    /// uma faixa preta na tela de bloqueio que piscava ao desbloquear. A barra presa é limite do macOS (só recalcula
    /// no Mission Control) e não tem como forçar de forma limpa.
    private nonisolated static func write(_ image: CGImage, to url: URL) -> Bool {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest)
    }
}
