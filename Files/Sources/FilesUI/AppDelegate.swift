import AppKit
import EditorUI
import FilesCore
import Foundation

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private let themeMonitor = DotfilesThemeMonitor()
    private var windowControllers: [FilesWindowController] = []
    private var appActiveObserver: NSObjectProtocol?
    private var mountObserver: NSObjectProtocol?
    private var unmountObserver: NSObjectProtocol?
    private var keyMonitor: Any?

    public func applicationDidFinishLaunching(_ notification: Notification) {
        signal(SIGPIPE, SIG_IGN)
        setupMainMenu()

        themeMonitor.onPaletteChanged = { [weak self] palette in
            self?.applyTheme(palette)
        }
        themeMonitor.startWatching()

        appActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                _ = self?.themeMonitor.reloadNow()
                self?.activeWindowController?.store.sidebar.refreshDiscovery()
            }
        }

        let wsCenter = NSWorkspace.shared.notificationCenter
        mountObserver = wsCenter.addObserver(
            forName: NSWorkspace.didMountNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                for wc in self?.windowControllers ?? [] {
                    wc.store.sidebar.refreshDiscovery()
                    wc.store.networkMonitor.refreshMountedShares()
                    for pane in wc.store.panes {
                        for tab in pane.tabs {
                            if case .missingVolume = tab.missingLocationInfo?.reason {
                                tab.reload()
                            }
                        }
                    }
                }
            }
        }
        unmountObserver = wsCenter.addObserver(
            forName: NSWorkspace.didUnmountNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                for wc in self?.windowControllers ?? [] {
                    wc.store.sidebar.refreshDiscovery()
                    wc.store.networkMonitor.refreshMountedShares()
                }
            }
        }

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handleLocalKeyDown(event)
        }

        if windowControllers.isEmpty {
            openNewWindow()
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    public func applicationWillTerminate(_ notification: Notification) {
        themeMonitor.stopWatching()
        if let appActiveObserver {
            NotificationCenter.default.removeObserver(appActiveObserver)
            self.appActiveObserver = nil
        }
        let wsCenter = NSWorkspace.shared.notificationCenter
        if let mountObserver {
            wsCenter.removeObserver(mountObserver)
            self.mountObserver = nil
        }
        if let unmountObserver {
            wsCenter.removeObserver(unmountObserver)
            self.unmountObserver = nil
        }
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        for wc in windowControllers {
            wc.store.shutdown()
        }
    }

    public func application(_ application: NSApplication, open urls: [URL]) {
        let directories = urls.filter { url in
            var isDir: ObjCBool = false
            return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
        }
        guard !directories.isEmpty else { return }
        if let wc = activeWindowController ?? windowControllers.first {
            for (index, dir) in directories.enumerated() {
                wc.store.openLocationInActivePane(.directory(dir), newTab: index > 0)
            }
            wc.window?.makeKeyAndOrderFront(nil)
        } else {
            openNewWindow(initialLocation: directories[0])
            for dir in directories.dropFirst() {
                windowControllers.last?.store.openLocationInActivePane(.directory(dir), newTab: true)
            }
        }
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            openNewWindow()
        }
        return true
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let dirtyModels = windowControllers.compactMap { $0.store.embeddedEditorSession?.model }.filter(\.isDirty)
        guard !dirtyModels.isEmpty else {
            return .terminateNow
        }

        let alert = NSAlert()
        alert.alertStyle = .warning
        if dirtyModels.count == 1 {
            alert.messageText = "Save changes to “\(dirtyModels[0].filenameDraft)” before quitting?"
        } else {
            alert.messageText = "Save changes to \(dirtyModels.count) unsaved documents before quitting?"
        }
        alert.informativeText = "Your changes in the embedded editor will be lost if you don’t save them."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Discard Changes")
        alert.addButton(withTitle: "Cancel")

        switch alert.runModal() {
        case .alertFirstButtonReturn:
            for model in dirtyModels {
                let resolved = model.resolveSaveForCloseOrQuit { conflict in
                    EmbeddedEditorModel.promptConflictAlert(for: conflict)
                }
                if !resolved {
                    return .terminateCancel
                }
            }
            return .terminateNow
        case .alertSecondButtonReturn:
            return .terminateNow
        default:
            return .terminateCancel
        }
    }

    private var activeWindowController: FilesWindowController? {
        if let keyWindow = NSApp.keyWindow {
            return windowControllers.first(where: { $0.window === keyWindow })
        }
        return windowControllers.first
    }

    private var activeStore: WorkspaceStore? {
        activeWindowController?.store
    }

    private func applyTheme(_ palette: DotfilesThemePalette) {
        NSApp.appearance = palette.nsAppearance
        for wc in windowControllers {
            wc.applyTheme(palette)
        }
    }

    private func openNewWindow(initialLocation: URL? = nil) {
        let wc = FilesWindowController(
            initialLocation: initialLocation,
            themeMonitor: themeMonitor
        ) { [weak self] closing in
            self?.windowControllers.removeAll { $0 === closing }
        }
        windowControllers.append(wc)
        wc.showWindow(nil)
        wc.window?.makeKeyAndOrderFront(nil)
        applyTheme(themeMonitor.palette)
    }

    internal static func isInteractiveControlOrTextResponder(_ responder: NSResponder?) -> Bool {
        guard let responder else { return false }
        if responder is NSTextView || responder is NSTextField {
            return true
        }
        if let control = responder as? NSControl, control.isEnabled {
            return true
        }
        return false
    }

    private func handleLocalKeyDown(_ event: NSEvent) -> NSEvent? {
        let responder = NSApp.keyWindow?.firstResponder

        // Escape dismisses command palette even while its search field is first responder
        if event.keyCode == 53, let store = activeStore, store.commandPalette.isPresented {
            store.commandPalette.close()
            return nil
        }

        if responder is NSTextView || responder is NSTextField {
            return event
        }
        // Ignore events when a sheet is presented (e.g. New Folder / Mount Share / Batch Rename / Conflict modal)
        if let attachedSheet = NSApp.keyWindow?.attachedSheet, attachedSheet.isVisible {
            return event
        }

        guard let store = activeStore else { return event }
        if store.isModalOrOverlayActive || store.isEmbeddedEditorFocused {
            return event
        }

        let isInteractiveControl = Self.isInteractiveControlOrTextResponder(responder)
        let mods = event.modifierFlags.intersection([.command, .control, .option])

        // Under macOS Full Keyboard Access, never hijack Space or Return from interactive controls
        if isInteractiveControl && (event.keyCode == 36 || event.keyCode == 76 || event.keyCode == 49) {
            return event
        }

        // Escape cancels pending cut first, otherwise restores zoom if zoomed
        if event.keyCode == 53 {
            if FilesClipboard.shared.isCut {
                FilesClipboard.shared.clear()
                store.clipboardItems.removeAll()
                store.clipboardIsCut = false
                return nil
            }
            if store.isZoomed {
                store.restoreZoomIfNeeded()
                return nil
            }
        }

        // All remaining file-tree keyboard commands require an actionable, visible pane
        guard store.canExecuteFileCommands() else {
            return event
        }

        // Return / Keypad Enter: Finder-style rename selected item (or Batch Rename when multi-selected)
        if (event.keyCode == 36 || event.keyCode == 76), mods.isEmpty {
            if !store.activePane.activeTab.selectedIDs.isEmpty {
                store.beginRenameSelected()
                return nil
            }
        }

        // Space triggers Quick Look
        if event.keyCode == 49, mods.isEmpty {
            if !store.activePane.activeTab.selectedIDs.isEmpty {
                store.openQuickLook()
                return nil
            }
        }

        // Cmd+X / Cmd+C / Cmd+V directly on selected files and folders
        if mods == [.command] {
            switch event.keyCode {
            case 7: // X -> Cut
                if !store.activePane.activeTab.selectedIDs.isEmpty {
                    store.cutSelected()
                    return nil
                }
            case 8: // C -> Copy
                if !store.activePane.activeTab.selectedIDs.isEmpty {
                    store.copySelected()
                    return nil
                }
            case 9: // V -> Paste
                _ = store.pasteIntoActivePane()
                return nil
            default:
                break
            }
        }

        // Arrow navigation inside tree browser
        if mods.isEmpty {
            let tab = store.activePane.activeTab
            let rows = tab.visibleRows
            let extending = event.modifierFlags.contains(.shift)
            switch event.keyCode {
            case 125: // Down
                if !rows.isEmpty {
                    tab.moveSelection(delta: 1, extending: extending)
                    return nil
                }
            case 126: // Up
                if !rows.isEmpty {
                    tab.moveSelection(delta: -1, extending: extending)
                    return nil
                }
            case 124: // Right -> expand folder
                if let cur = tab.lastSelectedID, let row = rows.first(where: { $0.id == cur }), row.entry.isExpandable, !row.isExpanded {
                    tab.expand(path: row.id)
                    return nil
                }
            case 123: // Left -> collapse folder
                if let cur = tab.lastSelectedID, let row = rows.first(where: { $0.id == cur }), row.isExpanded {
                    tab.collapse(path: row.id)
                    return nil
                }
            default:
                break
            }
        }

        // Cmd+Down -> open selected folder or file
        if event.keyCode == 125, mods == [.command] {
            let tab = store.activePane.activeTab
            if let cur = tab.lastSelectedID, let entry = tab.visibleRows.first(where: { $0.id == cur })?.entry {
                if entry.isExpandable {
                    tab.navigate(to: .directory(entry.url))
                } else {
                    NSWorkspace.shared.open(entry.url)
                }
                return nil
            }
        }

        return event
    }

    // MARK: - Menu Bar

    internal func buildMainMenu() -> NSMenu {
        // File menu
        let fileItem = NSMenuItem()
        let fileMenu = NSMenu(title: "File")
        fileMenu.addItem(makeItem("New Window", #selector(menuNewWindow), key: "n"))
        fileMenu.addItem(makeItem("New Tab", #selector(menuNewTab), key: "t"))
        fileMenu.addItem(makeItem("New Folder", #selector(menuNewFolder), key: "n", mods: [.command, .shift]))
        fileMenu.addItem(makeItem("Save", #selector(menuSave), key: "s"))
        fileMenu.addItem(makeItem("Save & Close", #selector(menuSaveAndClose), key: "s", mods: [.command, .shift]))
        fileMenu.addItem(.separator())
        fileMenu.addItem(makeItem("Close Tab or Pane", #selector(menuCloseTabOrPane), key: "w"))
        fileMenu.addItem(makeItem("Quick Look", #selector(menuQuickLook), key: "y"))
        fileMenu.addItem(makeItem("Open in Editor", #selector(menuOpenInEditor), key: ""))
        fileMenu.addItem(makeItem("Open in Rex Terminal", #selector(menuOpenInRex), key: "g", mods: [.command, .option]))
        fileMenu.addItem(.separator())
        fileMenu.addItem(makeItem("Batch Rename…", #selector(menuBatchRename), key: ""))
        fileMenu.addItem(makeItem("Create Symbolic Link", #selector(menuCreateSymlink), key: ""))
        fileMenu.addItem(makeItem("Compress Selected (.zip)", #selector(menuCompress), key: ""))
        fileMenu.addItem(makeItem("Calculate Checksums…", #selector(menuChecksums), key: ""))
        fileMenu.addItem(makeItem("Compare Selected…", #selector(menuCompare), key: ""))
        fileMenu.addItem(makeItem("Edit Permissions…", #selector(menuBulkPermissions), key: ""))
        fileMenu.addItem(.separator())
        fileMenu.addItem(makeItem("Move to Trash", #selector(menuTrash), key: "\u{08}"))
        fileMenu.addItem(makeItem("Duplicate", #selector(menuDuplicate), key: "d", mods: [.command, .option]))
        fileItem.submenu = fileMenu

        // View menu
        let viewItem = NSMenuItem()
        let viewMenu = NSMenu(title: "View")
        viewMenu.addItem(makeItem("Toggle Sidebar", #selector(menuToggleSidebar), key: "s", mods: [.command, .option]))
        viewMenu.addItem(makeItem("Toggle Preview Inspector", #selector(menuToggleInspector), key: "i", mods: [.command, .option]))
        viewMenu.addItem(makeItem("Toggle Hidden Files", #selector(menuToggleHidden), key: ".", mods: [.command, .shift]))
        viewMenu.addItem(makeItem("Show Transfers", #selector(menuShowTransfers), key: ""))
        viewMenu.addItem(makeItem("Refresh", #selector(menuRefresh), key: "r"))
        viewMenu.addItem(.separator())

        let densityItem = NSMenuItem(title: "Row Density", action: nil, keyEquivalent: "")
        let densityMenu = NSMenu(title: "Row Density")
        densityMenu.addItem(makeItem("Compact", #selector(menuDensityCompact), key: ""))
        densityMenu.addItem(makeItem("Standard", #selector(menuDensityStandard), key: ""))
        densityMenu.addItem(makeItem("Comfortable", #selector(menuDensityComfortable), key: ""))
        densityItem.submenu = densityMenu
        viewMenu.addItem(densityItem)

        viewMenu.addItem(.separator())
        viewMenu.addItem(makeItem("Bigger Text", #selector(menuFontBigger), key: "+"))
        viewMenu.addItem(makeItem("Smaller Text", #selector(menuFontSmaller), key: "-"))
        viewMenu.addItem(makeItem("Reset Text Size", #selector(menuFontReset), key: "0"))
        viewItem.submenu = viewMenu

        // Go menu
        let goItem = NSMenuItem()
        let goMenu = NSMenu(title: "Go")
        goMenu.addItem(makeItem("Command Palette…", #selector(menuCommandPalette), key: "p"))
        goMenu.addItem(.separator())
        goMenu.addItem(makeItem("Back", #selector(menuBack), key: "["))
        goMenu.addItem(makeItem("Forward", #selector(menuForward), key: "]"))
        goMenu.addItem(makeItem("Enclosing Folder", #selector(menuParent), key: "\u{F700}", mods: [.command]))
        goMenu.addItem(.separator())
        goMenu.addItem(makeItem("Edit Path Bar", #selector(menuEditPath), key: "l"))
        goMenu.addItem(makeItem("Connect to Server…", #selector(menuConnectServer), key: "k"))
        goMenu.addItem(.separator())
        goMenu.addItem(makeItem("Home", #selector(menuGoHome), key: "h", mods: [.command, .shift]))
        goMenu.addItem(makeItem("Applications", #selector(menuGoApps), key: "a", mods: [.command, .shift]))
        goMenu.addItem(makeItem("Network", #selector(menuGoNetwork), key: ""))
        goItem.submenu = goMenu

        // Panes menu
        let panesItem = NSMenuItem()
        let panesMenu = NSMenu(title: "Panes")
        panesMenu.addItem(makeItem("Split Horizontally", #selector(menuSplitHorizontal), key: "d"))
        panesMenu.addItem(makeItem("Split Vertically", #selector(menuSplitVertical), key: "d", mods: [.command, .shift]))
        panesMenu.addItem(makeItem("Quad Pane", #selector(menuQuadPane), key: "4", mods: [.command, .option]))
        panesMenu.addItem(.separator())
        panesMenu.addItem(makeItem("Zoom / Restore Pane", #selector(menuToggleZoom), key: "\r", mods: [.command, .shift]))
        panesMenu.addItem(makeItem("Save Workspace…", #selector(menuSaveWorkspace), key: ""))
        panesMenu.addItem(.separator())
        panesMenu.addItem(makeItem("Focus Left Pane", #selector(menuFocusLeft), key: "\u{F702}", mods: [.command, .option]))
        panesMenu.addItem(makeItem("Focus Right Pane", #selector(menuFocusRight), key: "\u{F703}", mods: [.command, .option]))
        panesMenu.addItem(makeItem("Focus Pane Above", #selector(menuFocusUp), key: "\u{F700}", mods: [.command, .option]))
        panesMenu.addItem(makeItem("Focus Pane Below", #selector(menuFocusDown), key: "\u{F701}", mods: [.command, .option]))
        panesItem.submenu = panesMenu

        let mainMenu = DotfilesMainMenu.install(
            appName: "Files",
            leadingMenus: [fileItem],
            editTrailingItems: [
                makeItem("Filter Items", #selector(menuFocusSearch), key: "f"),
                makeItem("Find Next", #selector(menuFindNext), key: "g"),
                makeItem("Find Previous", #selector(menuFindPrev), key: "g", mods: [.command, .shift])
            ],
            trailingMenus: [viewItem, goItem, panesItem]
        )

        // Wire Edit Undo/Redo/Cut/Copy/Paste/Select All through Files handlers (forwarding to active NSTextView when editing)
        // and place Copy Path (⌥⌘C) & Copy Relative Path (⌃⌥⌘C) right next to Copy.
        if let editMenu = mainMenu.items.first(where: { $0.submenu?.title == "Edit" })?.submenu {
            for item in editMenu.items {
                switch item.action {
                case Selector(("undo:")):
                    item.action = #selector(menuUndo)
                    item.target = self
                case Selector(("redo:")):
                    item.action = #selector(menuRedo)
                    item.target = self
                case #selector(NSText.cut(_:)):
                    item.action = #selector(menuCut)
                    item.target = self
                case #selector(NSText.copy(_:)):
                    item.action = #selector(menuCopy)
                    item.target = self
                case #selector(NSText.paste(_:)):
                    item.action = #selector(menuPaste)
                    item.target = self
                case #selector(NSText.selectAll(_:)):
                    item.action = #selector(menuSelectAll)
                    item.target = self
                default:
                    break
                }
            }
            if let copyIdx = editMenu.items.firstIndex(where: { $0.action == #selector(menuCopy) }) {
                editMenu.insertItem(
                    makeItem("Copy Path", #selector(menuCopyPath), key: "c", mods: [.command, .option]),
                    at: copyIdx + 1
                )
                editMenu.insertItem(
                    makeItem("Copy Relative Path", #selector(menuCopyRelativePath), key: "c", mods: [.command, .option, .control]),
                    at: copyIdx + 2
                )
            }
        }

        // Standard Window → Close Window uses ⇧⌘W so ⌘W stays on File → Close Tab or Pane.
        if let windowMenu = mainMenu.items.last?.submenu,
           let closeWindow = windowMenu.items.first(where: { $0.action == #selector(NSWindow.performClose(_:)) }) {
            closeWindow.keyEquivalent = "w"
            closeWindow.keyEquivalentModifierMask = [.command, .shift]
        }

        return mainMenu
    }

    private func setupMainMenu() {
        _ = buildMainMenu()
    }

    private func makeItem(
        _ title: String,
        _ action: Selector,
        key: String,
        mods: NSEvent.ModifierFlags = [.command]
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        if !key.isEmpty {
            item.keyEquivalentModifierMask = mods
        }
        return item
    }

    // MARK: - Menu Validation & Actions

    public func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        let responderIsText = NSApp.keyWindow?.firstResponder is NSTextView
        guard let store = activeStore else {
            return menuItem.action == #selector(menuNewWindow)
        }

        switch menuItem.action {
        case #selector(menuSave), #selector(menuSaveAndClose):
            guard let session = store.embeddedEditorSession else { return false }
            return !session.model.isReadOnly && !session.model.isLoading
        case #selector(menuFontBigger), #selector(menuFontSmaller), #selector(menuFontReset):
            return store.isEmbeddedEditorFocused && store.embeddedEditorSession != nil
        case #selector(menuFindNext), #selector(menuFindPrev):
            guard store.isEmbeddedEditorFocused, let session = store.embeddedEditorSession else { return false }
            return session.model.searchMatchCount > 0
        case #selector(menuUndo):
            if responderIsText { return true }
            if let title = store.operations.undoActionTitle {
                menuItem.title = "Undo \(title)"
            } else {
                menuItem.title = "Undo"
            }
            return store.operations.canUndo
                && !store.isEmbeddedEditorFocused
                && !store.isModalOrOverlayActive
                && !store.activePane.isTextEditingInPane
        case #selector(menuRedo):
            if responderIsText { return true }
            if let title = store.operations.redoActionTitle {
                menuItem.title = "Redo \(title)"
            } else {
                menuItem.title = "Redo"
            }
            return store.operations.canRedo
                && !store.isEmbeddedEditorFocused
                && !store.isModalOrOverlayActive
                && !store.activePane.isTextEditingInPane
        case #selector(menuTrash), #selector(menuDuplicate), #selector(menuBatchRename),
             #selector(menuCreateSymlink), #selector(menuCompress), #selector(menuBulkPermissions):
            return store.canExecuteFileCommands() && !store.activePane.activeTab.selectedIDs.isEmpty
        case #selector(menuChecksums):
            return store.canExecuteFileCommands()
                && store.activePane.activeTab.selectedEntries.contains(where: { !$0.isExpandable })
        case #selector(menuCompare):
            return store.canExecuteFileCommands() && store.comparableSelectedPair() != nil
        case #selector(menuNewFolder):
            return store.canExecuteFileCommands() && !store.activePane.activeTab.location.isNetwork
        case #selector(menuSelectAll):
            if responderIsText { return true }
            return store.canExecuteFileCommands()
        case #selector(menuCopy), #selector(menuCut):
            if responderIsText { return true }
            return store.canExecuteFileCommands() && !store.activePane.activeTab.selectedIDs.isEmpty
        case #selector(menuPaste):
            if responderIsText { return true }
            return store.canExecuteFileCommands() && !store.activePane.activeTab.location.isNetwork
        case #selector(menuDensityCompact):
            menuItem.state = store.rowDensity == .compact ? .on : .off
            return true
        case #selector(menuDensityStandard):
            menuItem.state = store.rowDensity == .standard ? .on : .off
            return true
        case #selector(menuDensityComfortable):
            menuItem.state = store.rowDensity == .comfortable ? .on : .off
            return true
        default:
            return true
        }
    }

    @objc private func menuNewWindow() { openNewWindow() }
    @objc private func menuNewTab() { activeStore?.activePane.addTab() }
    @objc private func menuNewFolder() { activeStore?.promptNewFolderInActivePane() }
    @objc private func menuSave() { _ = activeStore?.embeddedEditorSession?.model.save() }
    @objc private func menuSaveAndClose() { activeStore?.embeddedEditorSession?.model.saveAndClose() }
    @objc private func menuCloseTabOrPane() {
        if let session = activeStore?.embeddedEditorSession {
            session.model.requestClose()
            return
        }
        activeStore?.closeActiveTabOrPane()
    }
    @objc private func menuQuickLook() { activeStore?.openQuickLook() }
    @objc private func menuOpenInEditor() {
        guard let store = activeStore else { return }
        let urls = store.activePane.activeTab.selectedURLs
        if !urls.isEmpty {
            store.openInStandaloneEditor(urls: urls)
        } else if let dir = store.activePane.activeTab.location.url {
            store.openInStandaloneEditor(urls: [dir])
        }
    }
    @objc private func menuOpenInRex() {
        guard let url = activeStore?.activePane.activeTab.selectedURLs.first ?? activeStore?.activePane.activeTab.location.url else { return }
        activeStore?.openInRexTerminal(url: url)
    }
    @objc private func menuBatchRename() { activeStore?.openBatchRenameForSelected() }
    @objc private func menuCreateSymlink() { activeStore?.createSymlinkForSelected() }
    @objc private func menuCompress() { activeStore?.compressSelected() }
    @objc private func menuChecksums() { activeStore?.openChecksumForSelected() }
    @objc private func menuCompare() { activeStore?.openCompareForSelected() }
    @objc private func menuBulkPermissions() { activeStore?.openBulkPermissionsForSelected() }
    @objc private func menuTrash() { _ = activeStore?.trashSelected() }
    @objc private func menuDuplicate() { _ = activeStore?.duplicateSelected() }

    @objc private func menuUndo() {
        if let responder = NSApp.keyWindow?.firstResponder, responder is NSTextView {
            NSApp.sendAction(Selector(("undo:")), to: nil, from: nil)
            return
        }
        guard let store = activeStore,
              !store.isEmbeddedEditorFocused,
              !store.isModalOrOverlayActive,
              !store.activePane.isTextEditingInPane else { return }
        _ = store.undoLastFileOperation()
    }

    @objc private func menuRedo() {
        if let responder = NSApp.keyWindow?.firstResponder, responder is NSTextView {
            NSApp.sendAction(Selector(("redo:")), to: nil, from: nil)
            return
        }
        guard let store = activeStore,
              !store.isEmbeddedEditorFocused,
              !store.isModalOrOverlayActive,
              !store.activePane.isTextEditingInPane else { return }
        _ = store.redoLastFileOperation()
    }

    @objc private func menuCopy() {
        if let responder = NSApp.keyWindow?.firstResponder, responder is NSTextView {
            NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil)
            return
        }
        activeStore?.copySelected()
    }

    @objc private func menuCopyPath() { activeStore?.activePane.copyActivePathToClipboard() }
    @objc private func menuCopyRelativePath() { activeStore?.copySelectedRelativePaths() }

    @objc private func menuCut() {
        if let responder = NSApp.keyWindow?.firstResponder, responder is NSTextView {
            NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: nil)
            return
        }
        activeStore?.cutSelected()
    }

    @objc private func menuPaste() {
        if let responder = NSApp.keyWindow?.firstResponder, responder is NSTextView {
            NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil)
            return
        }
        _ = activeStore?.pasteIntoActivePane()
    }

    @objc private func menuSelectAll() {
        if let responder = NSApp.keyWindow?.firstResponder, responder is NSTextView {
            NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
            return
        }
        guard let store = activeStore, store.canExecuteFileCommands() else { return }
        store.activePane.activeTab.selectAll()
    }

    @objc private func menuCommandPalette() { activeStore?.openCommandPalette() }
    @objc private func menuFocusSearch() { activeStore?.focusSearch() }
    @objc private func menuFindNext() { activeStore?.embeddedFindNext() }
    @objc private func menuFindPrev() { activeStore?.embeddedFindPrevious() }
    @objc private func menuToggleSidebar() { activeStore?.toggleSidebar() }
    @objc private func menuToggleInspector() { activeStore?.toggleInspector() }
    @objc private func menuShowTransfers() { activeStore?.operations.isTransferPopoverOpen = true }
    @objc private func menuToggleHidden() { activeStore?.toggleHiddenFiles() }
    @objc private func menuRefresh() { activeStore?.reloadActiveTab() }
    @objc private func menuDensityCompact() { activeStore?.setRowDensity(.compact) }
    @objc private func menuDensityStandard() { activeStore?.setRowDensity(.standard) }
    @objc private func menuDensityComfortable() { activeStore?.setRowDensity(.comfortable) }
    @objc private func menuFontBigger() { activeStore?.adjustEmbeddedFontSize(delta: 1) }
    @objc private func menuFontSmaller() { activeStore?.adjustEmbeddedFontSize(delta: -1) }
    @objc private func menuFontReset() { activeStore?.resetEmbeddedFontSize() }
    @objc private func menuBack() { activeStore?.activePane.activeTab.goBack() }
    @objc private func menuForward() { activeStore?.activePane.activeTab.goForward() }
    @objc private func menuParent() { activeStore?.activePane.activeTab.revealParent() }
    @objc private func menuEditPath() { activeStore?.activePane.beginPathEditing() }
    @objc private func menuConnectServer() { activeStore?.presentMountShareSheet() }
    @objc private func menuGoHome() {
        activeStore?.openLocationInActivePane(.directory(FileManager.default.homeDirectoryForCurrentUser))
    }
    @objc private func menuGoApps() {
        activeStore?.openLocationInActivePane(.directory(URL(fileURLWithPath: "/Applications", isDirectory: true)))
    }
    @objc private func menuGoNetwork() {
        activeStore?.openLocationInActivePane(.network)
    }

    @objc private func menuSplitHorizontal() { activeStore?.splitActivePane(axis: .horizontal) }
    @objc private func menuSplitVertical() { activeStore?.splitActivePane(axis: .vertical) }
    @objc private func menuQuadPane() { activeStore?.activateQuadPane() }
    @objc private func menuToggleZoom() { activeStore?.toggleZoomActivePane() }
    @objc private func menuSaveWorkspace() {
        activeStore?.sessionCoordinator.saveWorkspaceNameDraft = ""
        activeStore?.sessionCoordinator.saveWorkspaceSheetOpen = true
    }
    @objc private func menuFocusLeft() { activeStore?.focusAdjacentPane(direction: .left) }
    @objc private func menuFocusRight() { activeStore?.focusAdjacentPane(direction: .right) }
    @objc private func menuFocusUp() { activeStore?.focusAdjacentPane(direction: .up) }
    @objc private func menuFocusDown() { activeStore?.focusAdjacentPane(direction: .down) }
}
