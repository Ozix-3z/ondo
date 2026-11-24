import AppKit
import IOKit.pwr_mgt

/// Descobre em quais monitores o app em foco tem janela, em quais tem janela de um app tocando vídeo,
/// e se algum app está tocando som sem vídeo (música).
@MainActor
final class FocusMonitor: NSObject {
    var onChange: (() -> Void)?
    private(set) var focusedScreenFrames: [CGRect] = []
    private(set) var videoScreenFrames: [CGRect] = []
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

    var isEnabled = false {
        didSet {
            timer?.invalidate()
            timer = nil
            if isEnabled {
                // ponytail: polling leve (2 s) pega janela movida/fechada/minimizada sem pedir permissão de
                // Acessibilidade; um AXObserver deixaria instantâneo, mas exige essa permissão.
                let t = Timer(timeInterval: 2, target: self, selector: #selector(refresh), userInfo: nil, repeats: true)
                t.tolerance = 1
                RunLoop.main.add(t, forMode: .common)
                timer = t
            }
            refresh()
        }
    }

    @objc func refresh() {
        let me = ProcessInfo.processInfo.processIdentifier
        let windows = isEnabled ? CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? [] : []
        // Não dá para saber qual janela do app em foco recebe os cliques sem a permissão de Acessibilidade, e a
        // ordem da lista não ajuda (uma janela em tela cheia num monitor vem sempre na frente das do outro).
        // Então conta todos os monitores em que o app aparece.
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let focused = screens(of: Set([front].compactMap { $0 }).subtracting([me]), in: windows)
        let (videoPIDs, soundPIDs) = isEnabled ? Self.playing() : ([], [])
        let video = screens(of: videoPIDs.subtracting([me]), in: windows)
        let music = !soundPIDs.subtracting(videoPIDs).subtracting([me]).isEmpty
        guard focused != focusedScreenFrames || video != videoScreenFrames || music != musicPlaying else { return }
        focusedScreenFrames = focused
        videoScreenFrames = video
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

    /// Monitores com janela normal desses apps. Posição e PID não exigem permissão de Gravação de Tela.
    private func screens(of pids: Set<pid_t>, in windows: [[String: Any]]) -> [CGRect] {
        guard !pids.isEmpty, let primary = NSScreen.screens.first else { return [] }
        var frames: [CGRect] = []
        for w in windows {
            guard let pid = w[kCGWindowOwnerPID as String] as? pid_t, pids.contains(pid),
                  w[kCGWindowLayer as String] as? Int == 0,
                  (w[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let dict = w[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: dict),
                  rect.width > 100, rect.height > 100
            else { continue }
            // Coordenadas do CGWindowList têm origem no topo da tela principal; as do NSScreen, embaixo.
            // Janela fora de todas as telas é a miniatura do Stage Manager: não conta.
            let flipped = CGRect(x: rect.minX, y: primary.frame.height - rect.maxY, width: rect.width, height: rect.height)
            func overlap(_ s: NSScreen) -> CGFloat {
                let i = s.frame.intersection(flipped)
                return i.isNull ? 0 : i.width * i.height
            }
            if let screen = NSScreen.screens.max(by: { overlap($0) < overlap($1) }), overlap(screen) > 0,
               !frames.contains(screen.frame) {
                frames.append(screen.frame)
            }
        }
        return frames.sorted { ($0.minX, $0.minY) < ($1.minX, $1.minY) }
    }
}
