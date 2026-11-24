import AppKit
import ServiceManagement
import SwiftUI

enum SettingsTab: String, CaseIterable, Hashable {
    case general, display, collection, pauses, performance, about

    var title: String {
        switch self {
        case .general: return L("Geral")
        case .display: return L("Exibição")
        case .collection: return L("Coleção")
        case .pauses: return L("Pausas")
        case .performance: return L("Desempenho")
        case .about: return L("Sobre")
        }
    }

    var subtitle: String {
        switch self {
        case .general: return L("Login, atualizações e como escolher o wallpaper.")
        case .display: return L("Como o arquivo ocupa a tela e os monitores.")
        case .collection: return L("Uma pasta de wallpapers que troca sozinha.")
        case .pauses: return L("Quando o Ondo para sozinho para não atrapalhar.")
        case .performance: return L("Memória, cache e economia de energia.")
        case .about: return L("Versão e créditos.")
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape.fill"
        case .display: return "display"
        case .collection: return "photo.stack"
        case .pauses: return "pause.fill"
        case .performance: return "bolt.fill"
        case .about: return "info"
        }
    }

    var tint: Color {
        switch self {
        case .general: return .gray
        case .display: return .blue
        case .collection: return .pink
        case .pauses: return .orange
        case .performance: return .green
        case .about: return .purple
        }
    }
}

/// Janela de Preferências no estilo dos Ajustes do Sistema: barra lateral e painel.
/// Criada só quando abre e liberada ao fechar (AppDelegate.showSettings): fechada, não ocupa memória.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let window: NSWindow
    private let model: SettingsModel
    var onClose: (() -> Void)?

    init(app: AppDelegate) {
        model = SettingsModel(app: app)
        window = SettingsPanel(contentViewController: NSHostingController(rootView: SettingsView(model: model)))
        super.init()
        window.title = L("Preferências do Ondo")
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true // a barra lateral vai até o topo, sob os botões da janela
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
    }

    func show(_ tab: SettingsTab) {
        model.reload()
        model.tab = tab
        if #available(macOS 14.0, *) { NSApp.activate() } else { NSApp.activate(ignoringOtherApps: true) }
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        // Depois do fechamento terminar: liberar a janela dentro do próprio windowWillClose é arriscado.
        DispatchQueue.main.async { [onClose] in onClose?() }
    }
}

