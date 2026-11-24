import AVFoundation
import QuartzCore

enum FitMode: String, CaseIterable {
    case fill, fit, stretch, center

    var title: String {
        switch self {
        case .fill: return L("Preencher")
        case .fit: return L("Ajustar")
        case .stretch: return L("Esticar")
        case .center: return L("Centralizar")
        }
    }

    var detail: String {
        switch self {
        case .fill: return L("Cobre a tela toda e corta o que sobra nas bordas.")
        case .fit: return L("Mostra o arquivo inteiro, com faixas pretas onde faltar.")
        case .stretch: return L("Cobre a tela toda, deformando a proporção do arquivo.")
        case .center: return L("Tamanho original, no meio da tela, sem redimensionar.")
        }
    }

    var contentsGravity: CALayerContentsGravity {
        switch self {
        case .fill: return .resizeAspectFill
        case .fit: return .resizeAspect
        case .stretch: return .resize
        case .center: return .center
        }
    }

    /// AVPlayerLayer não tem "center": o VideoRenderer dimensiona o layer no tamanho nativo e usa .resizeAspect.
    var videoGravity: AVLayerVideoGravity {
        switch self {
        case .fill: return .resizeAspectFill
        case .fit, .center: return .resizeAspect
        case .stretch: return .resize
        }
    }
}

enum FocusPause: String, CaseIterable {
    case off, screen, all

    var title: String {
        switch self {
        case .off: return L("Não pausar")
        case .screen: return L("Só nos monitores do app")
        case .all: return L("Em todos os monitores")
        }
    }

    var detail: String {
        switch self {
        case .off: return L("O wallpaper continua tocando com qualquer app em foco.")
        case .screen: return L("Pausa só os monitores onde o app em foco tem janela. Janelas minimizadas no Stage Manager não contam.")
        case .all: return L("Pausa todos os monitores quando o app em foco tem janela em qualquer um deles.")
        }
    }
}

/// Quadros por segundo da cópia otimizada dos vídeos (VideoOptimizer).
enum VideoFrameRate: String, CaseIterable {
    case fps15, fps24, fps30, original

    var title: String {
        switch self {
        case .fps15: return "15"
        case .fps24: return "24"
        case .fps30: return "30"
        case .original: return L("Original")
        }
    }

    var value: Double? {
        switch self {
        case .fps15: return 15
        case .fps24: return 24
        case .fps30: return 30
        case .original: return nil
        }
    }

    var detail: String {
        switch self {
        case .fps15: return L("O mínimo de CPU e bateria. Bom para animações lentas, como arte ASCII.")
        case .fps24: return L("Menos CPU e bateria, com movimento com cara de cinema.")
        case .fps30: return L("Menos CPU e bateria. Para wallpaper, quase não se nota diferença.")
        case .original: return L("Toca com os quadros do arquivo. Vídeos de 60 fps gastam o dobro.")
        }
    }
}

/// Como a coleção (uma pasta de wallpapers) troca de arquivo.
enum CollectionMode: String, CaseIterable {
    case off, interval, dayParts

    var title: String {
        switch self {
        case .off: return L("Desligada")
        case .interval: return L("A cada intervalo")
        case .dayParts: return L("Ao longo do dia")
        }
    }

    var detail: String {
        switch self {
        case .off: return L("O wallpaper só muda quando você escolhe outro.")
        case .interval: return L("Passa para o próximo arquivo da pasta a cada intervalo, com crossfade.")
        case .dayParts: return L("Divide o dia em partes iguais entre os arquivos, na ordem, a partir da meia-noite. Com 3 arquivos, cada um fica 8 horas.")
        }
    }
}

enum CollectionInterval: Int, CaseIterable {
    case m5 = 5, m15 = 15, m30 = 30, h1 = 60, h3 = 180, d1 = 1440

    var title: String {
        switch self {
        case .m5: return L("5 minutos")
        case .m15: return L("15 minutos")
        case .m30: return L("30 minutos")
        case .h1: return L("1 hora")
        case .h3: return L("3 horas")
        case .d1: return L("1 dia")
        }
    }
}

