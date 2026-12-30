import AppKit
import SwiftUI

@MainActor
public final class NotesWindowController: NSWindowController, NSWindowDelegate {
    public private(set) var store: NotesWorkspaceStore
    private let themeMonitor: NotesThemeMonitor
    private var onCloseCallback: ((NotesWindowController) -> Void)?
    private var didConfirmDiscardOnClose: Bool = false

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
        window.minSize = NSSize(
            width: NotesChromeMetrics.minWindowWidth,
            height: NotesChromeMetrics.minWindowHeight
        )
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

    public func replaceStore(_ newStore: NotesWorkspaceStore) {
        self.store = newStore
        self.didConfirmDiscardOnClose = false

        let previousFrame = window?.frame
        window?.makeFirstResponder(nil)
        let hosting = NSHostingController(rootView: NotesRootView(store: newStore, themeMonitor: themeMonitor))
        window?.contentViewController = hosting
        if let previousFrame {
            window?.setFrame(previousFrame, display: true)
        }
        applyTheme(themeMonitor.palette)
    }

    public func windowShouldClose(_ sender: NSWindow) -> Bool {
        didConfirmDiscardOnClose = false
        store.flushPendingSaves()

        let hasExternalConflict = store.externalConflictDetected
        let hasUnsavedPage = store.isPageDirty

        guard hasExternalConflict || hasUnsavedPage else {
            return true
        }

        let alert = NSAlert()
        alert.alertStyle = .warning
        if hasExternalConflict {
            alert.messageText = "The current page has an unresolved disk conflict."
            alert.informativeText = "Changes on disk conflict with your local edits. Closing now will discard your unsaved changes."
        } else {
            alert.messageText = "Your current page has unsaved changes."
            if let error = store.alertErrorMessage, !error.isEmpty {
                alert.informativeText = "Saving failed: \(error) Closing now will discard your unsaved changes."
            } else {
                alert.informativeText = "Pending changes could not be saved. Closing now will discard your unsaved changes."
            }
        }
        alert.addButton(withTitle: "Cancel")
        let closeButton = alert.addButton(withTitle: "Close Without Saving")
        closeButton.hasDestructiveAction = true

        if alert.runModal() == .alertSecondButtonReturn {
            didConfirmDiscardOnClose = true
            store.isPageDirty = false
            store.externalConflictDetected = false
            return true
        }
        return false
    }

    public func windowWillClose(_ notification: Notification) {
        if !didConfirmDiscardOnClose {
            store.flushPendingSaves()
        }
        onCloseCallback?(self)
    }
}
