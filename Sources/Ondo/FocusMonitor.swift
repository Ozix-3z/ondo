import AppKit
import IOKit.pwr_mgt

/// Descobre em quais monitores o app em foco tem janela, em quais tem janela de um app tocando vídeo,
/// e se algum app está tocando som sem vídeo (música).
@MainActor
final class FocusMonitor: NSObject {
    var onChange: (() -> Void)?
    /// Monitores onde o app em foco está na frente, e onde há janela de app tocando vídeo, com o app responsável.
    private(set) var focusedScreens: [(frame: CGRect, pid: Int32)] = []
    private(set) var videoScreens: [(frame: CGRect, pid: Int32)] = []
    var focusedScreenFrames: [CGRect] { focusedScreens.map(\.frame) }
    var videoScreenFrames: [CGRect] { videoScreens.map(\.frame) }

    /// Nome do app responsável por pausar o monitor `frame` (para a linha de status).
    func focusedApp(on frame: CGRect) -> String? { appName(focusedScreens.first { $0.frame == frame }?.pid) }
    func videoApp(on frame: CGRect) -> String? { appName(videoScreens.first { $0.frame == frame }?.pid) }
    private func appName(_ pid: Int32?) -> String? { pid.flatMap { NSRunningApplication(processIdentifier: $0)?.localizedName } }
    private(set) var musicPlaying = false
    private var timer: Timer?

    func start() {
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification,
                     NSWorkspace.didHideApplicationNotification, NSWorkspace.didUnhideApplicationNotification,
                     NSWorkspace.didTerminateApplicationNotification] {
            ws.addObserver(self, selector: #selector(refreshSoon), name: name, object: nil)
        }
    }

    /// O que as pausas ligadas precisam consultar (AppDelegate.updateWatching): só isso roda a cada 2 s.
    var needsWindows = true // foco ou vídeo: CGWindowListCopyWindowInfo
    var needsPlayback = true // vídeo ou música: IOPMCopyAssertionsByProcess

