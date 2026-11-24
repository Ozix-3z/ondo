import AppKit
import ServiceManagement
import SwiftUI

/// Boas-vindas na primeira abertura: escolher o wallpaper (arquivo ou pasta), Abrir no login e onde o Ondo fica.
/// Aparece uma vez só (Preferences.welcomed). Criada sob demanda e liberada ao fechar, como as Preferências.
@MainActor
final class WelcomeWindowController: NSObject, NSWindowDelegate {
    private let window: NSWindow
    var onClose: (() -> Void)?

    init(app: AppDelegate) {
        let model = WelcomeModel(app: app)
        window = NSWindow(contentViewController: NSHostingController(rootView: WelcomeView(model: model)))
        super.init()
        model.close = { [weak self] in self?.window.performClose(nil) }
        window.title = L("Bem-vindo ao Ondo")
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
    }

    func show() {
        if #available(macOS 14.0, *) { NSApp.activate() } else { NSApp.activate(ignoringOtherApps: true) }
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        Preferences.welcomed = true
        DispatchQueue.main.async { [onClose] in onClose?() }
    }
}

@MainActor
final class WelcomeModel: ObservableObject {
    private unowned let app: AppDelegate
    var close: (() -> Void)?
    @Published private(set) var chosen: String?
    @Published private(set) var loginOn = SMAppService.mainApp.status == .enabled

    init(app: AppDelegate) { self.app = app }

    func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = StatusMenu.fileTypes
        guard panel.runModal() == .OK, let url = panel.url else { return }
        app.open(url)
        chosen = url.lastPathComponent
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = L("Usar esta pasta")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        app.collection.setFolder(url)
        let count = app.collection.files().count
        chosen = String(format: L("Pasta %@ (%@)"), url.lastPathComponent,
                        count == 1 ? L("1 arquivo") : String(format: L("%d arquivos"), count))
    }

    func setLogin(_ on: Bool) {
        let service = SMAppService.mainApp
        do {
            if on { try service.register() } else { try service.unregister() }
        } catch {
            app.showError(L("Não foi possível alterar \"Abrir no login\""), error)
        }
        loginOn = service.status == .enabled
    }
}

private struct WelcomeView: View {
    @ObservedObject var model: WelcomeModel

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 6) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96)
                    .shadow(color: .black.opacity(0.25), radius: 10, y: 5)
                Text("Bem-vindo ao Ondo").font(.system(size: 26, weight: .semibold, design: .rounded))
                Text("Wallpaper animado na sua mesa, leve e sem atrapalhar.").foregroundStyle(.secondary)
            }
            .padding(.top, 40)
            .padding(.bottom, 22)

            VStack(spacing: 12) {
                Step(number: 1, title: "Escolha um wallpaper",
                     text: model.chosen.map { "✓ " + $0 } ?? "Um GIF, vídeo ou imagem animada. Ou uma pasta, que troca sozinha.") {
                    HStack {
                        Button("Escolher arquivo…") { model.chooseFile() }
                            .buttonStyle(.borderedProminent)
                        Button("Escolher uma pasta…") { model.chooseFolder() }
                    }
                }
                Step(number: 2, title: "Abrir no login", text: "Começa a tocar assim que você entra no Mac.") {
                    Toggle("", isOn: Binding(get: { model.loginOn }, set: { model.setLogin($0) }))
                        .labelsHidden().toggleStyle(.switch)
                }
                Step(number: 3, title: "O Ondo fica na barra de menus",
                     text: "No canto de cima, à direita. Clique nele para trocar o wallpaper, pausar ou abrir as Preferências.") {
                    Image(nsImage: StatusMenu.menuGlyph).renderingMode(.template).foregroundStyle(.primary)
                        .padding(6).background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.15)))
                }
            }
            .padding(.horizontal, 28)

            Spacer(minLength: 20)
            Button("Pronto") { model.close?() }
                .keyboardShortcut(.defaultAction)
                .controlSize(.large)
                .padding(.bottom, 26)
        }
        .frame(width: 480, height: 560)
        .background(Color(nsColor: .windowBackgroundColor).ignoresSafeArea())
        .ignoresSafeArea()
    }
}

private struct Step<Control: View>: View {
    let number: Int
    let title: String
    let text: String
    @ViewBuilder let control: Control

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)") // i18n-ignore
                .font(.system(size: 13, weight: .bold, design: .rounded)).foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(Circle().fill(Color.accentColor))
            VStack(alignment: .leading, spacing: 8) {
                Text(L(title)).font(.headline)
                Text(L(text)).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                control
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.secondary.opacity(0.08)))
    }
}
