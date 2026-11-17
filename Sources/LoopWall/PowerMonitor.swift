import AppKit
import IOKit.ps

/// Junta todos os motivos de sistema para pausar (tela bloqueada, repouso, bateria…).
@MainActor
final class PowerMonitor: NSObject {
    var onChange: (() -> Void)?
    private(set) var reasons: Set<String> = []
    private(set) var onBattery = false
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
    }

    /// Essa notificação chega fora da main thread.
    @objc nonisolated private func powerStateChanged() {
        Task { @MainActor in self.refreshLowPower() }
    }

    private func refreshLowPower() {
        let on = ProcessInfo.processInfo.isLowPowerModeEnabled
        guard on != reasons.contains("lowpower") else { return }
        if on { reasons.insert("lowpower") } else { reasons.remove("lowpower") }
        NSLog("LoopWall: lowpower %@", on ? "on" : "off")
        onChange?()
    }

    /// Texto do motivo para a linha de status do menu.
    static func title(_ reason: String) -> String {
        ["display": "monitor em repouso", "sleep": "Mac em repouso", "session": "sessão inativa",
         "locked": "tela bloqueada", "screensaver": "protetor de tela", "lowpower": "modo Pouca Energia"][reason] ?? reason
    }

    @objc private func handle(_ note: Notification) {
        guard let (reason, active) = workspaceEvents[note.name] ?? distributedEvents[note.name] else { return }
        if active { reasons.insert(reason) } else { reasons.remove(reason) }
        NSLog("LoopWall: %@ %@", reason, active ? "on" : "off")
        onChange?()
    }

    private func refreshBattery() {
        let snapshot = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        let type = IOPSGetProvidingPowerSourceType(snapshot)?.takeUnretainedValue() as String?
        let battery = type == kIOPMBatteryPowerKey
        guard battery != onBattery else { return }
        onBattery = battery
        onChange?()
    }
}
