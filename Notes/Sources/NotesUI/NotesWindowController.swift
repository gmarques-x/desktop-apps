import AppKit
import SwiftUI

@MainActor
public final class NotesWindowController: NSWindowController, NSWindowDelegate {
    public let store: NotesWorkspaceStore
    private let themeMonitor: NotesThemeMonitor
    private var onCloseCallback: ((NotesWindowController) -> Void)?

    public init(
        store: NotesWorkspaceStore,
        themeMonitor: NotesThemeMonitor,
        onClose: ((NotesWindowController) -> Void)? = nil
    ) {
        self.store = store
        self.themeMonitor = themeMonitor
        self.onCloseCallback = onClose

        let hosting = NSHostingController(rootView: NotesRootView(store: store, themeMonitor: themeMonitor))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1120, height: 720),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Notes"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = false
        window.minSize = NSSize(width: 780, height: 500)
        window.contentViewController = hosting
        window.setFrameAutosaveName("NotesMainWindow")
        window.center()

        super.init(window: window)
        window.delegate = self
        applyTheme(themeMonitor.palette)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func applyTheme(_ palette: NotesThemePalette) {
        window?.appearance = palette.nsAppearance
        window?.backgroundColor = palette.nsBgDimColor
    }

    public func windowShouldClose(_ sender: NSWindow) -> Bool {
        store.flushPendingSaves()
        return true
    }

    public func windowWillClose(_ notification: Notification) {
        store.flushPendingSaves()
        onCloseCallback?(self)
    }
}
