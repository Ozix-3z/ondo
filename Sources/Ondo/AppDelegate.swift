import AppKit
import ServiceManagement
import Sparkle

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controllers: [WallpaperWindowController] = []
    /// Monitores que desligaram (tampa fechada): janela e player guardados, pausados, para voltar na hora.
    private var parked: [String: WallpaperWindowController] = [:]
    private let power = PowerMonitor()
    private let focus = FocusMonitor()
    private var statusMenu: StatusMenu?
    private var settings: SettingsWindowController? // só existe com o painel aberto
    private var welcome: WelcomeWindowController? // só existe com as boas-vindas abertas
    private(set) lazy var collection = CollectionRotator(app: self)
    let usage = UsageMonitor()
    let updater = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)

    /// Arquivos carregados. O mesmo arquivo em vários monitores usa o mesmo renderer
    /// (memória uma vez só e relógio compartilhado para sincronizar).
    private struct Media {
        let renderer: Renderer
        let scopedURL: URL? // acesso security-scoped aberto, fechado quando o arquivo sai de uso
        var transcoded = false // tocando a cópia mais leve (LighterCopy), não o arquivo original
    }
    private var media: [URL: Media] = [:]
    private var transcoding: [URL: Task<Void, Never>] = [:]
    private var transcodeSkipped: Set<URL> = [] // pequeno demais ou falhou: não tenta de novo nesta sessão
    private var loadingURLs: Set<URL> = []
    private var defaultURL: URL? // arquivo de todos os monitores
    private var screenURLs: [String: URL] = [:] // uuid do monitor -> arquivo próprio
    private var pendingChoice: [String: URL] = [:] // destino ("*" ou uuid) -> última escolha ainda carregando
    private var screenSignature = ""
    private var stillURLs: [String: URL] = [:] // uuid -> arquivo cujo quadro já foi para o fundo do sistema

    var userPaused = Preferences.userPaused {
        didSet { Preferences.userPaused = userPaused; updateWatching() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let id = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: { $0 != .current }) {
            ondoLog("já existe outra instância rodando; encerrando esta")
            NSApp.terminate(nil)
            return
        }
        if ProcessInfo.processInfo.environment["ONDO_CHECK_LOGIN"] != nil { return checkLoginItem() }

        statusMenu = StatusMenu(app: self)
        power.onChange = { [weak self] in
            guard let self else { return }
            // Bloqueando/dormindo: a tela de bloqueio já tem que mostrar o arquivo atual, no Space atual.
            // Acordou/desbloqueou: confere de novo (o macOS pode ter trocado o fundo do Space).
            if !self.power.reasons.isEmpty { SystemWallpaper.flush() }
            SystemWallpaper.ensureCurrent()
            self.updateWatching()
        }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(flushSystemWallpaper),
                                                          name: NSWorkspace.willPowerOffNotification, object: nil)
        // O fundo do sistema é por Space: ao entrar num Space, garante o quadro do Ondo nele (tela de bloqueio).
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(spaceChanged),
                                                          name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        power.start()
        usage.start()
        focus.onChange = { [weak self] in self?.updatePlayback() }
        focus.start()
        updateWatching()
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        screensChanged()
        // Opção desligada (inclusive vindo da 1.1, que trocava sempre): devolve o fundo original.
        if !Preferences.stillAsSystemWallpaper { SystemWallpaper.restoreAll() }
        Task.detached(priority: .background) { MediaCache.prune() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { SystemWallpaper.pruneStills() }
        // Fora do applicationDidFinishLaunching, para um eventual alerta não rodar durante o launch.
        DispatchQueue.main.async { [self] in restoreSavedFiles() }
        // ONDO_SETTINGS_TAB=<aba>: abre as Preferências nessa aba (desenvolvimento e scripts/screenshots.sh).
        // ONDO_SETTINGS_TAB=welcome: abre as boas-vindas.
        let tabEnv = ProcessInfo.processInfo.environment["ONDO_SETTINGS_TAB"]
        if tabEnv == "welcome" {
            DispatchQueue.main.async { [self] in showWelcome() }
        } else if let tab = tabEnv.flatMap(SettingsTab.init) {
            DispatchQueue.main.async { [self] in showSettings(tab) }
        }
    }

    @objc private func flushSystemWallpaper() { SystemWallpaper.flush() }

    @objc private func spaceChanged() { SystemWallpaper.ensureCurrent() }

    func applicationWillTerminate(_ notification: Notification) { SystemWallpaper.flush() }

    /// `open -a Ondo arquivo.gif`, arrastar para o ícone do app ou para o ícone na barra de menus.
    func application(_ application: NSApplication, open urls: [URL]) {
        if let url = urls.first { open(url) }
    }

    // MARK: - Arquivos

    private func url(for screen: String) -> URL? { screenURLs[screen] ?? defaultURL }

    /// Arquivo de todos os monitores (o que a coleção troca).
    var defaultFile: URL? { defaultURL }

    /// Escolhe um arquivo para todos os monitores (`screen == nil`) ou só para um.
    /// `fromCollection`: troca da coleção, que não entra nos Recentes nem desliga a coleção.
    func open(_ url: URL, screen: String? = nil, fromCollection: Bool = false) {
        let url = url.standardizedFileURL
        if screen == nil && !fromCollection { collection.stopForManualChoice() }
        let target = screen ?? "*"
        pendingChoice[target] = url
        load(url) { [self] error in
            guard pendingChoice[target] == url else { return refreshScreens() } // escolheram outro enquanto carregava
            pendingChoice[target] = nil
            if let error {
                refreshScreens()
                return showError(String(format: L("Não foi possível abrir \"%@\""), url.lastPathComponent), error)
            }
            if !fromCollection { Preferences.addRecent(url) }
            if let screen {
                screenURLs[screen] = url
                Preferences.saveFile(url, screen: screen)
            } else {
                defaultURL = url
                screenURLs.removeAll()
                Preferences.saveFile(url)
                Preferences.clearAllScreenFiles()
            }
            refreshScreens()
        }
    }

    /// Monitor volta a usar o arquivo de todos.
    func useDefaultFile(screen: String) {
        screenURLs[screen] = nil
        Preferences.clearFile(screen: screen)
        refreshScreens()
    }

    /// Desliga o wallpaper animado (sem sair do app) e devolve o fundo original do sistema.
    func removeWallpaper() {
        collection.stopForManualChoice()
        pendingChoice.removeAll()
        defaultURL = nil
        screenURLs.removeAll()
        Preferences.clearFile()
        Preferences.clearAllScreenFiles()
        for c in controllers { SystemWallpaper.restoreOriginal(screen: c.uuid) }
        refreshScreens()
    }

    private func restoreSavedFiles() {
        var missing: [String] = []
        do { defaultURL = try Preferences.savedFile()?.standardizedFileURL } catch {
            Preferences.clearFile()
            missing.append(L("todos os monitores"))
        }
        for screen in Preferences.screensWithOwnFile {
            do { screenURLs[screen] = try Preferences.savedFile(screen: screen)?.standardizedFileURL } catch {
                Preferences.clearFile(screen: screen)
                missing.append(controllers.first { $0.uuid == screen }?.name ?? L("outro monitor"))
            }
        }
        // Primeira vez com a lista de recentes: começa com o que já está em uso.
        if Preferences.recentFiles().isEmpty {
            for url in [defaultURL].compactMap({ $0 }) + screenURLs.values { Preferences.addRecent(url) }
        }
        refreshScreens()
        collection.start()
        // Primeira abertura de verdade (nada salvo): boas-vindas. Quem já usava não vê.
        if !Preferences.welcomed {
            if defaultURL != nil || !screenURLs.isEmpty || collection.folderURL != nil {
                Preferences.welcomed = true
            } else if ProcessInfo.processInfo.environment["ONDO_SMOKE"] == nil {
                showWelcome()
            }
        }
        if !missing.isEmpty {
            showError(L("Arquivo não encontrado"), LoadError.missing(missing.joined(separator: ", ")))
        }
    }

    /// Carrega (ou reaproveita) o renderer de `url` e chama `done` na main.
    /// Se o arquivo tem cópia mais leve já gerada (LighterCopy), toca a cópia; se ainda não tem, toca o original
    /// e gera a cópia em segundo plano.
    private func load(_ url: URL, done: @escaping (Error?) -> Void) {
        if media[url] != nil { return done(nil) }
        let accessing = url.startAccessingSecurityScopedResource()
        let settings = copySettings
        let maxPixel = settings.maxPixel
        loadingURLs.insert(url)
        statusMenu?.refresh()
        Task {
            defer { statusMenu?.refresh() }
            do {
                let plan = await LighterCopy.plan(for: url, settings: settings)
                var renderer: Renderer?
                if let cached = plan?.cached, let video = try? await VideoRenderer.load(url: cached) { renderer = video }
                let transcoded = renderer != nil
                if renderer == nil {
                    renderer = url.isVideo
                        ? try await VideoRenderer.load(url: url)
                        : try await Task.detached(priority: .userInitiated) { try GIFRenderer(url: url, maxPixelSize: maxPixel) }.value
                }
                if media[url] == nil, let renderer {
                    media[url] = Media(renderer: renderer, scopedURL: accessing ? url : nil, transcoded: transcoded)
                    ondoLog("loaded %@%@", url.path, transcoded ? " (vídeo otimizado)" : "")
                    if let plan, !transcoded { startCopy(plan, settings: settings) }
                } else if accessing {
                    url.stopAccessingSecurityScopedResource() // carregado em paralelo por outro caminho
                }
                loadingURLs.remove(url)
                done(nil)
            } catch {
                if accessing { url.stopAccessingSecurityScopedResource() }
                loadingURLs.remove(url)
                done(error)
            }
        }
    }

    /// Opções atuais que decidem as cópias mais leves.
    private var copySettings: LighterCopySettings {
        let screens = NSScreen.screens
        return LighterCopySettings(
            optimizeGIFs: Preferences.optimizeLargeGIFs,
            videoFPS: Preferences.videoFrameRate.value,
            limitVideoToScreen: Preferences.limitVideoToScreen,
            maxPixel: screens.map { max($0.frame.width, $0.frame.height) * $0.backingScaleFactor }.max() ?? 2560,
            screenPixels: CGSize(width: screens.map { $0.frame.width * $0.backingScaleFactor }.max() ?? 0,
                                 height: screens.map { $0.frame.height * $0.backingScaleFactor }.max() ?? 0))
    }

    /// Gera a cópia em segundo plano; ao terminar, troca o renderer (com o crossfade do show).
    private func startCopy(_ plan: LighterCopy, settings: LighterCopySettings) {
        let url = plan.source
        guard transcoding[url] == nil, !transcodeSkipped.contains(url) else { return }
        transcoding[url] = Task.detached(priority: .utility) { [weak self] in
            let start = Date()
            var ok = false
            do {
                try await plan.make()
                ok = true
                ondoLog("%@ %@ em %.1f s", url.lastPathComponent, plan.summary, Date().timeIntervalSince(start))
            } catch is CancellationError {
                return
            } catch {
                ondoLog("não deu para otimizar %@: %@", url.lastPathComponent, error.localizedDescription)
            }
            if Task.isCancelled { return }
            await self?.copyFinished(url, copy: ok ? plan.dest : nil, settings: settings)
        }
    }

    private func copyFinished(_ url: URL, copy: URL?, settings: LighterCopySettings) {
        transcoding[url] = nil
        guard let copy else { transcodeSkipped.insert(url); return }
        guard media[url]?.transcoded == false, settings == copySettings else { return } // opções mudaram no meio
        Task {
            guard let renderer = try? await VideoRenderer.load(url: copy) else { transcodeSkipped.insert(url); return }
            guard let current = media[url], !current.transcoded, settings == copySettings else { return }
            media[url] = Media(renderer: renderer, scopedURL: current.scopedURL, transcoded: true)
            ondoLog("%@ agora toca a cópia otimizada", url.lastPathComponent)
            refreshScreens()
        }
    }

    /// Uma opção das cópias mudou: descarta as cópias em uso (o refreshScreens recarrega com crossfade,
    /// já com as opções novas) e avalia de novo os arquivos que tocam o original.
    private func copySettingsChanged() {
        for task in transcoding.values { task.cancel() }
        transcoding.removeAll()
        transcodeSkipped.removeAll()
        let settings = copySettings
        for (url, m) in media {
            if m.transcoded {
                m.scopedURL?.stopAccessingSecurityScopedResource()
                media[url] = nil
            } else {
                Task {
                    guard let plan = await LighterCopy.plan(for: url, settings: settings), media[url]?.transcoded == false,
                          settings == copySettings else { return }
                    startCopy(plan, settings: settings)
                }
            }
        }
        refreshScreens()
    }

    func setOptimizeLargeGIFs(_ on: Bool) {
        Preferences.optimizeLargeGIFs = on
        copySettingsChanged()
    }

    func setVideoFrameRate(_ rate: VideoFrameRate) {
        Preferences.videoFrameRate = rate
        copySettingsChanged()
    }

    func setLimitVideoToScreen(_ on: Bool) {
        Preferences.limitVideoToScreen = on
        copySettingsChanged()
    }

    /// Mostra em cada monitor o arquivo dele, carrega o que faltar e libera o que saiu de uso.
    private func refreshScreens() {
        let fit = Preferences.fitMode
        for c in controllers {
            guard let url = url(for: c.uuid) else { c.hide(); stillURLs[c.uuid] = nil; continue }
            if let m = media[url] {
                if c.renderer !== m.renderer {
                    ondoLog("%@ -> %@", c.name, url.lastPathComponent)
                    c.show(m.renderer, fit: fit)
                    // Mesmo arquivo com outro renderer (GIF que virou vídeo): o quadro parado é o mesmo.
                    if stillURLs[c.uuid] != url { SystemWallpaper.apply(url, screen: c.uuid, fit: fit) }
                    stillURLs[c.uuid] = url
                }
            } else if !loadingURLs.contains(url) {
                load(url) { [self] error in
                    if let error {
                        forget(url)
                        showError(String(format: L("Não foi possível abrir \"%@\""), url.lastPathComponent), error)
                    }
                    refreshScreens()
                }
            }
        }
        let inUse = Set((controllers + parked.values).compactMap { url(for: $0.uuid) })
        for (url, m) in media where !inUse.contains(url) {
            m.scopedURL?.stopAccessingSecurityScopedResource()
            media[url] = nil
        }
        for (url, task) in transcoding where !inUse.contains(url) {
            task.cancel()
            transcoding[url] = nil
        }
        updateWatching()
    }

    /// Arquivo salvo que não abre mais: some das preferências para não dar erro em todo launch.
    private func forget(_ url: URL) {
        if defaultURL == url { defaultURL = nil; Preferences.clearFile() }
        for (screen, u) in screenURLs where u == url {
            screenURLs[screen] = nil
            Preferences.clearFile(screen: screen)
        }
    }

    func setFit(_ mode: FitMode) {
        Preferences.fitMode = mode
        for c in controllers where c.hasMedia {
            c.apply(mode)
            if let url = url(for: c.uuid) { SystemWallpaper.apply(url, screen: c.uuid, fit: mode) }
        }
    }

    // MARK: - Informações para o menu

    struct ScreenInfo {
        let uuid: String
        let name: String
        let file: URL?
        let hasOwnFile: Bool
    }

    var screens: [ScreenInfo] {
        controllers.map { ScreenInfo(uuid: $0.uuid, name: $0.name, file: url(for: $0.uuid), hasOwnFile: screenURLs[$0.uuid] != nil) }
    }

    var loadingNames: [String] { loadingURLs.map(\.lastPathComponent).sorted() }

    /// Uma linha se todos os monitores estão no mesmo estado; senão, uma por monitor.
    private(set) var statusLines: [String] = []
    private(set) var allPaused = false

    // MARK: - Janelas e reprodução

    func setStillAsSystemWallpaper(_ on: Bool) {
        Preferences.stillAsSystemWallpaper = on
        guard on else { return SystemWallpaper.restoreAll() }
        for c in controllers {
            if let url = url(for: c.uuid), c.hasMedia { SystemWallpaper.apply(url, screen: c.uuid, fit: Preferences.fitMode) }
        }
    }

    func setSyncScreens(_ on: Bool) {
        Preferences.syncScreens = on
        if on { for c in controllers { c.resync() } }
    }

    func setFocusPause(_ mode: FocusPause) {
        Preferences.focusPause = mode
        updateWatching()
    }

    func setPauseOnVideo(_ on: Bool) {
        Preferences.pauseOnVideo = on
        updateWatching()
    }

    func setPauseOnMusic(_ on: Bool) {
        Preferences.pauseOnMusic = on
        updateWatching()
    }

    func setPauseOnBattery(_ on: Bool) {
        Preferences.pauseOnBattery = on
        updateWatching()
    }

    func setPauseWhenHot(_ on: Bool) {
        Preferences.pauseWhenHot = on
        updateWatching()
    }

    func setRespectReduceMotion(_ on: Bool) {
        Preferences.respectReduceMotion = on
        updateWatching()
    }

    func setPauseOnLowBattery(_ on: Bool) {
        Preferences.pauseOnLowBattery = on
        updateWatching()
    }

    /// Só confere janelas e travas (a cada 2 s) se alguma pausa automática estiver ligada e houver o que pausar:
    /// sem wallpaper, ou com tudo parado por um motivo global (você, tela bloqueada, repouso, bateria), não consulta.
    /// Pausa por foco, vídeo ou música continua consultando, para saber quando voltar.
    private func updateWatching() {
        let wanted = Preferences.focusPause != .off || Preferences.pauseOnVideo || Preferences.pauseOnMusic
        let globallyPaused = userPaused || !power.reasons.isEmpty || optionalPowerReason != nil
        let enabled = wanted && !globallyPaused && controllers.contains { $0.hasMedia }
        if focus.isEnabled != enabled { focus.isEnabled = enabled }
        collection.setPaused(globallyPaused)
        updatePlayback()
    }

    // MARK: - Preferências

    func showWelcome() {
        if welcome == nil {
            let window = WelcomeWindowController(app: self)
            window.onClose = { [weak self] in self?.welcome = nil }
            welcome = window
        }
        welcome?.show()
    }

    func showSettings(_ tab: SettingsTab = .general) {
        if settings == nil {
            let window = SettingsWindowController(app: self)
            window.onClose = { [weak self] in self?.settings = nil }
            settings = window
        }
        settings?.show(tab)
    }

    /// A notificação também chega por coisas que não mudam nada (ex.: Dock); só reconstrói se a
    /// lista de monitores, a posição, o tamanho ou a escala mudou.
    @objc private func screensChanged() {
        let signature = NSScreen.screens.map { "\($0.uuid)|\($0.frame)|\($0.backingScaleFactor)" }.joined(separator: ";") // i18n-ignore
        guard signature != screenSignature else { return }
        screenSignature = signature
        // ONDO_ONLY_SCREEN=<índice>: só para medição (scripts/bench.sh), usa um monitor só.
        let only = ProcessInfo.processInfo.environment["ONDO_ONLY_SCREEN"].flatMap(Int.init)
        let screens = only.flatMap { NSScreen.screens.indices.contains($0) ? [NSScreen.screens[$0]] : nil } ?? NSScreen.screens
        // Monitor que continua ligado mantém a janela (só ajusta posição/escala); recriar faria o wallpaper
        // dele sumir num fade e o vídeo reiniciar toda vez que outro monitor entra ou sai (ex.: tampa do Mac).
        var old = Dictionary(controllers.map { ($0.uuid, $0) }, uniquingKeysWith: { a, _ in a })
        controllers = screens.map { screen in
            if let kept = old.removeValue(forKey: screen.uuid) {
                kept.move(to: screen, fit: Preferences.fitMode)
                return kept
            }
            // Monitor que voltou (tampa aberta): reaproveita a janela e o player guardados, sem carregar nada.
            if let back = parked.removeValue(forKey: screen.uuid) {
                back.unpark(on: screen, fit: Preferences.fitMode)
                return back
            }
            return WallpaperWindowController(screen: screen) { [weak self] in self?.updatePlayback() }
        }
        for (uuid, gone) in old {
            gone.park()
            parked[uuid] = gone
        }
        ondoLog("monitores: %@", screens.map { "\($0.localizedName) \($0.frame)" }.joined(separator: ", "))
        focus.refresh()
        refreshScreens()
    }

    private var lastLog = ""

    /// Cada monitor pausa sozinho: motivos globais, janela coberta, ou app em foco nele (ou em qualquer um, no modo "todos").
    /// Motivos de energia que dependem de opção nas Preferências (bateria, Mac quente, bateria baixa).
    private var optionalPowerReason: String? {
        if Preferences.respectReduceMotion && power.reduceMotion { return L("Reduzir movimento") }
        if Preferences.pauseWhenHot && power.thermalHot { return L("Mac quente") }
        if Preferences.pauseOnBattery && power.onBattery { return L("na bateria") }
        if Preferences.pauseOnLowBattery, power.onBattery, let level = power.batteryLevel,
           level < Preferences.lowBatteryLevel { return L("bateria baixa") }
        return nil
    }

    /// "app em foco (Finder)"; sem nome, só o motivo.
    private func named(_ reason: String, _ app: String?) -> String {
        app.map { String(format: "%@ (%@)", reason, $0) } ?? reason
    }

    func updatePlayback() {
        let globalReason: String? = userPaused ? L("pausado por você")
            : power.reasons.sorted().first.map(PowerMonitor.title) ?? optionalPowerReason
        let focused = focus.focusedScreenFrames
        let video = Preferences.pauseOnVideo ? focus.videoScreenFrames : []
        let music = Preferences.pauseOnMusic && focus.musicPlaying
        var states: [(name: String, reason: String?)] = []
        for c in controllers where c.hasMedia {
            let byFocus: Bool
            switch Preferences.focusPause {
            case .off: byFocus = false
            case .screen: byFocus = focused.contains(c.frame)
            case .all: byFocus = !focused.isEmpty
            }
            // O motivo diz qual app pausou, para um "pausado sem motivo" se explicar sozinho no menu.
            let focusApp = focus.focusedApp(on: c.frame) ?? focus.focusedScreens.first.flatMap { focus.focusedApp(on: $0.frame) }
            let reason = globalReason
                ?? (byFocus ? named(L("app em foco"), focusApp)
                    : video.contains(c.frame) ? named(L("vídeo tocando"), focus.videoApp(on: c.frame))
                    : music ? L("música tocando") : c.isVisible ? nil : L("coberto por janelas"))
            c.setPaused(reason != nil, synced: Preferences.syncScreens)
            states.append((c.name, reason))
        }

        allPaused = !states.isEmpty && states.allSatisfy { $0.reason != nil }
        usage.setPaused(allPaused || states.isEmpty)
        if states.isEmpty {
            statusLines = []
        } else if Set(states.map { $0.reason ?? "" }).count == 1 {
            statusLines = [states[0].reason.map { String(format: L("⏸ Pausado — %@"), $0) } ?? L("▶ Tocando")]
        } else {
            statusLines = states.map { String(format: "%@ %@: %@", $0.reason == nil ? "▶" : "⏸", $0.name, $0.reason ?? L("tocando")) }
        }
        statusMenu?.refresh()

        let log = statusLines.joined(separator: " | ")
        if log != lastLog {
            lastLog = log
            ondoLog("%@ [foco: %@]", log, NSWorkspace.shared.frontmostApplication?.localizedName ?? "-")
        }
    }

    // MARK: - Diagnóstico

    // i18n:off — o diagnóstico fica sempre em português, para quem lê o relato.
    /// Texto para colar num relato de problema ("Copiar diagnóstico" na aba Sobre). Sem caminhos completos:
    /// só nomes de arquivo, para não expor pastas do usuário.
    func diagnostics() -> String {
        let info = Bundle.main.infoDictionary ?? [:]
        var model = [CChar](repeating: 0, count: 64)
        var size = model.count
        sysctlbyname("hw.model", &model, &size, nil, 0)
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let report = usage.report()
        var lines = [
            "Ondo \(info["CFBundleShortVersionString"] ?? "?") (\(info["CFBundleVersion"] ?? "?"))"
                + " · macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion) · \(String(cString: model))",
            "",
            "Monitores:",
        ]
        for c in controllers {
            let file = url(for: c.uuid)?.lastPathComponent ?? "nenhum"
            let kind = media[url(for: c.uuid) ?? URL(fileURLWithPath: "/")].map { $0.transcoded ? "cópia otimizada" : "original" } ?? "-"
            lines.append("- \(c.name): \(Int(c.frame.width))x\(Int(c.frame.height)) @\(Int(c.scale))x · \(file) (\(kind))")
            lines.append("  " + SystemWallpaper.describe(screen: c.uuid))
        }
        lines += ["", "Estado: " + (statusLines.isEmpty ? "sem wallpaper" : statusLines.joined(separator: " | "))]
        lines.append("Opções: ajuste \(Preferences.fitMode.rawValue), fps \(Preferences.videoFrameRate.rawValue), "
            + "tela \(Preferences.limitVideoToScreen), GIFs grandes \(Preferences.optimizeLargeGIFs), "
            + "sincronizar \(Preferences.syncScreens), tela de bloqueio \(Preferences.stillAsSystemWallpaper)")
        lines.append("Pausas: foco \(Preferences.focusPause.rawValue), vídeo \(Preferences.pauseOnVideo), "
            + "música \(Preferences.pauseOnMusic), bateria \(Preferences.pauseOnBattery), "
            + "bateria baixa \(Preferences.pauseOnLowBattery), quente \(Preferences.pauseWhenHot), "
            + "reduzir movimento \(Preferences.respectReduceMotion)")
        lines.append("Energia: na bateria \(power.onBattery), carga \(power.batteryLevel.map { "\($0)%" } ?? "-"), "
            + "quente \(power.thermalHot), motivos [\(power.reasons.sorted().joined(separator: ", "))]")
        if let pos = collection.position {
            lines.append("Coleção: \(Preferences.collectionMode.rawValue), \(pos.index + 1) de \(pos.count)")
        }
        lines.append(String(format: "Uso (%.0f min): CPU %.2f%%, pausado %.0f%%, memória %@", report.minutes,
                            report.cpuPercent, report.pausedPercent, report.memoryMB.map { String(format: "%.0f MB", $0) } ?? "-"))
        lines += ["", "Log:"] + RecentLog.shared.all
        return lines.joined(separator: "\n")
    }
    // i18n:on

    // MARK: - Erros e teste

    func showError(_ title: String, _ error: Error) {
        ondoLog("erro: %@ — %@", title, error.localizedDescription)
        if #available(macOS 14.0, *) { NSApp.activate() } else { NSApp.activate(ignoringOtherApps: true) }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = error.localizedDescription
        alert.alertStyle = .warning
        alert.window.level = .floating // o app não tem janela própria para ficar na frente
        alert.runModal()
    }

    /// `ONDO_CHECK_LOGIN=1`: registra e desfaz o item de login, imprime o status e sai (scripts/smoke.sh --login).
    private func checkLoginItem() {
        let service = SMAppService.mainApp
        let before = service.status
        do {
            try service.register()
            let registered = service.status
            try service.unregister()
            print("login: antes=\(before.rawValue) registrado=\(registered.rawValue) depois=\(service.status.rawValue)")
        } catch {
            print("login: erro \(error.localizedDescription)")
        }
        NSApp.terminate(nil)
    }
}