    var isEnabled = false {
        didSet {
            timer?.invalidate()
            timer = nil
            if isEnabled {
                // ponytail: polling leve (2 s) pega janela movida/fechada/minimizada sem pedir permissão de
                // Acessibilidade; um AXObserver deixaria instantâneo, mas exige essa permissão.
                let t = Timer(timeInterval: 2, target: self, selector: #selector(refresh), userInfo: nil, repeats: true)
                t.tolerance = 1.5 // folga para o macOS agrupar as acordadas com as de outros apps
                RunLoop.main.add(t, forMode: .common)
                timer = t
            }
            refresh()
        }
    }

    private var pendingRefresh: DispatchWorkItem?

    /// Trocas de app chegam em rajada (o Steam alterna o foco entre ele e o "Steam Helper" várias vezes por
    /// segundo): espera a poeira baixar antes de olhar, em vez de pausar e voltar a cada aviso.
    @objc private func refreshSoon() {
        pendingRefresh?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.refresh() }
        pendingRefresh = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    @objc func refresh() {
        pendingRefresh?.cancel()
        pendingRefresh = nil
        let me = ProcessInfo.processInfo.processIdentifier
        let windows = isEnabled && needsWindows
            ? CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
            : []
        // Sem a permissão de Acessibilidade não dá para saber qual janela recebe os cliques. Conta o monitor em que
        // a janela mais à frente é do app em foco (FocusRules.frontScreens): uma janela dele escondida atrás de outras,
        // como a do Finder quando você clica na mesa, não pausa.
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let list = Self.windows(windows)
        let screens = NSScreen.screens.map(\.frame)
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let focused = FocusRules.frontScreens(of: Self.family(of: front, among: list).subtracting([me]), windows: list,
                                              screens: screens, primaryHeight: primaryHeight)
        let (videoPIDs, soundPIDs) = isEnabled && needsPlayback ? Self.playing() : ([], [])
        let video = FocusRules.screens(of: videoPIDs.subtracting([me]), windows: list, screens: screens,
                                       primaryHeight: primaryHeight)
        let music = !soundPIDs.subtracting(videoPIDs).subtracting([me]).isEmpty
        func same(_ a: [(frame: CGRect, pid: Int32)], _ b: [(frame: CGRect, pid: Int32)]) -> Bool {
            a.count == b.count && zip(a, b).allSatisfy { $0.frame == $1.frame && $0.pid == $1.pid }
        }
        guard !same(focused, focusedScreens) || !same(video, videoScreens) || music != musicPlaying else { return }
        focusedScreens = focused
        videoScreens = video
        musicPlaying = music
        onChange?()
    }

    /// Quem está tocando, pelas travas de energia (não exige permissão):
    /// - vídeo: navegadores e players impedem a tela de apagar enquanto o vídeo roda ("Video Wake Lock" no Chrome);
    /// - som: o coreaudiod segura uma trava "…:output…" em nome de cada processo com saída de áudio ativa.
    ///   Quem toca costuma ser um processo auxiliar (ex.: "Google Chrome Helper"); conta o app pai.
    private static func playing() -> (video: Set<pid_t>, sound: Set<pid_t>) {
        var byProcess: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&byProcess) == kIOReturnSuccess,
              let dict = byProcess?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return ([], []) }
        var video = Set<pid_t>(), sound = Set<pid_t>()
        for (pid, assertions) in dict {
            for a in assertions {
                let type = a[kIOPMAssertionTypeKey] as? String
                if type == kIOPMAssertionTypeNoDisplaySleep || type == kIOPMAssertPreventUserIdleDisplaySleep {
                    video.insert(pid.int32Value)
                }
                if (a[kIOPMAssertionNameKey] as? String)?.contains(":output") == true, // i18n-ignore
                   let owner = (a["AssertionOnBehalfOfPID"] as? NSNumber)?.int32Value { // i18n-ignore
                    sound.insert(appPID(of: owner))
                }
            }
        }
        return (video, sound)
    }

    /// Sobe pelos processos pais até achar um app (o auxiliar de áudio não é um app).
    private static func appPID(of pid: pid_t) -> pid_t {
        var current = pid
        for _ in 0..<4 where NSRunningApplication(processIdentifier: current)?.bundleURL?.pathExtension != "app" {
            var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.size
            var mib = [CTL_KERN, KERN_PROC, KERN_PROC_PID, current]
            guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, info.kp_eproc.e_ppid > 1 else { break }
            current = info.kp_eproc.e_ppid
        }
        return current
    }

    /// O app em foco e os processos auxiliares dele (ex.: "Steam Helper" dentro do Steam.app), que às vezes são
    /// os donos das janelas ou recebem o foco no lugar do app. Sem isso o Steam pausava e voltava sem parar.
    private static func family(of front: pid_t?, among windows: [FocusRules.Window]) -> Set<pid_t> {
        guard let front else { return [] }
        let root = rootProcess(front), app = outerApp(front)
        var pids: Set<pid_t> = [front]
        for pid in Set(windows.map(\.pid)) where rootProcess(pid) == root || (app != nil && outerApp(pid) == app) {
            pids.insert(pid)
        }
        return pids
    }

    /// Processo mais alto antes do launchd: o auxiliar é filho do app que o abriu.
    private static func rootProcess(_ pid: pid_t) -> pid_t {
        var current = pid
        for _ in 0..<4 {
            var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.size
            var mib = [CTL_KERN, KERN_PROC, KERN_PROC_PID, current]
            guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, info.kp_eproc.e_ppid > 1 else { break }
            current = info.kp_eproc.e_ppid
        }
        return current
    }

    /// Caminho do .app mais de fora que contém o processo (o auxiliar fica dentro do bundle do app).
    private static func outerApp(_ pid: pid_t) -> String? {
        guard let path = NSRunningApplication(processIdentifier: pid)?.bundleURL.map({ $0.path + "/" }),
              let range = path.range(of: ".app/", options: .caseInsensitive) else { return nil } // i18n-ignore
        return String(path[..<range.lowerBound])
    }

    /// Janelas do CGWindowList no formato das regras (FocusRules), na mesma ordem (da frente para trás).
    /// Posição e PID não exigem permissão de Gravação de Tela.
    private static func windows(_ raw: [[String: Any]]) -> [FocusRules.Window] {
        raw.compactMap { w in
            guard let pid = w[kCGWindowOwnerPID as String] as? pid_t,
                  let dict = w[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: dict) else { return nil }
            return FocusRules.Window(pid: pid, layer: w[kCGWindowLayer as String] as? Int ?? 0,
                                     alpha: w[kCGWindowAlpha as String] as? Double ?? 1, bounds: rect)
        }
    }
}