/// O app não tem menu principal (fica só na barra), então ⌘W precisa ser tratado aqui.
private final class SettingsPanel: NSWindow {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           event.charactersIgnoringModifiers == "w" {
            performClose(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

/// Estado do painel. Cada mudança passa pelos setters do AppDelegate, que já aplicam o efeito (um lugar só).
@MainActor
final class SettingsModel: ObservableObject {
    private unowned let app: AppDelegate

    @Published var tab: SettingsTab = .general {
        didSet { if tab == .performance { usage = app.usage.report() } }
    }
    @Published var fit: FitMode { didSet { if fit != oldValue { app.setFit(fit) } } }
    @Published var syncScreens: Bool { didSet { if syncScreens != oldValue { app.setSyncScreens(syncScreens) } } }
    @Published var lockScreen: Bool {
        didSet { if lockScreen != oldValue { app.setStillAsSystemWallpaper(lockScreen) } }
    }
    @Published var focusPause: FocusPause { didSet { if focusPause != oldValue { app.setFocusPause(focusPause) } } }
    @Published var pauseOnVideo: Bool { didSet { if pauseOnVideo != oldValue { app.setPauseOnVideo(pauseOnVideo) } } }
    @Published var pauseOnMusic: Bool { didSet { if pauseOnMusic != oldValue { app.setPauseOnMusic(pauseOnMusic) } } }
    @Published var pauseOnBattery: Bool {
        didSet { if pauseOnBattery != oldValue { app.setPauseOnBattery(pauseOnBattery) } }
    }
    @Published var respectReduceMotion = Preferences.respectReduceMotion {
        didSet { if respectReduceMotion != oldValue { app.setRespectReduceMotion(respectReduceMotion) } }
    }
    @Published var pauseWhenHot: Bool {
        didSet { if pauseWhenHot != oldValue { app.setPauseWhenHot(pauseWhenHot) } }
    }
    @Published var pauseOnLowBattery: Bool {
        didSet { if pauseOnLowBattery != oldValue { app.setPauseOnLowBattery(pauseOnLowBattery) } }
    }
    @Published var optimizeGIFs: Bool {
        didSet { if optimizeGIFs != oldValue { app.setOptimizeLargeGIFs(optimizeGIFs) } }
    }
    @Published var videoFrameRate: VideoFrameRate {
        didSet { if videoFrameRate != oldValue { app.setVideoFrameRate(videoFrameRate) } }
    }
    @Published var limitVideoToScreen: Bool {
        didSet { if limitVideoToScreen != oldValue { app.setLimitVideoToScreen(limitVideoToScreen) } }
    }
    @Published var autoUpdates: Bool {
        didSet { app.updater.updater.automaticallyChecksForUpdates = autoUpdates }
    }
    @Published private(set) var loginStatus = SMAppService.mainApp.status
    @Published private(set) var cacheBytes: Int64 = 0

    init(app: AppDelegate) {
        self.app = app
        fit = Preferences.fitMode
        syncScreens = Preferences.syncScreens
        lockScreen = Preferences.stillAsSystemWallpaper
        focusPause = Preferences.focusPause
        pauseOnVideo = Preferences.pauseOnVideo
        pauseOnMusic = Preferences.pauseOnMusic
        pauseOnBattery = Preferences.pauseOnBattery
        pauseWhenHot = Preferences.pauseWhenHot
        pauseOnLowBattery = Preferences.pauseOnLowBattery
        optimizeGIFs = Preferences.optimizeLargeGIFs
        videoFrameRate = Preferences.videoFrameRate
        limitVideoToScreen = Preferences.limitVideoToScreen
        autoUpdates = app.updater.updater.automaticallyChecksForUpdates
    }

    /// Relê o que pode ter mudado fora do painel (Ajustes do Sistema, cache).
    @Published private(set) var usage = UsageMonitor.Report(minutes: 0, cpuPercent: 0, pausedPercent: 0, memoryMB: nil)

    func copyDiagnostics() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(app.diagnostics(), forType: .string)
    }

    func reload() {
        usage = app.usage.report()
        loginStatus = SMAppService.mainApp.status
        refreshCacheSize()
        refreshCollection()
    }

    // MARK: Coleção

    @Published private(set) var collectionFolder: URL?
    @Published private(set) var collectionCount = 0
    @Published private(set) var collectionNow: String?
    @Published var collectionMode = Preferences.collectionMode {
        didSet { if collectionMode != oldValue { Preferences.collectionMode = collectionMode; collectionChanged() } }
    }
    @Published var collectionInterval = Preferences.collectionInterval {
        didSet { if collectionInterval != oldValue { Preferences.collectionInterval = collectionInterval; collectionChanged() } }
    }
    @Published var collectionShuffle = Preferences.collectionShuffle {
        didSet { if collectionShuffle != oldValue { Preferences.collectionShuffle = collectionShuffle; collectionChanged() } }
    }

    func refreshCollection() {
        let rotator = app.collection
        collectionFolder = rotator.folderURL
        collectionCount = rotator.files().count
        collectionMode = Preferences.collectionMode
        if let pos = rotator.position {
            collectionNow = String(format: L("%d de %d: %@"), pos.index + 1, pos.count, pos.file.lastPathComponent)
        } else {
            collectionNow = nil
        }
    }

    private func collectionChanged() {
        app.collection.reschedule(applyNow: true)
        refreshCollection()
    }

    func chooseCollectionFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = L("Usar esta pasta")
        panel.message = L("Escolha uma pasta com GIFs, vídeos ou imagens animadas.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        app.collection.setFolder(url)
        refreshCollection()
    }

    func clearCollectionFolder() {
        app.collection.setFolder(nil)
        Preferences.collectionMode = .off
        refreshCollection()
    }

    func nextInCollection() {
        app.collection.next()
        refreshCollection()
    }

    var openAtLogin: Bool {
        get { loginStatus == .enabled }
        set {
            let service = SMAppService.mainApp
            do {
                if newValue { try service.register() } else { try service.unregister() }
            } catch {
                app.showError(L("Não foi possível alterar \"Abrir no login\""), error)
            }
            loginStatus = service.status
        }
    }

    func openLoginItemsSettings() { SMAppService.openSystemSettingsLoginItems() }

    func checkForUpdates() { app.updater.checkForUpdates(nil) }

    func refreshCacheSize() {
        Task {
            let bytes = await Task.detached(priority: .utility) { MediaCache.size() }.value
            cacheBytes = bytes
        }
    }

    func clearCache() {
        MediaCache.clear()
        refreshCacheSize()
    }
}

// MARK: - Estrutura

struct SettingsView: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(selection: $model.tab)
                .frame(width: 200)
                .background(VisualEffect(material: .sidebar).ignoresSafeArea())
            Divider().ignoresSafeArea()
            Group {
                switch model.tab {
                case .general: GeneralPane(model: model)
                case .display: DisplayPane(model: model)
                case .collection: CollectionPane(model: model)
                case .pauses: PausesPane(model: model)
                case .performance: PerformancePane(model: model)
                case .about: AboutPane(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor).ignoresSafeArea())
        }
        .frame(width: 720, height: 520)
        .ignoresSafeArea()
    }
}

