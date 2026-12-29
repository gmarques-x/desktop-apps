import AppKit
import NotesCore

@MainActor
public final class NotesAppDelegate: NSObject, NSApplicationDelegate {
    private let themeMonitor = NotesThemeMonitor()
    private var store: NotesWorkspaceStore?
    private var windowController: NotesWindowController?

    public override init() {
        super.init()
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        let store = NotesWorkspaceStore()
        self.store = store

        let wc = NotesWindowController(store: store, themeMonitor: themeMonitor) { [weak self] _ in
            self?.windowController = nil
        }
        self.windowController = wc

        themeMonitor.onPaletteChanged = { [weak wc] palette in
            wc?.applyTheme(palette)
        }
        themeMonitor.startWatching()

        installMainMenu()
        wc.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    public func applicationWillTerminate(_ notification: Notification) {
        store?.flushPendingSaves()
        store?.stopWatcher()
        themeMonitor.stopWatching()
    }

    private func installMainMenu() {
        let fileMenuItem = NSMenuItem()
        let fileMenu = NSMenu(title: "File")

        let newPage = NSMenuItem(title: "New Page", action: #selector(handleNewPage), keyEquivalent: "n")
        newPage.target = self
        fileMenu.addItem(newPage)

        let newBook = NSMenuItem(title: "New Book…", action: #selector(handleNewBook), keyEquivalent: "n")
        newBook.keyEquivalentModifierMask = [.command, .shift]
        newBook.target = self
        fileMenu.addItem(newBook)

        let newDiagram = NSMenuItem(title: "New Diagram…", action: #selector(handleNewDiagram), keyEquivalent: "")
        newDiagram.target = self
        fileMenu.addItem(newDiagram)

        fileMenu.addItem(.separator())

        let saveItem = NSMenuItem(title: "Save", action: #selector(handleSave), keyEquivalent: "s")
        saveItem.target = self
        fileMenu.addItem(saveItem)

        let exportSVG = NSMenuItem(title: "Export Diagram as SVG…", action: #selector(handleExportSVG), keyEquivalent: "")
        exportSVG.target = self
        fileMenu.addItem(exportSVG)

        fileMenu.addItem(.separator())

        let reveal = NSMenuItem(title: "Reveal in Finder", action: #selector(handleReveal), keyEquivalent: "")
        reveal.target = self
        fileMenu.addItem(reveal)

        fileMenuItem.submenu = fileMenu

        // Edit trailing items
        let findItem = NSMenuItem(title: "Find in Page", action: #selector(handleFindInPage), keyEquivalent: "f")
        findItem.target = self

        let quickOpen = NSMenuItem(title: "Quick Search Notes", action: #selector(handleQuickSearch), keyEquivalent: "p")
        quickOpen.target = self

        let formatMenuItem = NSMenuItem()
        let formatMenu = NSMenu(title: "Format")
        let bold = NSMenuItem(title: "Bold", action: #selector(handleBold), keyEquivalent: "b")
        bold.target = self
        let italic = NSMenuItem(title: "Italic", action: #selector(handleItalic), keyEquivalent: "i")
        italic.target = self
        let code = NSMenuItem(title: "Inline Code", action: #selector(handleInlineCode), keyEquivalent: "e")
        code.target = self
        let strike = NSMenuItem(title: "Strikethrough", action: #selector(handleStrikethrough), keyEquivalent: "x")
        strike.keyEquivalentModifierMask = [.command, .shift]
        strike.target = self
        let link = NSMenuItem(title: "Insert Link…", action: #selector(handleLink), keyEquivalent: "k")
        link.target = self
        formatMenu.items = [bold, italic, code, strike, .separator(), link]
        formatMenuItem.submenu = formatMenu

        // View menu
        let viewMenuItem = NSMenuItem()
        let viewMenu = NSMenu(title: "View")
        let sidebar = NSMenuItem(title: "Toggle Sidebar", action: #selector(handleToggleSidebar), keyEquivalent: "s")
        sidebar.keyEquivalentModifierMask = [.command, .option]
        sidebar.target = self
        let focus = NSMenuItem(title: "Toggle Focus Mode", action: #selector(handleFocusMode), keyEquivalent: "f")
        focus.keyEquivalentModifierMask = [.command, .shift]
        focus.target = self
        let maxDiag = NSMenuItem(title: "Maximize / Restore Diagram", action: #selector(handleToggleMaximizeDiagram), keyEquivalent: "m")
        maxDiag.keyEquivalentModifierMask = [.command, .shift]
        maxDiag.target = self
        let zoomIn = NSMenuItem(title: "Zoom In Diagram", action: #selector(handleZoomIn), keyEquivalent: "=")
        zoomIn.target = self
        let zoomOut = NSMenuItem(title: "Zoom Out Diagram", action: #selector(handleZoomOut), keyEquivalent: "-")
        zoomOut.target = self
        let zoomReset = NSMenuItem(title: "Actual Size", action: #selector(handleZoomReset), keyEquivalent: "0")
        zoomReset.target = self
        viewMenu.items = [sidebar, focus, maxDiag, .separator(), zoomIn, zoomOut, zoomReset]
        viewMenuItem.submenu = viewMenu

        let menu = DotfilesMainMenu.build(
            appName: "Notes",
            leadingMenus: [fileMenuItem],
            editTrailingItems: [findItem, quickOpen],
            trailingMenus: [formatMenuItem, viewMenuItem]
        )
        // Route Undo / Redo / Paste through NotesAppDelegate so diagram, page undo, and image paste work consistently.
        if let editMenu = menu.items.first(where: { $0.submenu?.title == "Edit" })?.submenu {
            for item in editMenu.items {
                if item.title == "Undo" {
                    item.action = #selector(handleUndo)
                    item.target = self
                } else if item.title == "Redo" {
                    item.action = #selector(handleRedo)
                    item.target = self
                } else if item.title == "Paste" {
                    item.action = #selector(handlePaste)
                    item.target = self
                }
            }
        }
        NSApp.mainMenu = menu
        if let windowMenu = menu.items.last?.submenu {
            NSApp.windowsMenu = windowMenu
        }
    }

    @objc private func handleUndo() {
        guard let store else { return }
        if case .maximizedDiagram = store.activeMode {
            store.activeDiagramUndoAction?()
        } else if let textView = NSApp.keyWindow?.firstResponder as? NSTextView, !(textView is BlockNSTextView), textView.allowsUndo {
            textView.undoManager?.undo()
        } else if case .page = store.activeMode {
            store.undoActivePage()
        }
    }

    @objc private func handleRedo() {
        guard let store else { return }
        if case .maximizedDiagram = store.activeMode {
            store.activeDiagramRedoAction?()
        } else if let textView = NSApp.keyWindow?.firstResponder as? NSTextView, !(textView is BlockNSTextView), textView.allowsUndo {
            textView.undoManager?.redo()
        } else if case .page = store.activeMode {
            store.redoActivePage()
        }
    }

    @objc private func handlePaste() {
        if let textView = NSApp.keyWindow?.firstResponder as? NSTextView {
            textView.paste(nil)
            return
        }
        if let store,
           case .page = store.activeMode,
           store.inlinePrompt == nil,
           store.pendingMove == nil,
           store.pendingDelete == nil,
           store.alertErrorMessage == nil,
           store.activePagePasteImageAction?() == true {
            return
        }
        NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil)
    }

    @objc private func handleNewPage() { store?.createPageInActiveContext() }
    @objc private func handleNewBook() { store?.promptNewBook() }
    @objc private func handleNewDiagram() { store?.createDiagramInActiveContext() }
    @objc private func handleSave() {
        guard let store else { return }
        if case .maximizedDiagram = store.activeMode {
            store.activeDiagramSaveAction?()
        } else {
            store.saveActivePageImmediately()
        }
    }
    @objc private func handleExportSVG() { store?.activeDiagramExportSVGAction?() }
    @objc private func handleReveal() {
        if let url = store?.selectedEntry?.url {
            store?.revealInFinder(url)
        } else if let root = store?.library.rootURL {
            store?.revealInFinder(root)
        }
    }
    @objc private func handleFindInPage() { store?.togglePageFind() }
    @objc private func handleQuickSearch() { store?.focusQuickSearch() }
    @objc private func handleBold() { store?.activePageFormatAction?(.bold) }
    @objc private func handleItalic() { store?.activePageFormatAction?(.italic) }
    @objc private func handleInlineCode() { store?.activePageFormatAction?(.code) }
    @objc private func handleStrikethrough() { store?.activePageFormatAction?(.strikethrough) }
    @objc private func handleLink() { store?.activePageLinkAction?() }
    @objc private func handleToggleSidebar() { store?.toggleSidebar() }
    @objc private func handleFocusMode() { store?.toggleFocusMode() }
    @objc private func handleToggleMaximizeDiagram() {
        if case .maximizedDiagram = store?.activeMode {
            store?.exitMaximizedDiagram()
        } else {
            store?.activeDiagramMaximizeRequest?()
        }
    }
    @objc private func handleZoomIn() { store?.activeDiagramZoomInAction?() }
    @objc private func handleZoomOut() { store?.activeDiagramZoomOutAction?() }
    @objc private func handleZoomReset() { store?.activeDiagramZoomResetAction?() }
}
