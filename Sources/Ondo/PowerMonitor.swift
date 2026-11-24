import AppKit
import IOKit.ps

/// Junta todos os motivos de sistema para pausar (tela bloqueada, repouso, bateria…).
@MainActor
final class PowerMonitor: NSObject {
    var onChange: (() -> Void)?
    private(set) var reasons: Set<String> = []
    private(set) var onBattery = false
    /// Carga da bateria em % (nil sem bateria).
    private(set) var batteryLevel: Int?
    /// Mac esquentando (estado térmico sério ou crítico): o macOS já está reduzindo o desempenho.
    private(set) var thermalHot = false
    /// Acessibilidade › Tela › Reduzir movimento.
    private(set) var reduceMotion = false
    private var batterySource: CFRunLoopSource?

    // nome da notificação -> (motivo, ativa?)
    private let workspaceEvents: [Notification.Name: (String, Bool)] = [
        NSWorkspace.screensDidSleepNotification: ("display", true),
        NSWorkspace.screensDidWakeNotification: ("display", false),
        NSWorkspace.willSleepNotification: ("sleep", true),
        NSWorkspace.didWakeNotification: ("sleep", false),
        NSWorkspace.sessionDidResignActiveNotification: ("session", true),
        NSWorkspace.sessionDidBecomeActiveNotification: ("session", false),
    ]
    // Bloqueio de tela e protetor de tela não têm notificação no NSWorkspace.
    private let distributedEvents: [Notification.Name: (String, Bool)] = [
        Notification.Name("com.apple.screenIsLocked"): ("locked", true),
        Notification.Name("com.apple.screenIsUnlocked"): ("locked", false),
        Notification.Name("com.apple.screensaver.didstart"): ("screensaver", true),
        Notification.Name("com.apple.screensaver.didstop"): ("screensaver", false),
    ]

    func start() {
        let ws = NSWorkspace.shared.notificationCenter
        for name in workspaceEvents.keys {
            ws.addObserver(self, selector: #selector(handle), name: name, object: nil)
        }
        for name in distributedEvents.keys {
            DistributedNotificationCenter.default().addObserver(self, selector: #selector(handle), name: name, object: nil)
        }

        let context = Unmanaged.passUnretained(self).toOpaque()
        if let source = IOPSNotificationCreateRunLoopSource({ ctx in
            guard let ctx else { return }
            let monitor = Unmanaged<PowerMonitor>.fromOpaque(ctx).takeUnretainedValue()
            Task { @MainActor in monitor.refreshBattery() }
        }, context)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
            batterySource = source
        }
        refreshBattery()

        // Modo Pouca Energia: o usuário pediu economia, então pausa sempre (não depende de opção).
        NotificationCenter.default.addObserver(self, selector: #selector(powerStateChanged),
                                               name: .NSProcessInfoPowerStateDidChange, object: nil)
        refreshLowPower()
        NotificationCenter.default.addObserver(self, selector: #selector(thermalStateChanged),
                                               name: ProcessInfo.thermalStateDidChangeNotification, object: nil)
        refreshThermal()
        ws.addObserver(self, selector: #selector(refreshReduceMotion),
                       name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        refreshReduceMotion()
    }

    @objc private func refreshReduceMotion() {
        var on = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        // ONDO_FAKE_REDUCE_MOTION=1: só no teste automático (scripts/smoke.sh).
        if ProcessInfo.processInfo.environment["ONDO_SMOKE"] != nil,
           ProcessInfo.processInfo.environment["ONDO_FAKE_REDUCE_MOTION"] == "1" { on = true }
        guard on != reduceMotion else { return }
        reduceMotion = on
        ondoLog("reduce motion %@", on ? "on" : "off")
        onChange?()
    }

    /// Também chega fora da main thread.
    @objc nonisolated private func thermalStateChanged() {
        Task { @MainActor in self.refreshThermal() }
    }

    private func refreshThermal() {
        var state = ProcessInfo.processInfo.thermalState
        // ONDO_FAKE_THERMAL=serious: só no teste automático (scripts/smoke.sh), que não consegue esquentar o Mac.
        if ProcessInfo.processInfo.environment["ONDO_SMOKE"] != nil,
           ProcessInfo.processInfo.environment["ONDO_FAKE_THERMAL"] == "serious" { state = .serious }
        let hot = state == .serious || state == .critical
        guard hot != thermalHot else { return }
        thermalHot = hot
        ondoLog("thermal %@", hot ? "hot" : "ok")
        onChange?()
    }

    /// Essa notificação chega fora da main thread.
    @objc nonisolated private func powerStateChanged() {
        Task { @MainActor in self.refreshLowPower() }
    }

    private func refreshLowPower() {
        let on = ProcessInfo.processInfo.isLowPowerModeEnabled
        guard on != reasons.contains("lowpower") else { return }
        if on { reasons.insert("lowpower") } else { reasons.remove("lowpower") }
        ondoLog("lowpower %@", on ? "on" : "off")
        onChange?()
    }

    /// Texto do motivo para a linha de status do menu.
    static func title(_ reason: String) -> String {
        ["display": L("monitor em repouso"), "sleep": L("Mac em repouso"), "session": L("sessão inativa"),
         "locked": L("tela bloqueada"), "screensaver": L("protetor de tela"), "lowpower": L("modo Pouca Energia")][reason] ?? reason
    }

    @objc private func handle(_ note: Notification) {
        guard let (reason, active) = workspaceEvents[note.name] ?? distributedEvents[note.name] else { return }
        if active { reasons.insert(reason) } else { reasons.remove(reason) }
        ondoLog("%@ %@", reason, active ? "on" : "off")
        onChange?()
    }

    private func refreshBattery() {
        let snapshot = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        let type = IOPSGetProvidingPowerSourceType(snapshot)?.takeUnretainedValue() as String?
        let battery = type == kIOPMBatteryPowerKey
        let level = Self.batteryPercent(snapshot)
        guard battery != onBattery || level != batteryLevel else { return }
        onBattery = battery
        batteryLevel = level
        onChange?()
    }

    /// Carga somada das baterias internas, em %.
    private static func batteryPercent(_ snapshot: CFTypeRef) -> Int? {
        let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef] ?? []
        var current = 0, max = 0
        for source in sources {
            guard let d = IOPSGetPowerSourceDescription(snapshot, source)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let c = d[kIOPSCurrentCapacityKey] as? Int, let m = d[kIOPSMaxCapacityKey] as? Int, m > 0 else { continue }
            current += c
            max += m
        }
        return max > 0 ? current * 100 / max : nil
    }
}