private struct VisualEffect: NSViewRepresentable {
    let material: NSVisualEffectView.Material

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

/// Ícone branco num quadrado arredondado colorido, como nos Ajustes do Sistema.
private struct IconTile: View {
    let symbol: String
    let tint: Color
    var size: CGFloat = 22

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
            .fill(tint.gradient)
            .frame(width: size, height: size)
            .overlay(Image(systemName: symbol).font(.system(size: size * 0.5, weight: .semibold)).foregroundStyle(.white))
    }
}

private struct Sidebar: View {
    @Binding var selection: SettingsTab

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 26, height: 26)
                Text("Ondo").font(.system(size: 15, weight: .semibold, design: .rounded))
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 14)
            ForEach(SettingsTab.allCases, id: \.self) { tab in
                SidebarRow(tab: tab, selected: selection == tab) { selection = tab }
            }
            Spacer()
        }
        .padding(.top, 48) // abaixo dos botões da janela
        .padding(.horizontal, 10)
    }
}

private struct SidebarRow: View {
    let tab: SettingsTab
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                IconTile(symbol: tab.symbol, tint: tab.tint)
                Text(tab.title).foregroundStyle(selected ? Color.white : Color.primary)
                Spacer()
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(selected ? Color.accentColor : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Cabeçalho de cada painel + conteúdo em grupos.
private struct Pane<Content: View>: View {
    let tab: SettingsTab
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                IconTile(symbol: tab.symbol, tint: tab.tint, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(tab.title).font(.system(size: 20, weight: .semibold))
                    Text(tab.subtitle).font(.callout).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 30)
            .padding(.top, 34)
            .padding(.bottom, 4)
            Form { content }
                .formStyle(.grouped)
                .scrollContentBackground(.hidden)
        }
    }
}

/// Linha de opção: título, legenda curta, ⓘ opcional com a explicação completa e o controle à direita.
private struct Row<Control: View>: View {
    let title: String
    var caption: String?
    var info: String?
    @ViewBuilder let control: Control

    init(_ title: String, caption: String? = nil, info: String? = nil, @ViewBuilder control: () -> Control) {
        self.title = title
        self.caption = caption
        self.info = info
        self.control = control()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L(title))
                if let caption {
                    Text(L(caption)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 16)
            if let info { InfoButton(text: info) }
            control
        }
        .padding(.vertical, 2)
    }
}

private struct InfoButton: View {
    let text: String
    @State private var shown = false

    var body: some View {
        Button { shown.toggle() } label: {
            Image(systemName: "info.circle").foregroundStyle(.secondary)
        }
        .buttonStyle(.borderless)
        .help("Mais detalhes")
        .popover(isPresented: $shown, arrowEdge: .bottom) {
            Text(L(text)).font(.callout).fixedSize(horizontal: false, vertical: true).frame(width: 300).padding(16)
        }
    }
}

private struct Switch: View {
    @Binding var isOn: Bool

    var body: some View {
        Toggle("", isOn: $isOn).labelsHidden().toggleStyle(.switch).controlSize(.small)
    }
}

