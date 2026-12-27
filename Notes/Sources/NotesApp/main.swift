import AppKit
import NotesUI

@MainActor
private func bootstrap() {
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    let delegate = NotesAppDelegate()
    app.delegate = delegate
    withExtendedLifetime(delegate) {
        app.run()
    }
}

bootstrap()
