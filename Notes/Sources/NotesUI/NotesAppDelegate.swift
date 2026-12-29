import AppKit
import NotesCore

@MainActor
public final class NotesAppDelegate: NSObject, NSApplicationDelegate {
    private let themeMonitor = NotesThemeMonitor()
    private let vaultCoordinator: NotesVaultCoordinator
    private var store: NotesWorkspaceStore?
    private var windowController: NotesWindowController?
    private var settingsWindowController: NotesSettingsWindowController?
    private let hotKeyController = NotesGlobalHotKeyController()
    private var quickCaptureController: NotesQuickCapturePanelController?
    private var didConfirmDiscardForTermination: Bool = false

    public override init() {
        self.vaultCoordinator = NotesVaultCoordinator()
        super.init()
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        let capture = NotesQuickCapturePanelController(
            theme: themeMonitor.palette,
            shortcutLabel: GlobalHotKeyBinding.defaultQuickCapture.displayShortcut
        ) { [weak self] capturedText in
            self?.store?.captureNote(capturedText) ?? false
        }
        self.quickCaptureController = capture

        themeMonitor.onPaletteChanged = { [weak self] palette in
            self?.windowController?.applyTheme(palette)
            self?.quickCaptureController?.applyTheme(palette)
            self?.settingsWindowController?.applyTheme(palette)
        }
        themeMonitor.startWatching()

        installMainMenu()

        vaultCoordinator.hasUnsavedQuickCaptureDraft = { [weak self] in
            self?.quickCaptureController?.hasUnsavedDraft ?? false
        }
        vaultCoordinator.onStoreActivated = { [weak self] newStore in
            self?.handleStoreActivated(newStore)
        }

        _ = vaultCoordinator.startInitialSession()
        registerGlobalQuickCaptureHotKey()
        if vaultCoordinator.recoveryError != nil {
            showSettingsWindow()
        }
    }