/// Item com ícone para listas informativas (sem controle).
private struct Fact: View {
    let symbol: String
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(.secondary).frame(width: 18)
            Text(L(text)).fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Painéis

private struct GeneralPane: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Pane(tab: .general) {
            Section {
                Row("Abrir no login", caption: "Começa a tocar assim que você entra no Mac.") {
                    Switch(isOn: Binding(get: { model.openAtLogin }, set: { model.openAtLogin = $0 }))
                }
                if model.loginStatus == .requiresApproval {
                    Row("Aprovação pendente", caption: "O macOS precisa que você permita o Ondo nos Itens de Login.") {
                        Button("Abrir Ajustes…") { model.openLoginItemsSettings() }
                    }
                }
            }
            Section("Atualizações") {
                Row("Procurar automaticamente", caption: "Confere uma vez por dia e pergunta antes de instalar.") {
                    Switch(isOn: $model.autoUpdates)
                }
                Row(String(format: L("Versão %@"), AboutPane.shortVersion)) {
                    Button("Procurar agora…") { model.checkForUpdates() }
                }
            }
            Section("Escolher o wallpaper") {
                Fact(symbol: "menubar.arrow.up.rectangle", text: "No menu: Escolher arquivo… (⌘O) ou Recentes.")
                Fact(symbol: "hand.draw", text: "Arraste o arquivo para o ícone na barra de menus.")
                Fact(symbol: "photo.on.rectangle", text: "GIF, PNG animado, WebP, HEIC animado, MP4, MOV e M4V.")
            }
        }
    }
}

private struct DisplayPane: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Pane(tab: .display) {
            Section {
                HStack(spacing: 12) {
                    ForEach(FitMode.allCases, id: \.self) { mode in
                        FitTile(mode: mode, selected: model.fit == mode) { model.fit = mode }
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            } header: {
                Text("Ajuste")
            } footer: {
                Text(model.fit.detail + L(" Só faz diferença quando a proporção do arquivo é diferente da tela."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Row("Sincronizar monitores", caption: "Monitores com o mesmo arquivo mostram o mesmo quadro.",
                    info: "Ao voltar de uma pausa, o monitor entra no ponto em que o outro está, com um fade curto para disfarçar o salto.") {
                    Switch(isOn: $model.syncScreens)
                }
                Row("Usar na tela de bloqueio", caption: "Um quadro parado vira o fundo do sistema.",
                    info: "O quadro aparece na tela de bloqueio, no login e no Mission Control, e o fundo antigo não pisca antes do Ondo abrir. Ao desligar, ou em Remover wallpaper, o seu fundo original volta.\n\nLimites do macOS: só muda o Space atual de cada monitor, e a barra de menus pode continuar clara ou escura até você abrir o Mission Control.") {
                    Switch(isOn: $model.lockScreen)
                }
            }
        }
    }
}

/// Miniatura de cada modo de ajuste: uma "arte" quadrada com um sol, numa tela 16:10.
/// O sol mostra a diferença: em Esticar ele vira elipse.
private struct FitTile: View {
    let mode: FitMode
    let selected: Bool
    let action: () -> Void

    private let screen = CGSize(width: 84, height: 52)

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack {
                    Rectangle().fill(Color.black)
                    art.frame(width: artSize.width, height: artSize.height)
                }
                .frame(width: screen.width, height: screen.height)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor : Color.secondary.opacity(0.3), lineWidth: selected ? 2.5 : 1))
                Text(mode.title).font(.caption).foregroundStyle(selected ? .primary : .secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var artSize: CGSize {
        switch mode {
        case .fill: return CGSize(width: screen.width, height: screen.width)
        case .fit: return CGSize(width: screen.height, height: screen.height)
        case .stretch: return screen
        case .center: return CGSize(width: 30, height: 30)
        }
    }

    private var art: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 1, green: 0.78, blue: 0.3), Color(red: 0.95, green: 0.4, blue: 0.15)],
                           startPoint: .top, endPoint: .bottom)
            GeometryReader { g in
                Ellipse().fill(Color.white.opacity(0.85))
                    .frame(width: g.size.width * 0.38, height: g.size.height * 0.38)
                    .position(x: g.size.width / 2, y: g.size.height / 2)
            }
        }
    }
}

