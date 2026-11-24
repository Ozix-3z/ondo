import AppKit
import QuickLookThumbnailing
import Sparkle
import UniformTypeIdentifiers

/// Ícone na barra de menus, com o uso do dia a dia; as opções ficam nas Preferências (SettingsWindow).
/// O menu é remontado a cada abertura (e ao vivo enquanto aberto), então o status está sempre certo.
/// Também aceita arquivo arrastado para o ícone.
@MainActor
final class StatusMenu: NSObject, NSMenuDelegate, NSWindowDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private unowned let app: AppDelegate
    private var menuIsOpen = false
    private var thumbnails: [URL: NSImage] = [:] // miniaturas dos recentes, enquanto o app roda
    private var waitingThumbnail: [URL: [NSMenuItem]] = [:]
    private var openRecents: [URL]? // recentes resolvidos uma vez por abertura (o menu é remontado a cada mudança)
    private var shownGlyph: Glyph?

    /// Arquivo recente + destino (nil = todos os monitores).
    private struct RecentChoice {
        let url: URL
        let screen: String?
    }

    static let fileTypes: [UTType] = [.gif, .png, .webP, UTType("public.heics"), .mpeg4Movie, .quickTimeMovie,
                                      UTType(filenameExtension: "m4v")].compactMap { $0 }

    private let menu = NSMenu()

    init(app: AppDelegate) {
        self.app = app
        super.init()
        menu.delegate = self
        // Sem item.menu fixo: o clique passa por statusClicked (⌥-clique pausa; clique normal abre o menu).
        item.button?.target = self
        item.button?.action = #selector(statusClicked)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        item.button?.window?.registerForDraggedTypes([.fileURL])
        item.button?.window?.delegate = self
        refresh()
    }

    /// Chamado quando o estado muda: troca o ícone (só se mudou) e, se o menu estiver aberto, atualiza os itens.
    func refresh() {
        let glyph: Glyph = !app.loadingNames.isEmpty ? .loading : app.allPaused ? .paused : .playing
        if glyph != shownGlyph {
            shownGlyph = glyph
            item.button?.image = Self.glyphs[glyph]
        }
        if menuIsOpen { menuNeedsUpdate(menu) }
    }

    private enum Glyph: CaseIterable { case playing, paused, loading }

    private static let glyphs = Dictionary(uniqueKeysWithValues: Glyph.allCases.map { ($0, glyph($0)) })

    /// O ícone da barra (tocando), para mostrar nas boas-vindas.
    static var menuGlyph: NSImage { glyphs[.playing]! }

    /// Ícone da barra, o mesmo desenho do ícone do app: moldura com uma onda (‖ quando tudo está pausado,
    /// onda tracejada enquanto carrega). Template: o macOS escolhe a cor.
    private static func glyph(_ state: Glyph) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.setStroke()
            let frame = NSBezierPath(roundedRect: NSRect(x: 1.5, y: 3.5, width: 15, height: 11), xRadius: 3, yRadius: 3)
            frame.lineWidth = 1.5
            frame.stroke()
            let mark = NSBezierPath()
            mark.lineWidth = 1.6
            mark.lineCapStyle = .round
            if state == .paused {
                for x in [7.5, 10.5] {
                    mark.move(to: NSPoint(x: x, y: 6.5))
                    mark.line(to: NSPoint(x: x, y: 11.5))
                }
            } else {
                // Uma onda inteira (crista e vale), como a onda principal do ícone.
                for i in 0...24 {
                    let t = CGFloat(i) / 24
                    let point = NSPoint(x: 4.5 + t * 9, y: 9 + sin(t * 2 * .pi) * 2.2)
                    i == 0 ? mark.move(to: point) : mark.line(to: point)
                }
                if state == .loading { mark.setLineDash([1.6, 2], count: 2, phase: 0) }
            }
            mark.stroke()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = L(["Ondo", "Ondo (pausado)", "Ondo (carregando)"][Glyph.allCases.firstIndex(of: state)!])
        return image
    }

    func menuWillOpen(_ menu: NSMenu) { menuIsOpen = true }
    func menuDidClose(_ menu: NSMenu) {
        menuIsOpen = false
        openRecents = nil
        item.menu = nil // o próximo clique volta a passar por statusClicked
    }

    /// ⌥-clique pausa ou continua; o clique normal abre o menu.
    @objc private func statusClicked() {
        if NSApp.currentEvent?.modifierFlags.contains(.option) == true {
            app.userPaused.toggle()
            return
        }
        item.menu = menu
        item.button?.performClick(nil)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let screens = app.screens
        let files = Array(Set(screens.compactMap(\.file))).sorted { $0.path < $1.path }

        // Cabeçalho: o que está tocando e por que está pausado.
        let header = files.count == 1 ? files[0].lastPathComponent
            : files.isEmpty ? L("Nenhum wallpaper") : String(format: L("%d arquivos"), files.count)
        menu.addItem(label(header))
        if let pos = app.collection.position {
            menu.addItem(label(String(format: L("Coleção: %@ · %d de %d"), app.collection.folderURL?.lastPathComponent ?? "",
                                      pos.index + 1, pos.count)))
        }
        for line in app.statusLines { menu.addItem(label(line)) }
        for name in app.loadingNames { menu.addItem(label(String(format: L("Carregando %@…"), name))) }
        menu.addItem(.separator())

        menu.addItem(entry("Escolher arquivo…", #selector(chooseFile), key: "o"))
        let recents = openRecents ?? Preferences.recentFiles()
        openRecents = recents
        menu.addItem(recentsItem(recents, screen: nil, current: files.count == 1 ? files[0] : nil))
        if screens.count > 1 { menu.addItem(monitorsItem(screens, recents: recents)) }
        if app.collection.isActive {
            let next = entry("Próximo da coleção", #selector(nextInCollection),
                             key: String(Character(UnicodeScalar(NSRightArrowFunctionKey)!)))
            menu.addItem(next)
        }
        if !files.isEmpty { menu.addItem(entry("Remover wallpaper", #selector(removeWallpaper))) }
        let pause = entry(app.userPaused ? "Continuar" : "Pausar", #selector(togglePause), key: "p")
        pause.toolTip = L("Também dá para pausar e continuar com ⌥-clique no ícone do Ondo.")
        menu.addItem(pause)
        menu.addItem(.separator())

        menu.addItem(entry("Preferências…", #selector(openSettings), key: ","))
        let update = NSMenuItem(title: L("Procurar atualizações…"),
                                action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)), keyEquivalent: "")
        update.target = app.updater
        menu.addItem(update)
        menu.addItem(entry("Sobre o Ondo", #selector(about)))
        menu.addItem(NSMenuItem(title: L("Sair"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    /// "Monitores ▸ LG ULTRAGEAR — arquivo ▸ Escolher arquivo… / Usar o mesmo dos outros".
    private func monitorsItem(_ screens: [AppDelegate.ScreenInfo], recents: [URL]) -> NSMenuItem {
        let sub = NSMenu()
        for s in screens {
            let detail = s.hasOwnFile ? (s.file?.lastPathComponent ?? "") : L("mesmo dos outros")
            let options = NSMenu()
            let choose = entry("Escolher arquivo…", #selector(chooseFile))
            choose.representedObject = s.uuid
            options.addItem(choose)
            options.addItem(recentsItem(recents, screen: s.uuid, current: s.file))
            let shared = entry("Usar o mesmo dos outros", #selector(useDefaultFile))
            shared.representedObject = s.uuid
            shared.isEnabled = s.hasOwnFile
            options.addItem(shared)
            let screenItem = NSMenuItem(title: String(format: "%@ — %@", s.name, detail), action: nil, keyEquivalent: "")
            screenItem.submenu = options
            sub.addItem(screenItem)
        }
        let monitors = NSMenuItem(title: L("Monitores"), action: nil, keyEquivalent: "")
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
        let item = NSMenuItem(title: L("Recentes"), action: nil, keyEquivalent: "")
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

    /// Item sem ação (status). O texto passa pela tradução (nome de arquivo volta igual).
    private func label(_ title: String) -> NSMenuItem {
        let i = NSMenuItem(title: L(title), action: nil, keyEquivalent: "")
        i.isEnabled = false
        return i
    }

    private func entry(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let i = NSMenuItem(title: L(title), action: action, keyEquivalent: key)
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

    @objc private func nextInCollection() { app.collection.next() }

    @objc private func togglePause() { app.userPaused.toggle() }

    @objc private func openSettings() { app.showSettings() }

    @objc private func about() { app.showSettings(.about) }

    // MARK: - Arrastar arquivo ou pasta para o ícone (a janela do botão repassa os eventos para o delegate)

    func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        dropped(sender) != nil ? .copy : []
    }

    /// Arquivo vira o wallpaper; pasta vira a coleção.
    func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let url = dropped(sender) else { return false }
        if Self.isFolder(url) {
            app.collection.setFolder(URL(fileURLWithPath: url.path, isDirectory: true))
        } else {
            app.open(url)
        }
        return true
    }

    private func dropped(_ info: NSDraggingInfo) -> URL? {
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                       options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return urls.first { url in
            if Self.isFolder(url) { return true }
            guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
            return Self.fileTypes.contains { type.conforms(to: $0) }
        }
    }

    private static func isFolder(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])).map { $0.isDirectory == true && $0.isPackage != true } ?? false
    }
}
