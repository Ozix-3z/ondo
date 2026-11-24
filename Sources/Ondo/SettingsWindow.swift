import AppKit
import ServiceManagement
import SwiftUI

enum SettingsTab: Hashable {
    case general, display, pauses, performance, about
}

/// Janela de Preferências. Criada só quando abre e liberada ao fechar (AppDelegate.showSettings):
/// com o painel fechado não fica nada de SwiftUI na memória.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let window: NSWindow
    private let model: SettingsModel
    var onClose: (() -> Void)?

    init(app: AppDelegate) {
        model = SettingsModel(app: app)
        window = SettingsPanel(contentViewController: NSHostingController(rootView: SettingsView(model: model)))
        super.init()
        window.title = "Preferências do Ondo"
        window.styleMask = [.titled, .closable]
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

    @Published var tab: SettingsTab = .general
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
    @Published var optimizeGIFs: Bool {
        didSet { if optimizeGIFs != oldValue { app.setOptimizeLargeGIFs(optimizeGIFs) } }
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
        optimizeGIFs = Preferences.optimizeLargeGIFs
        autoUpdates = app.updater.updater.automaticallyChecksForUpdates
    }

    /// Relê o que pode ter mudado fora do painel (Ajustes do Sistema, cache).
    func reload() {
        loginStatus = SMAppService.mainApp.status
        refreshCacheSize()
    }

    var openAtLogin: Bool {
        get { loginStatus == .enabled }
        set {
            let service = SMAppService.mainApp
            do {
                if newValue { try service.register() } else { try service.unregister() }
            } catch {
                app.showError("Não foi possível alterar \"Abrir no login\"", error)
            }
            loginStatus = service.status
        }
    }

    func openLoginItemsSettings() { SMAppService.openSystemSettingsLoginItems() }

    func checkForUpdates() { app.updater.checkForUpdates(nil) }

    func refreshCacheSize() {
        Task {
            let bytes = await Task.detached(priority: .utility) { GIFTranscoder.cacheSize() }.value
            cacheBytes = bytes
        }
    }

    func clearCache() {
        GIFTranscoder.clearCache()
        refreshCacheSize()
    }
}

// MARK: - Views

struct SettingsView: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        TabView(selection: $model.tab) {
            GeneralTab(model: model).tabItem { Label("Geral", systemImage: "gearshape") }.tag(SettingsTab.general)
            DisplayTab(model: model).tabItem { Label("Exibição", systemImage: "display") }.tag(SettingsTab.display)
            PausesTab(model: model).tabItem { Label("Pausas", systemImage: "pause.circle") }.tag(SettingsTab.pauses)
            PerformanceTab(model: model).tabItem { Label("Desempenho", systemImage: "gauge.with.dots.needle.33percent") }
                .tag(SettingsTab.performance)
            AboutTab().tabItem { Label("Sobre", systemImage: "info.circle") }.tag(SettingsTab.about)
        }
        .frame(width: 560, height: 470)
    }
}

/// Opção com título e explicação embaixo, em texto secundário.
private struct Described<Control: View>: View {
    let detail: String
    @ViewBuilder let control: Control

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            control
            Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2)
    }
}