private struct CollectionPane: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Pane(tab: .collection) {
            Section {
                Row(model.collectionFolder?.lastPathComponent ?? L("Nenhuma pasta escolhida"),
                    caption: model.collectionFolder.map { _ in model.collectionCount == 1 ? L("1 arquivo") : String(format: L("%d arquivos"), model.collectionCount) }
                        ?? "GIFs, vídeos e imagens animadas de uma pasta, sem subpastas.") {
                    if model.collectionFolder != nil {
                        Button("Tirar") { model.clearCollectionFolder() }
                    }
                    Button(LocalizedStringKey(model.collectionFolder == nil ? "Escolher pasta…" : "Trocar…")) { model.chooseCollectionFolder() }
                }
            } header: {
                Text("Pasta")
            }
            if model.collectionFolder != nil {
                Section {
                    Row("Trocar", caption: model.collectionMode.detail) {
                        Picker("", selection: $model.collectionMode) {
                            ForEach(CollectionMode.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                    if model.collectionMode == .interval {
                        Row("A cada") {
                            Picker("", selection: $model.collectionInterval) {
                                ForEach(CollectionInterval.allCases, id: \.self) { Text($0.title).tag($0) }
                            }
                            .labelsHidden()
                            .fixedSize()
                        }
                    }
                    if model.collectionMode != .off {
                        Row("Ordem aleatória", caption: "Embaralha a pasta uma vez por dia.") {
                            Switch(isOn: $model.collectionShuffle)
                        }
                    }
                }
                if let now = model.collectionNow {
                    Section {
                        Row("Tocando agora", caption: now) {
                            Button("Próximo") { model.nextInCollection() }
                        }
                    } footer: {
                        Text("Monitores com arquivo próprio ficam fixos. Escolher um arquivo à mão desliga a coleção. Durante pausas (tela bloqueada, repouso…) não troca.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

private struct PausesPane: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Pane(tab: .pauses) {
            Section("Pausar quando") {
                Row("Um app está em foco", caption: model.focusPause.detail) {
                    Picker("", selection: $model.focusPause) {
                        ForEach(FocusPause.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                Row("Um vídeo está tocando", caption: "Live, YouTube ou chamada, nos monitores onde aparece.") {
                    Switch(isOn: $model.pauseOnVideo)
                }
                Row("Uma música está tocando", caption: "Spotify, Música ou podcast, em todos os monitores.",
                    info: "Detecta qualquer app com a saída de som aberta e sem vídeo. Alguns jogos e apps de chamada mantêm o som sempre aberto e também contam.") {
                    Switch(isOn: $model.pauseOnMusic)
                }
                Row("O Mac está na bateria", caption: "Economiza carga longe da tomada.") {
                    Switch(isOn: $model.pauseOnBattery)
                }
                Row("A bateria está baixa", caption: String(format: L("Fora da tomada, com menos de %d%% de carga."), Preferences.lowBatteryLevel)) {
                    Switch(isOn: $model.pauseOnLowBattery)
                }
                Row("Reduzir movimento está ligado", caption: "Segue Acessibilidade › Tela › Reduzir movimento.",
                    info: "Para quem sente desconforto com movimento na tela: com a opção do macOS ligada, o wallpaper fica parado no quadro atual.") {
                    Switch(isOn: $model.respectReduceMotion)
                }
                Row("O Mac está quente", caption: "Deixa o processador esfriar quando o macOS começa a segurar o desempenho.",
                    info: "Usa o estado térmico do macOS: pausa quando ele passa a \"sério\" (o Mac já está reduzindo o desempenho para esfriar) e volta quando normaliza.") {
                    Switch(isOn: $model.pauseWhenHot)
                }
            }
            Section {
                Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 8) {
                    GridRow {
                        Fact(symbol: "lock.fill", text: "Tela bloqueada")
                        Fact(symbol: "moon.fill", text: "Mac ou monitor em repouso")
                    }
                    GridRow {
                        Fact(symbol: "sparkles.tv", text: "Protetor de tela")
                        Fact(symbol: "leaf.fill", text: "Modo Pouca Energia")
                    }
                    GridRow {
                        Fact(symbol: "macwindow.on.rectangle", text: "Monitor coberto por janelas")
                    }
                }
                .padding(.vertical, 4)
            } header: {
                Text("Sempre pausa")
            } footer: {
                Text("Pausar e voltar desacelera e acelera suavemente.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct PerformancePane: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Pane(tab: .performance) {
            Section {
                Row("Quadros por segundo", caption: model.videoFrameRate.detail) {
                    Picker("", selection: $model.videoFrameRate) {
                        ForEach(VideoFrameRate.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
                Row("Ajustar ao tamanho da tela", caption: "Vídeos maiores que a tela são reduzidos uma vez.",
                    info: "Decodificar vídeo custa pixels × quadros. Quando o vídeo é maior que a tela ou tem mais quadros por segundo que o escolhido, o Ondo toca o original na hora e gera uma vez, em segundo plano, uma cópia no tamanho da tela e no fps escolhido. Quando a cópia fica pronta, troca para ela com um crossfade; das próximas vezes, abre direto a cópia. Um vídeo 4K a 60 fps numa tela comum cai para uma fração do trabalho. Vídeos que já cabem não mudam.") {
                    Switch(isOn: $model.limitVideoToScreen)
                }
            } header: {
                Text("Vídeos")
            }
            Section {
                Row("Otimizar GIFs grandes", caption: "Usa bem menos memória, mas gasta mais CPU e bateria.",
                    info: "Um GIF guarda cada quadro já decodificado e pode ocupar centenas de MB. Quando passa de 64 MB, o Ondo converte o GIF uma vez em vídeo HEVC, em segundo plano, e toca com o decodificador do Mac. O GIF aparece na hora e troca para o vídeo com um crossfade. GIFs pequenos não mudam.\n\nO custo: o vídeo é decodificado o tempo todo, o que gasta alguns % de CPU e mais bateria, enquanto o GIF tocando como GIF quase não usa CPU. Vale ligar só se faltar memória.") {
                    Switch(isOn: $model.optimizeGIFs)
                }
            }
            Section("Cache") {
                Row("Cópias otimizadas",
                    caption: ByteCountFormatter.string(fromByteCount: model.cacheBytes, countStyle: .file)
                        + L(" · apagados após 30 dias sem uso")) {
                    Button("Limpar") { model.clearCache() }.disabled(model.cacheBytes == 0)
                }
            }
            Section {
                Row("CPU média do Ondo", caption: String(format: L("%.2f%% · como no Monitor de Atividade"), model.usage.cpuPercent)) {
                    EmptyView()
                }
                Row("Tempo pausado", caption: String(format: L("%.0f%% do tempo, sem desenhar nada"), model.usage.pausedPercent)) {
                    EmptyView()
                }
                Row("Memória agora", caption: model.usage.memoryMB.map { String(format: "%.0f MB", $0) } ?? "-") {
                    EmptyView()
                }
            } header: {
                Text(model.usage.minutes >= 59 ? L("Última hora") : String(format: L("Últimos %.0f min"), max(1, model.usage.minutes)))
            } footer: {
                Text("Vídeos são decodificados pelo macOS, no processo VTDecoderXPCService, que não entra nesta conta.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Economia automática") {
                Fact(symbol: "eye.slash", text: "Para de desenhar quando nada aparece na tela.")
                Fact(symbol: "pause.circle", text: "Só confere janelas e apps tocando mídia com o wallpaper tocando.")
                Fact(symbol: "rectangle.on.rectangle", text: "O mesmo arquivo em vários monitores é carregado uma vez só.")
            }
        }
    }
}

private struct AboutPane: View {
    @ObservedObject var model: SettingsModel
    @State private var copied = false
    static var shortVersion: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?" }
    private var build: String { Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?" }

    var body: some View {
        VStack(spacing: 8) {
            Spacer()
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 128, height: 128)
                .shadow(color: .black.opacity(0.25), radius: 12, y: 6)
            Text("Ondo").font(.system(size: 32, weight: .semibold, design: .rounded)).padding(.top, 4)
            Text("Wallpaper animado para macOS").foregroundStyle(.secondary)
            Text(String(format: L("Versão %@ (%@)"), Self.shortVersion, build)).font(.callout).monospacedDigit().foregroundStyle(.tertiary)
            Link(destination: URL(string: "https://github.com/Ozix-3z/releases/releases")!) {
                Label("Novidades", systemImage: "sparkles")
            }
            .padding(.top, 10)
            Button {
                model.copyDiagnostics()
                copied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copied = false }
            } label: {
                Label(LocalizedStringKey(copied ? "Copiado" : "Copiar diagnóstico"), systemImage: copied ? "checkmark" : "doc.on.doc")
            }
            .help("Versão, monitores, opções e as últimas linhas do log, para colar num relato de problema. Só nomes de arquivo, sem as pastas.")
            .padding(.top, 2)
            Spacer()
            Text("© 2026 Ozix").font(.caption).foregroundStyle(.tertiary).padding(.bottom, 20)
        }
        .frame(maxWidth: .infinity)
    }
}
