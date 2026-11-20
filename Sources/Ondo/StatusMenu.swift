import AppKit
import QuickLookThumbnailing
import ServiceManagement
import Sparkle
import UniformTypeIdentifiers

/// Ícone na barra de menus. O menu é remontado a cada abertura (e ao vivo enquanto aberto),
/// então status e checkmarks estão sempre certos. Também aceita arquivo arrastado para o ícone.
@MainActor
final class StatusMenu: NSObject, NSMenuDelegate, NSWindowDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private unowned let app: AppDelegate
    private var menuIsOpen = false
    private var thumbnails: [URL: NSImage] = [:] // miniaturas dos recentes, enquanto o app roda
    private var waitingThumbnail: [URL: [NSMenuItem]] = [:]

    /// Arquivo recente + destino (nil = todos os monitores).
    private struct RecentChoice {
        let url: URL
        let screen: String?
    }

    static let fileTypes: [UTType] = [.gif, .png, .webP, UTType("public.heics"), .mpeg4Movie, .quickTimeMovie,
                                      UTType(filenameExtension: "m4v")].compactMap { $0 }

    init(app: AppDelegate) {
        self.app = app
        super.init()
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        item.button?.window?.registerForDraggedTypes([.fileURL])
        item.button?.window?.delegate = self
        refresh()
    }

    /// Chamado quando o estado muda: troca o ícone e, se o menu estiver aberto, atualiza os itens.
    func refresh() {
        item.button?.image = app.allPaused ? Self.pausedGlyph : Self.playingGlyph
        if menuIsOpen, let menu = item.menu { menuNeedsUpdate(menu) }
    }

    private static let playingGlyph = glyph(paused: false)
    private static let pausedGlyph = glyph(paused: true)

    /// Ícone da barra: moldura com uma onda (ou ‖ quando tudo está pausado). Template: o macOS escolhe a cor.
    private static func glyph(paused: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.setStroke()
            let frame = NSBezierPath(roundedRect: NSRect(x: 1.5, y: 3.5, width: 15, height: 11), xRadius: 2.5, yRadius: 2.5)
            frame.lineWidth = 1.5
            frame.stroke()
            let mark = NSBezierPath()
            mark.lineWidth = 1.5
            mark.lineCapStyle = .round
            if paused {
                for x in [7.5, 10.5] {
                    mark.move(to: NSPoint(x: x, y: 6.5))
                    mark.line(to: NSPoint(x: x, y: 11.5))
                }
            } else {
                for i in 0...24 {
                    let t = CGFloat(i) / 24
                    let point = NSPoint(x: 4.5 + t * 9, y: 9 + sin(t * 2 * .pi) * 2.2)
                    i == 0 ? mark.move(to: point) : mark.line(to: point)
                }
            }
            mark.stroke()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = paused ? "Ondo (pausado)" : "Ondo"
        return image
    }

    func menuWillOpen(_ menu: NSMenu) { menuIsOpen = true }
    func menuDidClose(_ menu: NSMenu) { menuIsOpen = false }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let screens = app.screens
        let files = Array(Set(screens.compactMap(\.file))).sorted { $0.path < $1.path }

        // Cabeçalho: o que está tocando e por que está pausado.
        let header = files.count == 1 ? files[0].lastPathComponent
            : files.isEmpty ? "Nenhum wallpaper" : "\(files.count) arquivos"
        menu.addItem(label(header))
        for line in app.statusLines { menu.addItem(label(line)) }
        for name in app.loadingNames { menu.addItem(label("Carregando \(name)…")) }
        menu.addItem(.separator())

        menu.addItem(entry("Escolher arquivo…", #selector(chooseFile), key: "o"))
        let recents = Preferences.recentFiles()
        menu.addItem(recentsItem(recents, screen: nil, current: files.count == 1 ? files[0] : nil))
        if screens.count > 1 { menu.addItem(monitorsItem(screens, recents: recents)) }
        if !files.isEmpty { menu.addItem(entry("Remover wallpaper", #selector(removeWallpaper))) }
        menu.addItem(entry(app.userPaused ? "Continuar" : "Pausar", #selector(togglePause), key: "p"))
        menu.addItem(.separator())

        menu.addItem(choices("Ajuste", FitMode.allCases.map { ($0.title, $0.rawValue, Preferences.fitMode == $0) },
                             #selector(setFit)))
        let sync = entry("Sincronizar monitores", #selector(toggleSync))
        sync.state = Preferences.syncScreens ? .on : .off
        menu.addItem(sync)
        let still = entry("Tela de bloqueio", #selector(toggleStillAsSystemWallpaper))
        still.state = Preferences.stillAsSystemWallpaper ? .on : .off
        still.toolTip = "Usa um quadro parado do wallpaper como fundo do sistema: aparece na tela de bloqueio, "
            + "no login (sem mostrar o fundo antigo antes do Ondo abrir) e no Mission Control."
        menu.addItem(still)
        menu.addItem(.separator())

        // Pausas automáticas num submenu só: foco (escolha única), vídeo, música e bateria (liga/desliga).
        let auto = NSMenu()
        let focusHeader = NSMenuItem(title: "Com app em foco", action: nil, keyEquivalent: "")
        focusHeader.isEnabled = false
        auto.addItem(focusHeader)
        for mode in FocusPause.allCases {
            let i = entry(mode.title, #selector(setFocusPause))
            i.representedObject = mode.rawValue
            i.state = Preferences.focusPause == mode ? .on : .off
            i.indentationLevel = 1
            auto.addItem(i)
        }
        auto.addItem(.separator())
        let video = entry("Com vídeo tocando", #selector(toggleVideo))
        video.state = Preferences.pauseOnVideo ? .on : .off
        video.toolTip = "Pausa os monitores onde um app está tocando vídeo (live, YouTube, chamada)."
        auto.addItem(video)
        let music = entry("Com música tocando", #selector(toggleMusic))
        music.state = Preferences.pauseOnMusic ? .on : .off
        music.toolTip = "Pausa todos os monitores enquanto algum app toca som sem vídeo (Spotify, Música, podcast)."
        auto.addItem(music)
        let battery = entry("Na bateria", #selector(toggleBattery))
        battery.state = Preferences.pauseOnBattery ? .on : .off
        auto.addItem(battery)
        let autoItem = NSMenuItem(title: "Pausar automaticamente", action: nil, keyEquivalent: "")
        autoItem.submenu = auto
        menu.addItem(autoItem)

        let status = SMAppService.mainApp.status
        let login = entry(status == .requiresApproval ? "Abrir no login (aprovar nos Ajustes…)" : "Abrir no login",
                          #selector(toggleLogin))
        login.state = status == .enabled ? .on : status == .requiresApproval ? .mixed : .off
        menu.addItem(login)
        menu.addItem(.separator())

        let update = NSMenuItem(title: "Procurar atualizações…",
                                action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)), keyEquivalent: "")
        update.target = app.updater
        menu.addItem(update)
        menu.addItem(entry("Sobre o Ondo", #selector(about)))
        menu.addItem(NSMenuItem(title: "Sair", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    /// "Monitores ▸ LG ULTRAGEAR — arquivo ▸ Escolher arquivo… / Usar o mesmo dos outros".
    private func monitorsItem(_ screens: [AppDelegate.ScreenInfo], recents: [URL]) -> NSMenuItem {
        let sub = NSMenu()
        for s in screens {
            let detail = s.hasOwnFile ? (s.file?.lastPathComponent ?? "") : "mesmo dos outros"
            let options = NSMenu()
            let choose = entry("Escolher arquivo…", #selector(chooseFile))
            choose.representedObject = s.uuid
            options.addItem(choose)
            options.addItem(recentsItem(recents, screen: s.uuid, current: s.file))
            let shared = entry("Usar o mesmo dos outros", #selector(useDefaultFile))
            shared.representedObject = s.uuid
            shared.isEnabled = s.hasOwnFile
            options.addItem(shared)
            let screenItem = NSMenuItem(title: "\(s.name) — \(detail)", action: nil, keyEquivalent: "")
            screenItem.submenu = options
            sub.addItem(screenItem)
        }
        let monitors = NSMenuItem(title: "Monitores", action: nil, keyEquivalent: "")
        monitors.submenu = sub
        return monitors
    }

    /// "Recentes ▸": miniatura + nome; clique aplica (em todos ou só no monitor `screen`).
    private func recentsItem(_ recents: [URL], screen: String?, current: URL?) -> NSMenuItem {
        let sub = NSMenu()
        if recents.isEmpty { sub.addItem(label("Nenhum arquivo recente")) }
        for url in recents {
            let i = entry(url.lastPathComponent, #selector(openRecent))
            i.representedObject = RecentChoice(url: url, screen: screen)
            i.toolTip = (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
            i.state = url == current ? .on : .off
            i.image = thumbnail(url, for: i)
            sub.addItem(i)
        }
        if !recents.isEmpty && screen == nil {
            sub.addItem(.separator())
            sub.addItem(entry("Limpar recentes", #selector(clearRecents)))
        }
        let item = NSMenuItem(title: "Recentes", action: nil, keyEquivalent: "")
        item.submenu = sub
        return item
    }

    private static let thumbnailSize = CGSize(width: 40, height: 24)

    /// Miniatura do cache; se ainda não tem, mostra o ícone do arquivo e pede ao Quick Look
    /// (o item é atualizado quando chega, mesmo com o menu aberto).
    private func thumbnail(_ url: URL, for item: NSMenuItem) -> NSImage {
        if let cached = thumbnails[url] { return cached }
        let firstRequest = waitingThumbnail[url] == nil
        waitingThumbnail[url, default: []].append(item)
        if firstRequest {
            let request = QLThumbnailGenerator.Request(fileAt: url, size: Self.thumbnailSize,
                                                       scale: NSScreen.main?.backingScaleFactor ?? 2,
                                                       representationTypes: .thumbnail)
            QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { [weak self] rep, _ in
                let image = rep?.nsImage
                DispatchQueue.main.async {
                    guard let self else { return }
                    let final = image ?? self.fileIcon(url)
                    self.thumbnails[url] = final
                    for waiting in self.waitingThumbnail.removeValue(forKey: url) ?? [] { waiting.image = final }
                }
            }
        }
        return fileIcon(url)
    }

    private func fileIcon(_ url: URL) -> NSImage {
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icon.size = NSSize(width: Self.thumbnailSize.height, height: Self.thumbnailSize.height)
        return icon
    }

    private func choices(_ title: String, _ options: [(title: String, value: String, on: Bool)], _ action: Selector) -> NSMenuItem {
        let sub = NSMenu()
        for o in options {
            let i = entry(o.title, action)
            i.representedObject = o.value
            i.state = o.on ? .on : .off
            sub.addItem(i)
        }
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = sub
        return item
    }

    private func label(_ title: String) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        i.isEnabled = false
        return i
    }

    private func entry(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.target = self
        return i
    }

    // MARK: - Ações

    /// Sem `representedObject`: todos os monitores. Com uuid: só aquele monitor.
    @objc private func chooseFile(_ sender: NSMenuItem) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = Self.fileTypes
        panel.allowsMultipleSelection = false
        if #available(macOS 14.0, *) { NSApp.activate() } else { NSApp.activate(ignoringOtherApps: true) }
        if panel.runModal() == .OK, let url = panel.url { app.open(url, screen: sender.representedObject as? String) }
    }

    @objc private func useDefaultFile(_ sender: NSMenuItem) {
        if let uuid = sender.representedObject as? String { app.useDefaultFile(screen: uuid) }
    }

    @objc private func openRecent(_ sender: NSMenuItem) {
        guard let choice = sender.representedObject as? RecentChoice else { return }
        app.open(choice.url, screen: choice.screen)
    }

    @objc private func clearRecents() {
        Preferences.clearRecents()
        thumbnails.removeAll()
    }

    @objc private func removeWallpaper() { app.removeWallpaper() }

    @objc private func togglePause() { app.userPaused.toggle() }

    @objc private func setFit(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let mode = FitMode(rawValue: raw) else { return }
        app.setFit(mode)
    }

    @objc private func setFocusPause(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let mode = FocusPause(rawValue: raw) else { return }
        app.setFocusPause(mode)
    }

    @objc private func toggleSync() { app.setSyncScreens(!Preferences.syncScreens) }

    @objc private func toggleStillAsSystemWallpaper() {
        app.setStillAsSystemWallpaper(!Preferences.stillAsSystemWallpaper)
    }

    @objc private func toggleVideo() { app.setPauseOnVideo(!Preferences.pauseOnVideo) }

    @objc private func toggleMusic() { app.setPauseOnMusic(!Preferences.pauseOnMusic) }

    @objc private func toggleBattery() {
        Preferences.pauseOnBattery.toggle()
        app.updatePlayback()
    }

    @objc private func toggleLogin() {
        let service = SMAppService.mainApp
        if service.status == .requiresApproval { return SMAppService.openSystemSettingsLoginItems() }
        do {
            if service.status == .enabled { try service.unregister() } else { try service.register() }
        } catch {
            app.showError("Não foi possível alterar \"Abrir no login\"", error)
        }
    }

    @objc private func about() {
        if #available(macOS 14.0, *) { NSApp.activate() } else { NSApp.activate(ignoringOtherApps: true) }
        NSApp.orderFrontStandardAboutPanel(nil)
    }

    // MARK: - Arrastar arquivo para o ícone (a janela do botão repassa os eventos para o delegate)

    func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        droppedFile(sender) != nil ? .copy : []
    }

    func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let url = droppedFile(sender) else { return false }
        app.open(url)
        return true
    }

    private func droppedFile(_ info: NSDraggingInfo) -> URL? {
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                       options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return urls.first { url in
            guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
            return Self.fileTypes.contains { type.conforms(to: $0) }
        }
    }
}
