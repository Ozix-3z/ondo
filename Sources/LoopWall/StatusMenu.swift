import AppKit
import ServiceManagement
import UniformTypeIdentifiers

/// Ícone na barra de menus. O menu é remontado a cada abertura (e ao vivo enquanto aberto),
/// então status e checkmarks estão sempre certos. Também aceita arquivo arrastado para o ícone.
@MainActor
final class StatusMenu: NSObject, NSMenuDelegate, NSWindowDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private unowned let app: AppDelegate
    private var menuIsOpen = false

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
        let symbol = app.allPaused ? "pause.rectangle" : "play.rectangle.on.rectangle"
        item.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "LoopWall")
        if menuIsOpen, let menu = item.menu { menuNeedsUpdate(menu) }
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
        if screens.count > 1 { menu.addItem(monitorsItem(screens)) }
        if !files.isEmpty {
            let reveal = entry("Mostrar no Finder", #selector(revealFiles))
            reveal.representedObject = files
            menu.addItem(reveal)
            menu.addItem(entry("Remover wallpaper", #selector(removeWallpaper)))
        }
        menu.addItem(entry(app.userPaused ? "Continuar" : "Pausar", #selector(togglePause), key: "p"))
        menu.addItem(.separator())

        menu.addItem(choices("Ajuste", FitMode.allCases.map { ($0.title, $0.rawValue, Preferences.fitMode == $0) },
                             #selector(setFit)))
        let sync = entry("Sincronizar monitores", #selector(toggleSync))
        sync.state = Preferences.syncScreens ? .on : .off
        menu.addItem(sync)
        menu.addItem(.separator())

        menu.addItem(choices("Pausar com app em foco",
                             FocusPause.allCases.map { ($0.title, $0.rawValue, Preferences.focusPause == $0) },
                             #selector(setFocusPause)))
        let battery = entry("Pausar na bateria", #selector(toggleBattery))
        battery.state = Preferences.pauseOnBattery ? .on : .off
        menu.addItem(battery)

        let status = SMAppService.mainApp.status
        let login = entry(status == .requiresApproval ? "Abrir no login (aprovar nos Ajustes…)" : "Abrir no login",
                          #selector(toggleLogin))
        login.state = status == .enabled ? .on : status == .requiresApproval ? .mixed : .off
        menu.addItem(login)
        menu.addItem(.separator())

        menu.addItem(entry("Sobre o LoopWall", #selector(about)))
        menu.addItem(NSMenuItem(title: "Sair", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    /// "Monitores ▸ LG ULTRAGEAR — arquivo ▸ Escolher arquivo… / Usar o mesmo dos outros".
    private func monitorsItem(_ screens: [AppDelegate.ScreenInfo]) -> NSMenuItem {
        let sub = NSMenu()
        for s in screens {
            let detail = s.hasOwnFile ? (s.file?.lastPathComponent ?? "") : "mesmo dos outros"
            let options = NSMenu()
            let choose = entry("Escolher arquivo…", #selector(chooseFile))
            choose.representedObject = s.uuid
            options.addItem(choose)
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

    @objc private func revealFiles(_ sender: NSMenuItem) {
        NSWorkspace.shared.activateFileViewerSelecting(sender.representedObject as? [URL] ?? [])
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
