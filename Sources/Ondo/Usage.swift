import Foundation

/// Quanto o próprio Ondo gastou: CPU média e tempo pausado na última hora, e a memória agora.
/// Barato: uma amostra a cada 5 min (timer com folga) e leitura do getrusage na hora de mostrar.
/// A decodificação de vídeo roda no VTDecoderXPCService, do macOS, e não entra nesta conta.
@MainActor
final class UsageMonitor {
    private struct Sample {
        let date: Date
        let cpu: Double // segundos de CPU do processo até aqui
        let paused: Double // segundos pausado até aqui
    }

    struct Report {
        let minutes: Double // janela medida (até 60)
        let cpuPercent: Double // como no Monitor de Atividade (100% = um núcleo)
        let pausedPercent: Double
        let memoryMB: Double?
    }

    private var samples: [Sample] = []
    private var pausedTotal = 0.0
    private var pausedSince: Date?
    private var timer: Timer?

    func start() {
        samples = [Sample(date: Date(), cpu: Self.cpuSeconds(), paused: 0)]
        let t = Timer(timeInterval: 300, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.sample() } }
        t.tolerance = 60
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// Nada sendo desenhado (tudo pausado ou sem wallpaper).
    func setPaused(_ paused: Bool) {
        if paused, pausedSince == nil {
            pausedSince = Date()
        } else if !paused, let since = pausedSince {
            pausedTotal += Date().timeIntervalSince(since)
            pausedSince = nil
        }
    }

    private var pausedNow: Double { pausedTotal + (pausedSince.map { Date().timeIntervalSince($0) } ?? 0) }

    private func sample() {
        let now = Date()
        samples.append(Sample(date: now, cpu: Self.cpuSeconds(), paused: pausedNow))
        // Guarda a hora mais recente e uma amostra antes dela, para a janela fechar em 60 min.
        while samples.count > 2, samples[1].date < now.addingTimeInterval(-3600) { samples.removeFirst() }
    }

    func report() -> Report {
        let now = Date()
        let base = samples.last { $0.date <= now.addingTimeInterval(-3600) } ?? samples.first
            ?? Sample(date: now, cpu: 0, paused: 0)
        let span = max(1, now.timeIntervalSince(base.date))
        return Report(minutes: span / 60,
                      cpuPercent: (Self.cpuSeconds() - base.cpu) / span * 100,
                      pausedPercent: min(100, (pausedNow - base.paused) / span * 100),
                      memoryMB: Self.footprintMB())
    }

    static func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func seconds(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1_000_000 }
        return seconds(usage.ru_utime) + seconds(usage.ru_stime)
    }

    /// Memória como o Monitor de Atividade mostra (phys_footprint).
    static func footprintMB() -> Double? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : nil
    }
}
