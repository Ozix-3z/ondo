import Foundation

/// Log do Ondo: vai para o NSLog ("Ondo: …", que o smoke e o Console leem) e guarda as últimas linhas na memória,
/// para o "Copiar diagnóstico" da aba Sobre. Pode ser chamado de qualquer thread.
func ondoLog(_ format: String, _ args: CVarArg...) {
    let line = String(format: format, arguments: args)
    NSLog("Ondo: %@", line)
    RecentLog.shared.append(line)
}

final class RecentLog: @unchecked Sendable {
    static let shared = RecentLog()
    private let lock = NSLock()
    private var lines: [String] = []
    private let limit = 60
    private let time: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    func append(_ line: String) {
        lock.lock()
        defer { lock.unlock() }
        lines.append("\(time.string(from: Date())) \(line)") // i18n-ignore
        if lines.count > limit { lines.removeFirst(lines.count - limit) }
    }

    var all: [String] {
        lock.lock()
        defer { lock.unlock() }
        return lines
    }
}

/// Texto traduzido (Resources/<idioma>.lproj/Localizable.strings). A chave é o próprio texto em português.
/// Texto com valores: String(format: L("Carregando %@…"), nome). Conferido por scripts/strings.py --check no CI.
func L(_ key: String) -> String {
    NSLocalizedString(key, comment: "")
}
