import AppKit

Preferences.migrateFromLoopWall() // antes de qualquer leitura de preferência
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory) // redundante com LSUIElement, mas vale para o binário solto
    app.run()
}