    private func handleStoreActivated(_ newStore: NotesWorkspaceStore) {
        if store != nil {
            NotesBookColorPanelController.shared.dismissIfActive()
        }
        self.store = newStore
        if let wc = windowController {
            wc.replaceStore(newStore)
            return
        }

        let wc = NotesWindowController(store: newStore, themeMonitor: themeMonitor) { [weak self] _ in
            self?.windowController = nil
            self?.settingsWindowController?.close()
        }
        self.windowController = wc
        wc.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func showSettingsWindow() {
        if let existing = settingsWindowController {
            existing.applyTheme(themeMonitor.palette)
            existing.present()
            return
        }

        let settingsWC = NotesSettingsWindowController(
            coordinator: vaultCoordinator,
            themeMonitor: themeMonitor
        ) {
            NSApp.terminate(nil)
        }
        self.settingsWindowController = settingsWC
        settingsWC.present()
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        didConfirmDiscardForTermination = false
        store?.flushPendingSaves()

        let hasUnsavedDraft = quickCaptureController?.hasUnsavedDraft ?? false
        let hasExternalConflict = store?.externalConflictDetected ?? false
        let hasUnsavedPage = store?.isPageDirty ?? false

        guard hasUnsavedDraft || hasExternalConflict || hasUnsavedPage else {
            return .terminateNow
        }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = terminationAlertTitle(
            hasUnsavedDraft: hasUnsavedDraft,
            hasExternalConflict: hasExternalConflict,
            hasUnsavedPage: hasUnsavedPage
        )
        alert.informativeText = terminationAlertMessage(
            hasUnsavedDraft: hasUnsavedDraft,
            hasExternalConflict: hasExternalConflict,
            hasUnsavedPage: hasUnsavedPage
        )
        alert.addButton(withTitle: "Cancel")
        let quitButton = alert.addButton(withTitle: "Quit Without Saving")
        quitButton.hasDestructiveAction = true

        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertSecondButtonReturn {
            didConfirmDiscardForTermination = true
            return .terminateNow
        }

        if hasUnsavedDraft {
            quickCaptureController?.showPanel()
        }
        return .terminateCancel
    }

    public func applicationWillTerminate(_ notification: Notification) {
        NotesBookColorPanelController.shared.dismissIfActive()
        hotKeyController.unregister()
        quickCaptureController?.closePanel()
        settingsWindowController?.close()
        if !didConfirmDiscardForTermination {
            store?.flushPendingSaves()
        }
        store?.stopWatcher()
        themeMonitor.stopWatching()
    }

    private func terminationAlertTitle(
        hasUnsavedDraft: Bool,
        hasExternalConflict: Bool,
        hasUnsavedPage: Bool
    ) -> String {
        if hasUnsavedDraft && !hasExternalConflict && !hasUnsavedPage {
            return "You have an unsaved Quick Capture draft."
        }
        if hasExternalConflict && !hasUnsavedDraft {
            return "The current page has an unresolved disk conflict."
        }
        if hasUnsavedPage && !hasUnsavedDraft && !hasExternalConflict {
            return "Your current page has unsaved changes."
        }
        return "You have unsaved changes."
    }

    private func terminationAlertMessage(
        hasUnsavedDraft: Bool,
        hasExternalConflict: Bool,
        hasUnsavedPage: Bool
    ) -> String {
        var reasons: [String] = []
        if hasUnsavedDraft {
            reasons.append("your Quick Capture draft has not been saved")
        }
        if hasExternalConflict {
            reasons.append("the current page has an unresolved disk conflict")
        } else if hasUnsavedPage {
            if let error = store?.alertErrorMessage, !error.isEmpty {
                reasons.append("saving the current page failed (\(error))")
            } else {
                reasons.append("the current page has pending changes that could not be saved")
            }
        }

        if reasons.count == 1 {
            let detail = reasons[0]
            let capitalized = detail.prefix(1).uppercased() + detail.dropFirst()
            return "\(capitalized). Quitting now will discard your unsaved changes."
        }
        return "Quitting now will discard your unsaved changes because " + reasons.joined(separator: " and ") + "."
    }

    private func registerGlobalQuickCaptureHotKey() {
        let result = hotKeyController.register(binding: .defaultQuickCapture) { [weak self] in
            self?.handleQuickCapture()
        }
        switch result {
        case let .registered(shortcut):
            quickCaptureController?.updateShortcutLabel(shortcut)
        case let .conflict(shortcut, _):
            quickCaptureController?.updateShortcutLabel("File ▸ Quick Capture")
            store?.showToast(
                "Global shortcut \(shortcut) is already in use — Quick Capture remains available in File menu",
                isWarning: true
            )
        case .failed:
            quickCaptureController?.updateShortcutLabel("File ▸ Quick Capture")
        case .unregistered:
            break
        }
    }

    private func installMainMenu() {
        let fileMenuItem = NSMenuItem()
        let fileMenu = NSMenu(title: "File")

        let newPage = NSMenuItem(title: "New Page", action: #selector(handleNewPage), keyEquivalent: "n")
        newPage.target = self
        fileMenu.addItem(newPage)

        let dailyNote = NSMenuItem(title: "Open Daily Note", action: #selector(handleDailyNote), keyEquivalent: "d")
        dailyNote.keyEquivalentModifierMask = [.command, .shift]
        dailyNote.target = self
        fileMenu.addItem(dailyNote)

        let quickCapture = NSMenuItem(title: "Quick Capture…", action: #selector(handleQuickCapture), keyEquivalent: "n")
        quickCapture.keyEquivalentModifierMask = [.control, .option, .command]
        quickCapture.target = self
        fileMenu.addItem(quickCapture)

        fileMenu.addItem(.separator())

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

        let historyAndRecovery = NSMenuItem(title: "History & Recovery…", action: #selector(handleHistoryAndRecovery), keyEquivalent: "")
        historyAndRecovery.target = self
        fileMenu.addItem(historyAndRecovery)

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
        let zoomIn = NSMenuItem(title: "Zoom In / Bigger Text", action: #selector(handleZoomIn), keyEquivalent: "=")
        zoomIn.target = self
        let zoomOut = NSMenuItem(title: "Zoom Out / Smaller Text", action: #selector(handleZoomOut), keyEquivalent: "-")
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
        // Add Settings… (⌘,) to the shared DotfilesMainMenu app menu after About Notes.
        if let appMenu = menu.items.first?.submenu {
            let settingsItem = NSMenuItem(
                title: "Settings…",
                action: #selector(handleOpenSettings),
                keyEquivalent: ","
            )
            settingsItem.target = self
            let insertIndex = min(2, appMenu.items.count)
            appMenu.insertItem(settingsItem, at: insertIndex)
            appMenu.insertItem(.separator(), at: insertIndex + 1)
        }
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
        if let textView = NSApp.keyWindow?.firstResponder as? NSTextView, !(textView is BlockNSTextView), textView.allowsUndo {
            textView.undoManager?.undo()
            return
        }
        guard let store else { return }
        if case .maximizedDiagram = store.activeMode {
            store.activeDiagramUndoAction?()
        } else if case .page = store.activeMode {
            store.undoActivePage()
        }
    }

    @objc private func handleRedo() {
        if let textView = NSApp.keyWindow?.firstResponder as? NSTextView, !(textView is BlockNSTextView), textView.allowsUndo {
            textView.undoManager?.redo()
            return
        }
        guard let store else { return }
        if case .maximizedDiagram = store.activeMode {
            store.activeDiagramRedoAction?()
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

    @objc private func handleOpenSettings() { showSettingsWindow() }
    @objc private func handleNewPage() { store?.createPageInActiveContext() }
    @objc private func handleDailyNote() { store?.openDailyNote() }
    @objc private func handleQuickCapture() {
        guard store != nil else {
            showSettingsWindow()
            return
        }
        quickCaptureController?.showPanel()
    }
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
    @objc private func handleHistoryAndRecovery() { store?.historyVisible = true }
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
    @objc private func handleZoomIn() {
        guard let store else { return }
        if case .maximizedDiagram = store.activeMode {
            store.activeDiagramZoomInAction?()
        } else if case .page = store.activeMode {
            let next = min(NotesEditorTypography.maxBodySize, store.editorFontSize + 1)
            store.setEditorFontSize(next)
        }
    }
    @objc private func handleZoomOut() {
        guard let store else { return }
        if case .maximizedDiagram = store.activeMode {
            store.activeDiagramZoomOutAction?()
        } else if case .page = store.activeMode {
            let next = max(NotesEditorTypography.minBodySize, store.editorFontSize - 1)
            store.setEditorFontSize(next)
        }
    }
    @objc private func handleZoomReset() {
        guard let store else { return }
        if case .maximizedDiagram = store.activeMode {
            store.activeDiagramZoomResetAction?()
        } else if case .page = store.activeMode {
            store.setEditorFontSize(NotesEditorTypography.defaultBodySize)
        }
    }
}
