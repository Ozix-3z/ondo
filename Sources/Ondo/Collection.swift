import AppKit
import UniformTypeIdentifiers

/// Coleção: uma pasta de wallpapers que troca sozinha, a cada intervalo ou ao longo do dia.
/// Vale para "todos os monitores"; monitores com arquivo próprio ficam fixos.
/// Troca com o crossfade de sempre (AppDelegate.open) e não entra nos Recentes.
/// Durante uma pausa global (tela bloqueada, repouso, Mac quente…) não troca: troca ao voltar, se a vez já passou.
@MainActor
final class CollectionRotator {
    private unowned let app: AppDelegate
    private var folder: URL? // com acesso security-scoped aberto
    private var timer: Timer?
    private var pending = false // a vez chegou durante uma pausa
    private var paused = false

    init(app: AppDelegate) { self.app = app }

    var folderURL: URL? { folder }
    var isActive: Bool { Preferences.collectionMode != .off && folder != nil }

    /// Intervalo em segundos. ONDO_COLLECTION_SECONDS só vale no teste automático (scripts/smoke.sh).
    private var interval: TimeInterval {
        if ProcessInfo.processInfo.environment["ONDO_SMOKE"] != nil,
           let s = ProcessInfo.processInfo.environment["ONDO_COLLECTION_SECONDS"].flatMap(Double.init) { return s }
        return TimeInterval(Preferences.collectionInterval.rawValue * 60)
    }

    // MARK: - Pasta e arquivos

    /// Abre a pasta salva e agenda a próxima troca. Chamado no launch e quando uma opção muda.
    func start() {
        // ONDO_COLLECTION_FOLDER: só no teste automático (scripts/smoke.sh), que não tem como escolher a pasta no painel.
        if ProcessInfo.processInfo.environment["ONDO_SMOKE"] != nil,
           let path = ProcessInfo.processInfo.environment["ONDO_COLLECTION_FOLDER"] {
            return setFolder(URL(fileURLWithPath: path))
        }
        if folder == nil, let data = Preferences.collectionFolderBookmark {
            var stale = false
            if let url = try? Preferences.resolve(data, stale: &stale) {
                _ = url.startAccessingSecurityScopedResource()
                folder = url
                if stale { Preferences.collectionFolderBookmark = Preferences.bookmark(url) }
            }
        }
        reschedule(applyNow: true)
    }

    func setFolder(_ url: URL?) {
        folder?.stopAccessingSecurityScopedResource()
        folder = url
        Preferences.collectionFolderBookmark = url.flatMap(Preferences.bookmark)
        Preferences.collectionIndex = 0
        Preferences.collectionLastSwitch = nil
        if let url {
            _ = url.startAccessingSecurityScopedResource()
            if Preferences.collectionMode == .off { Preferences.collectionMode = .interval }
        }
        reschedule(applyNow: true)
    }

    /// Arquivos aceitos da pasta (sem subpastas), por nome ou embaralhados de um jeito fixo no dia.
    func files() -> [URL] {
        guard let folder else { return [] }
        let all = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil,
                                                                 options: [.skipsHiddenFiles])) ?? []
        var list = all.filter { url in
            guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
            return StatusMenu.fileTypes.contains { type.conforms(to: $0) }
        }
        .map(\.standardizedFileURL)
        .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        if Preferences.collectionShuffle { list = Self.shuffled(list, seed: Self.today) }
        return list
    }

    /// Embaralhamento estável (a mesma ordem o dia todo, para "Próximo" não repetir).
    private static func shuffled(_ list: [URL], seed: Int) -> [URL] {
        var state = UInt64(truncatingIfNeeded: seed) &* 6364136223846793005 &+ 1442695040888963407
        var result = list
        for i in stride(from: result.count - 1, to: 0, by: -1) {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            result.swapAt(i, Int((state >> 33) % UInt64(i + 1)))
        }
        return result
    }

    private static var today: Int { Calendar.current.ordinality(of: .day, in: .era, for: Date()) ?? 0 }

    /// "3 de 12" (posição do arquivo tocando agora), se a coleção estiver ativa.
    var position: (index: Int, count: Int, file: URL)? {
        guard isActive else { return nil }
        let list = files()
        guard !list.isEmpty else { return nil }
        let i = currentIndex(count: list.count)
        return (i, list.count, list[i])
    }

    private func currentIndex(count: Int) -> Int {
        switch Preferences.collectionMode {
        case .dayParts:
            let start = Calendar.current.startOfDay(for: Date())
            let part = 86_400 / Double(count)
            return min(count - 1, Int(Date().timeIntervalSince(start) / part))
        default:
            return ((Preferences.collectionIndex % count) + count) % count
        }
    }

    // MARK: - Trocas

    /// Próximo arquivo agora ("Próximo da coleção" no menu e nas Preferências).
    func next() {
        guard isActive else { return }
        let list = files()
        guard !list.isEmpty else { return }
        if Preferences.collectionMode == .dayParts {
            // Ao longo do dia não tem "próximo": pula para o seguinte só até a próxima parte do dia.
            let i = (currentIndex(count: list.count) + 1) % list.count
            show(list[i])
        } else {
            Preferences.collectionIndex = (currentIndex(count: list.count) + 1) % list.count
            Preferences.collectionLastSwitch = Date()
            show(list[Preferences.collectionIndex])
        }
        reschedule(applyNow: false)
    }

    /// Pausa global começou ou terminou (AppDelegate.updateWatching).
    func setPaused(_ paused: Bool) {
        guard paused != self.paused else { return }
        self.paused = paused
        if !paused && pending {
            pending = false
            due()
        }
    }

    /// Escolheram um arquivo à mão para todos os monitores: a coleção desliga.
    func stopForManualChoice() {
        guard Preferences.collectionMode != .off else { return }
        Preferences.collectionMode = .off
        NSLog("Ondo: coleção desligada (arquivo escolhido à mão)")
        reschedule(applyNow: false)
    }

    /// Agenda o próximo disparo. `applyNow`: mostra já o arquivo da vez (launch, pasta ou modo novos).
    func reschedule(applyNow: Bool) {
        timer?.invalidate()
        timer = nil
        pending = false
        guard isActive else { return }
        let list = files()
        guard !list.isEmpty else { return }

        let fireIn: TimeInterval
        switch Preferences.collectionMode {
        case .dayParts:
            let start = Calendar.current.startOfDay(for: Date())
            let part = 86_400 / Double(list.count)
            let elapsed = Date().timeIntervalSince(start)
            fireIn = max(1, (Double(Int(elapsed / part)) + 1) * part - elapsed)
            if applyNow { show(list[currentIndex(count: list.count)]) }
        default:
            let last = Preferences.collectionLastSwitch
            if applyNow, last == nil || app.defaultFile == nil {
                Preferences.collectionLastSwitch = Date()
                show(list[currentIndex(count: list.count)])
            }
            let since = Date().timeIntervalSince(Preferences.collectionLastSwitch ?? Date())
            fireIn = max(1, interval - since) // já passou da vez (app fechado): troca em 1 s
        }
        let t = Timer(timeInterval: fireIn, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.due() }
        }
        t.tolerance = min(60, fireIn * 0.1) // o macOS agrupa disparos: menos acordadas da CPU
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func due() {
        guard isActive else { return }
        if paused { pending = true; return }
        if Preferences.collectionMode == .dayParts {
            reschedule(applyNow: true)
        } else {
            next()
        }
    }

    private func show(_ url: URL) {
        guard app.defaultFile != url else { return }
        NSLog("Ondo: coleção -> %@", url.lastPathComponent)
        app.open(url, fromCollection: true)
    }
}