enum Preferences {
    private static let defaults = UserDefaults.standard
    private enum Key {
        static let bookmark = "fileBookmark" // arquivo padrão (todos os monitores)
        static let screenBookmarks = "screenBookmarks" // [uuid do monitor: bookmark] para quem tem arquivo próprio
        static let recents = "recentFiles" // bookmarks, mais recente primeiro
        static let originalWallpapers = "originalWallpapers" // [uuid: fundo do sistema antes do Ondo]
        static let fitMode = "fitMode"
        static let pauseOnBattery = "pauseOnBattery"
        static let pauseOnVideo = "pauseOnVideo"
        static let pauseOnMusic = "pauseOnMusic"
        static let pauseWhenHot = "pauseWhenHot"
        static let respectReduceMotion = "respectReduceMotion"
        static let pauseOnLowBattery = "pauseOnLowBattery"
        static let userPaused = "userPaused"
        static let focusPause = "focusPause"
        static let syncScreens = "syncScreens"
        static let stillAsSystemWallpaper = "stillAsSystemWallpaper"
        static let optimizeLargeGIFs = "optimizeLargeGIFs"
        static let videoFrameRate = "videoFrameRate"
        static let welcomed = "welcomed"
        static let collectionBookmark = "collectionBookmark"
        static let collectionMode = "collectionMode"
        static let collectionInterval = "collectionInterval"
        static let collectionShuffle = "collectionShuffle"
        static let collectionIndex = "collectionIndex"
        static let collectionLastSwitch = "collectionLastSwitch"
        static let limitVideoToScreen = "limitVideoToScreen"
        static let migrated = "migratedFromLoopWall"
    }

    /// O app se chamava LoopWall (bundle app.loopwall.LoopWall): traz as preferências de lá uma única vez.
    static func migrateFromLoopWall() {
        // Só o app de verdade: a cópia do teste automático (outro bundle ID) não pode herdar nada.
        guard Bundle.main.bundleIdentifier == "app.ondo.Ondo", !defaults.bool(forKey: Key.migrated) else { return }
        defaults.set(true, forKey: Key.migrated)
        guard let old = defaults.persistentDomain(forName: "app.loopwall.LoopWall") else { return } // i18n-ignore
        for (key, value) in old where defaults.object(forKey: key) == nil { defaults.set(value, forKey: key) }
    }

    static var fitMode: FitMode {
        get { defaults.string(forKey: Key.fitMode).flatMap(FitMode.init) ?? .fill }
        set { defaults.set(newValue.rawValue, forKey: Key.fitMode) }
    }

    static var pauseOnBattery: Bool {
        get { defaults.bool(forKey: Key.pauseOnBattery) }
        set { defaults.set(newValue, forKey: Key.pauseOnBattery) }
    }

