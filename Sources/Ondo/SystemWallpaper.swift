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
            NSLog("Ondo: não deu para restaurar o fundo original: %@", error.localizedDescription)
        }
        Preferences.setOriginalWallpaper(nil, screen: uuid)
        removeStills(screen: uuid, keeping: nil)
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
        let hash = SHA256.hash(data: Data("\(source.path)|\(date)".utf8)).prefix(6).map { String(format: "%02x", $0) }.joined()
        return folder.appendingPathComponent("still-\(uuid)-\(hash).png")
    }

    private static func set(_ png: URL, uuid: String, fit: FitMode, nudge: Bool = true) {
        guard let screen = screen(uuid) else { return }
        do {
            try NSWorkspace.shared.setDesktopImageURL(png, for: screen, options: options(fit))
            removeStills(screen: uuid, keeping: png)
        } catch {
            return NSLog("Ondo: não deu para definir o fundo do sistema: %@", error.localizedDescription)
        }
        guard nudge else { return }
        // ponytail: o macOS às vezes não recalcula a cor da barra de menus depois da troca (só no Mission Control).
        // Reaplicar uma cópia com outro nome 15 s depois, quando ele já terminou a troca anterior, força o recálculo.
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) {
            guard Preferences.stillAsSystemWallpaper, pending[uuid] == nil, let s = Self.screen(uuid),
                  NSWorkspace.shared.desktopImageURL(for: s) == png else { return } // trocou ou restaurou nesse meio-tempo
            let twin = png.deletingPathExtension().appendingPathExtension("r.png")
            try? FileManager.default.removeItem(at: twin)
            guard (try? FileManager.default.copyItem(at: png, to: twin)) != nil else { return }
            set(twin, uuid: uuid, fit: fit, nudge: false)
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

    private static func removeStills(screen uuid: String, keeping: URL?) {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for f in files where f.lastPathComponent.hasPrefix("still-\(uuid)-") && f.lastPathComponent != keeping?.lastPathComponent {
            try? FileManager.default.removeItem(at: f)
        }
    }

    private nonisolated static func still(of url: URL) async -> CGImage? {
        if url.isVideo {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            return try? await generator.image(at: .zero).image
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private nonisolated static func write(_ image: CGImage, to url: URL) -> Bool {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest)
    }
}
