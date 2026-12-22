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
            ws.addObserver(self, selector: #selector(refresh), name: name, object: nil)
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

    @objc func refresh() {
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
        let focused = FocusRules.frontScreens(of: Set([front].compactMap { $0 }).subtracting([me]), windows: list,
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