    /// Pausa os monitores onde um app tocando vídeo tem janela. Ligado por padrão.
    static var pauseOnVideo: Bool {
        get { defaults.object(forKey: Key.pauseOnVideo) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.pauseOnVideo) }
    }

    /// Pausa todos os monitores enquanto algum app toca som sem vídeo (música, podcast).
    static var pauseOnMusic: Bool {
        get { defaults.bool(forKey: Key.pauseOnMusic) }
        set { defaults.set(newValue, forKey: Key.pauseOnMusic) }
    }

    /// Pausa quando o Mac esquenta (estado térmico sério). Ligado por padrão.
    static var pauseWhenHot: Bool {
        get { defaults.object(forKey: Key.pauseWhenHot) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.pauseWhenHot) }
    }

    /// Pausa fora da tomada com a bateria abaixo de `lowBatteryLevel`.
    static var pauseOnLowBattery: Bool {
        get { defaults.bool(forKey: Key.pauseOnLowBattery) }
        set { defaults.set(newValue, forKey: Key.pauseOnLowBattery) }
    }

    static let lowBatteryLevel = 20

    /// Pausa com "Reduzir movimento" ligado nos Ajustes de Acessibilidade. Ligado por padrão.
    static var respectReduceMotion: Bool {
        get { defaults.object(forKey: Key.respectReduceMotion) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.respectReduceMotion) }
    }

    static var focusPause: FocusPause {
        get { defaults.string(forKey: Key.focusPause).flatMap(FocusPause.init) ?? .screen }
        set { defaults.set(newValue.rawValue, forKey: Key.focusPause) }
    }

    static var syncScreens: Bool {
        get { defaults.object(forKey: Key.syncScreens) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.syncScreens) }
    }

    /// Desligado por padrão: o macOS pinta o degradê da barra de menus a partir do fundo do sistema e só
    /// recalcula ao trocar de Space, então trocar o fundo a cada arquivo deixa a faixa do topo desatualizada.
    static var stillAsSystemWallpaper: Bool {
        get { defaults.bool(forKey: Key.stillAsSystemWallpaper) }
        set { defaults.set(newValue, forKey: Key.stillAsSystemWallpaper) }
    }

    /// GIF grande vira vídeo HEVC em cache (ver GIFTranscoder). Desligado por padrão: economiza memória, mas o vídeo
    /// custa CPU contínua (~7% somando o VTDecoderXPCService, num MacBook Pro), contra ~0,1% do GIF tocando como GIF.
    static var optimizeLargeGIFs: Bool {
        get { defaults.bool(forKey: Key.optimizeLargeGIFs) }
        set { defaults.set(newValue, forKey: Key.optimizeLargeGIFs) }
    }

    static var videoFrameRate: VideoFrameRate {
        get { defaults.string(forKey: Key.videoFrameRate).flatMap(VideoFrameRate.init) ?? .fps30 }
        set { defaults.set(newValue.rawValue, forKey: Key.videoFrameRate) }
    }

    /// Vídeo maior que a tela ganha uma cópia no tamanho da tela (VideoOptimizer). Ligado por padrão.
    static var limitVideoToScreen: Bool {
        get { defaults.object(forKey: Key.limitVideoToScreen) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.limitVideoToScreen) }
    }

    /// Já viu (ou não precisa ver) as boas-vindas.
    static var welcomed: Bool {
        get { defaults.bool(forKey: Key.welcomed) }
        set { defaults.set(newValue, forKey: Key.welcomed) }
    }

    // MARK: - Coleção

    static var collectionFolderBookmark: Data? {
        get { defaults.data(forKey: Key.collectionBookmark) }
        set { defaults.set(newValue, forKey: Key.collectionBookmark) }
    }

    static var collectionMode: CollectionMode {
        get { defaults.string(forKey: Key.collectionMode).flatMap(CollectionMode.init) ?? .off }
        set { defaults.set(newValue.rawValue, forKey: Key.collectionMode) }
    }

    static var collectionInterval: CollectionInterval {
        get { CollectionInterval(rawValue: defaults.integer(forKey: Key.collectionInterval)) ?? .m30 }
        set { defaults.set(newValue.rawValue, forKey: Key.collectionInterval) }
    }

    static var collectionShuffle: Bool {
        get { defaults.bool(forKey: Key.collectionShuffle) }
        set { defaults.set(newValue, forKey: Key.collectionShuffle) }
    }

    /// Posição atual na lista (modo intervalo), para continuar de onde parou depois de reabrir.
    static var collectionIndex: Int {
        get { defaults.integer(forKey: Key.collectionIndex) }
        set { defaults.set(newValue, forKey: Key.collectionIndex) }
    }

    static var collectionLastSwitch: Date? {
        get { defaults.object(forKey: Key.collectionLastSwitch) as? Date }
        set { defaults.set(newValue, forKey: Key.collectionLastSwitch) }
    }

    static var userPaused: Bool {
        get { defaults.bool(forKey: Key.userPaused) }
        set { defaults.set(newValue, forKey: Key.userPaused) }
    }

    // MARK: - Arquivos (nil = padrão; uuid = monitor específico)

    private static var screenBookmarks: [String: Data] {
        get { defaults.dictionary(forKey: Key.screenBookmarks) as? [String: Data] ?? [:] }
        set { defaults.set(newValue, forKey: Key.screenBookmarks) }
    }

    /// Monitores (uuid) que têm arquivo próprio salvo.
    static var screensWithOwnFile: [String] { Array(screenBookmarks.keys) }

    /// App sem sandbox: o bookmark com escopo funciona, mas se falhar caímos no bookmark comum.
    static func bookmark(_ url: URL) -> Data? {
        (try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil))
            ?? (try? url.bookmarkData())
    }

    static func resolve(_ data: Data, stale: inout Bool) throws -> URL {
        try (try? URL(resolvingBookmarkData: data, options: .withSecurityScope, bookmarkDataIsStale: &stale))
            ?? URL(resolvingBookmarkData: data, bookmarkDataIsStale: &stale)
    }

    static func saveFile(_ url: URL, screen: String? = nil) {
        guard let data = bookmark(url) else { return }
        if let screen { screenBookmarks[screen] = data } else { defaults.set(data, forKey: Key.bookmark) }
    }

    static func clearFile(screen: String? = nil) {
        if let screen { screenBookmarks[screen] = nil } else { defaults.removeObject(forKey: Key.bookmark) }
    }

    static func clearAllScreenFiles() {
        defaults.removeObject(forKey: Key.screenBookmarks)
    }

    /// URL salva, nil se não houver nenhuma; lança erro se o arquivo sumiu.
    /// Quem chama deve fazer start/stopAccessingSecurityScopedResource.
    static func savedFile(screen: String? = nil) throws -> URL? {
        guard let data = screen.map({ screenBookmarks[$0] }) ?? defaults.data(forKey: Key.bookmark) else { return nil }
        var stale = false
        let url = try resolve(data, stale: &stale)
        if stale { saveFile(url, screen: screen) }
        return url
    }

    // MARK: - Recentes

    private static let maxRecents = 8

    private static var recentBookmarks: [Data] {
        get { defaults.array(forKey: Key.recents) as? [Data] ?? [] }
        set { defaults.set(newValue, forKey: Key.recents) }
    }

    /// Põe (ou move) o arquivo no topo dos recentes.
    static func addRecent(_ url: URL) {
        guard let data = bookmark(url) else { return }
        var stale = false
        let others = recentBookmarks.filter { (try? resolve($0, stale: &stale))?.standardizedFileURL != url.standardizedFileURL }
        recentBookmarks = Array(([data] + others).prefix(maxRecents))
    }

    /// Recentes que ainda existem (apagados, movidos para o Lixo ou em disco desconectado somem da lista).
    static func recentFiles() -> [URL] {
        var stale = false
        var urls: [URL] = []
        var kept: [Data] = []
        for data in recentBookmarks {
            guard let url = try? resolve(data, stale: &stale).standardizedFileURL,
                  FileManager.default.fileExists(atPath: url.path), !url.path.contains("/.Trash/") else { continue } // i18n-ignore
            urls.append(url)
            kept.append(data)
        }
        if kept.count != recentBookmarks.count { recentBookmarks = kept }
        return urls
    }

    static func clearRecents() {
        defaults.removeObject(forKey: Key.recents)
    }

    // MARK: - Fundo original do sistema

    struct OriginalWallpaper {
        let url: URL
        let scaling: Int
        let clipping: Bool
    }

    static func originalWallpaper(screen: String) -> OriginalWallpaper? {
        guard let d = (defaults.dictionary(forKey: Key.originalWallpapers) as? [String: [String: Any]])?[screen],
              let path = d["path"] as? String else { return nil }
        return OriginalWallpaper(url: URL(fileURLWithPath: path), scaling: d["scaling"] as? Int ?? 3,
                                 clipping: d["clipping"] as? Bool ?? true)
    }

    static func setOriginalWallpaper(_ w: OriginalWallpaper?, screen: String) {
        var all = defaults.dictionary(forKey: Key.originalWallpapers) as? [String: [String: Any]] ?? [:]
        all[screen] = w.map { ["path": $0.url.path, "scaling": $0.scaling, "clipping": $0.clipping] }
        defaults.set(all, forKey: Key.originalWallpapers)
    }
}