private struct GeneralTab: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section {
                Described(detail: "Abre o Ondo quando você entra no Mac, já tocando o último wallpaper.") {
                    Toggle("Abrir no login", isOn: Binding(get: { model.openAtLogin }, set: { model.openAtLogin = $0 }))
                }
                if model.loginStatus == .requiresApproval {
                    HStack {
                        Text("O macOS está esperando sua aprovação.").font(.callout)
                        Spacer()
                        Button("Abrir Itens de Login…") { model.openLoginItemsSettings() }
                    }
                }
            }
            Section("Atualizações") {
                Described(detail: "Procura uma versão nova uma vez por dia e avisa antes de instalar.") {
                    Toggle("Procurar atualizações automaticamente", isOn: $model.autoUpdates)
                }
                HStack {
                    Spacer()
                    Button("Procurar agora…") { model.checkForUpdates() }
                }
            }
            Section("Como escolher o wallpaper") {
                Text("No menu, use Escolher arquivo… (⌘O) ou Recentes. Também dá para arrastar o arquivo para o ícone na barra de menus ou usar `open -a Ondo arquivo.mp4` no Terminal.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Text("Formatos: GIF, PNG animado, WebP, HEIC animado, MP4, MOV e M4V.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct DisplayTab: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section {
                Picker("Ajuste", selection: $model.fit) {
                    ForEach(FitMode.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Text(model.fit.detail + " Só muda algo visível quando a proporção do arquivo é diferente da tela.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Section {
                Described(detail: "Monitores com o mesmo arquivo mostram o mesmo quadro. Ao voltar de uma pausa, o monitor entra no ponto em que o outro está.") {
                    Toggle("Sincronizar monitores", isOn: $model.syncScreens)
                }
            }
            Section {
                Described(detail: "Põe um quadro parado do wallpaper como fundo do sistema. Ele aparece na tela de bloqueio, no login e no Mission Control, e o fundo antigo não aparece antes do Ondo abrir. Ao desligar, ou em Remover wallpaper, o fundo original volta.") {
                    Toggle("Tela de bloqueio", isOn: $model.lockScreen)
                }
                if model.lockScreen {
                    Text("Limites do macOS: só muda o Space atual de cada monitor, e a barra de menus pode continuar clara ou escura até você abrir o Mission Control.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct PausesTab: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section {
                Picker("Com app em foco", selection: $model.focusPause) {
                    ForEach(FocusPause.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Text(model.focusPause.detail)
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Section {
                Described(detail: "Pausa os monitores onde um app está tocando vídeo, como uma live, o YouTube ou uma chamada.") {
                    Toggle("Com vídeo tocando", isOn: $model.pauseOnVideo)
                }
                Described(detail: "Pausa todos os monitores enquanto algum app toca som sem vídeo (Spotify, Música, podcast). Alguns jogos e apps de chamada deixam o som sempre aberto e também contam.") {
                    Toggle("Com música tocando", isOn: $model.pauseOnMusic)
                }
                Described(detail: "Pausa enquanto o Mac está na bateria, para economizar carga.") {
                    Toggle("Na bateria", isOn: $model.pauseOnBattery)
                }
            }
            Section("Sempre pausa") {
                Text("Tela bloqueada, monitor ou Mac em repouso, protetor de tela, modo Pouca Energia e monitor coberto por janelas. Pausar e voltar desacelera e acelera suavemente.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
    }
}

private struct PerformanceTab: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section {
                Described(detail: "GIFs grandes ocupam centenas de MB, porque cada quadro fica guardado já decodificado. Com esta opção, o Ondo converte o GIF uma vez em vídeo HEVC, em segundo plano, e passa a tocar o vídeo com o decodificador do Mac: a memória cai para algumas dezenas de MB. O GIF aparece na hora e troca para o vídeo com um crossfade quando a conversão termina. GIFs pequenos não mudam.") {
                    Toggle("Otimizar GIFs grandes", isOn: $model.optimizeGIFs)
                }
            }
            Section("Cache") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Vídeos convertidos")
                        Text(ByteCountFormatter.string(fromByteCount: model.cacheBytes, countStyle: .file))
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Limpar cache") { model.clearCache() }.disabled(model.cacheBytes == 0)
                }
                Text("Vídeos sem uso há 30 dias são apagados sozinhos. Limpar não afeta o que está tocando agora.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Section("Economia automática") {
                Text("O Ondo para de desenhar quando nada aparece (monitor coberto, tela bloqueada, repouso) e só confere janelas e apps tocando mídia enquanto o wallpaper está tocando.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
    }
}

private struct AboutTab: View {
    private var version: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let short = info["CFBundleShortVersionString"] as? String ?? "?"
        let build = info["CFBundleVersion"] as? String ?? "?"
        return "Versão \(short) (\(build))"
    }

    var body: some View {
        VStack(spacing: 10) {
            Spacer()
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 112, height: 112)
            Text("Ondo").font(.system(size: 28, weight: .semibold, design: .rounded))
            Text("Wallpaper animado para macOS").foregroundStyle(.secondary)
            Text(version).font(.callout).foregroundStyle(.secondary)
            Link("Releases e novidades", destination: URL(string: "https://github.com/Ozix-3z/releases/releases")!)
                .padding(.top, 4)
            Spacer()
            Text("© 2026 Ozix").font(.caption).foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity)
        .padding()
    }
}
