import AppKit
import EditorCore
import EditorUI
import FilesCore
import Foundation

extension WorkspaceStore {
    // MARK: - Command Palette

    public func openCommandPalette() {
        let items = buildCommandPaletteItems()
        commandPalette.open(items: items)
    }

    public func buildCommandPaletteItems() -> [CommandPaletteItem] {
        var items: [CommandPaletteItem] = []

        // 1. Open Tabs across all panes
        for (pIndex, pane) in panes.enumerated() {
            for tab in pane.tabs {
                let title = tab.location.title(bootVolumeName: bootVolumeName)
                let sub = tab.location.url?.path ?? "Network"
                let paneTag = panes.count > 1 ? "Pane \(pIndex + 1) · " : ""
                items.append(CommandPaletteItem(
                    id: "tab.\(pane.id).\(tab.id)",
                    title: title,
                    subtitle: "\(paneTag)\(sub)",
                    category: .openTab,
                    symbolName: tab.location.symbolName(),
                    target: .openTab(paneID: pane.id, tabID: tab.id)
                ))
            }
        }

        // 2. Favorites
        for fav in sidebar.favorites {
            items.append(CommandPaletteItem(
                id: "fav.\(fav.id)",
                title: fav.displayName(),
                subtitle: fav.path,
                category: .favorite,
                symbolName: fav.symbolName(),
                target: .navigateDirectory(fav.url)
            ))
        }

        // 3. Subfolders in active directory
        for entry in activePane.activeTab.rootEntries where entry.isExpandable {
            items.append(CommandPaletteItem(
                id: "folder.\(entry.id)",
                title: entry.name,
                subtitle: entry.url.path,
                category: .folder,
                symbolName: "folder",
                target: .navigateDirectory(entry.url)
            ))
        }

        // 4. Recent Locations
        let existingFavPaths = Set(sidebar.favorites.map(\.path))
        for path in sessionCoordinator.recentLocations where !existingFavPaths.contains(path) {
            let url = URL(fileURLWithPath: path, isDirectory: true)
            items.append(CommandPaletteItem(
                id: "recent.\(path)",
                title: url.lastPathComponent.isEmpty ? path : url.lastPathComponent,
                subtitle: path,
                category: .recent,
                symbolName: "clock",
                target: .navigateDirectory(url)
            ))
        }

        // 5. Named Workspaces
        for ws in sessionCoordinator.namedWorkspaces {
            items.append(CommandPaletteItem(
                id: "ws.\(ws.id)",
                title: ws.name,
                subtitle: "\(ws.session.panes.count) pane\(ws.session.panes.count == 1 ? "" : "s")",
                category: .workspace,
                symbolName: "rectangle.3.group",
                target: .loadWorkspace(ws.id)
            ))
        }

        // 6. Saved Searches
        for saved in searchCoordinator.savedSearches {
            items.append(CommandPaletteItem(
                id: "search.\(saved.id)",
                title: saved.name,
                subtitle: saved.criteria.filenameQuery.isEmpty ? saved.criteria.scope.label : "“\(saved.criteria.filenameQuery)” · \(saved.criteria.scope.label)",
                category: .savedSearch,
                symbolName: "magnifyingglass.circle",
                target: .runSavedSearch(saved.id)
            ))
        }

        // 7. Actions
        let actions: [(id: String, title: String, subtitle: String, icon: String, shortcut: String?)] = [
            ("newFolder", "New Folder", "Create a folder in the active pane", "folder.badge.plus", "⇧⌘N"),
            ("newFile", "New File (Side-by-Side Editor)", "Create a new text file in the embedded editor", "doc.badge.plus", nil),
            ("newTab", "New Tab", "Open a new tab in the active pane", "plus.square", "⌘T"),
            ("splitH", "Split Horizontally", "Open a side-by-side pane", "rectangle.split.2x1", "⌘D"),
            ("splitV", "Split Vertically", "Open a top/bottom split pane", "rectangle.split.1x2", "⇧⌘D"),
            ("quad", "Quad Pane Layout", "Arrange 4 panes in a 2×2 grid", "rectangle.split.2x2", "⌥⌘4"),
            ("toggleSidebar", "Toggle Sidebar", "Show or hide the navigation sidebar", "sidebar.left", "⌥⌘S"),
            ("toggleInspector", "Toggle Preview Inspector", "Show or hide the persistent preview and metadata panel", "sidebar.right", "⌥⌘I"),
            ("toggleHidden", "Toggle Hidden Files", "Show or hide dotfiles in the active pane", "eye", "⇧⌘."),
            ("densityCompact", "Row Density: Compact", "Tighter rows to fit more items", "line.3.horizontal.decrease", nil),
            ("densityStandard", "Row Density: Standard", "Balanced default row spacing", "line.3.horizontal", nil),
            ("densityComfortable", "Row Density: Comfortable", "Generous row spacing", "rectangle.grid.1x2", nil),
            ("batchRename", "Batch Rename Selected…", "Rename multiple selected items with live preview", "pencil.and.list.clipboard", nil),
            ("compress", "Compress Selected (.zip)", "Create a ZIP archive from selected items", "doc.zipper", nil),
            ("checksums", "Calculate Checksums…", "Compute SHA-256, SHA-512, SHA-1, and MD5 hashes", "checkmark.shield", nil),
            ("compare", "Compare Two Selected Items…", "Diff two selected files or folders (in active pane or across split panes)", "square.split.2x1", nil),
            ("createSymlink", "Create Symbolic Link", "Create a symbolic link to the selected item", "link", nil),
            ("bulkPermissions", "Edit Permissions…", "Review and update POSIX permissions", "lock.shield", nil),
            ("copyRelativePath", "Copy Relative Path", "Copy path relative to the current folder", "doc.on.doc", "⌃⌥⌘C"),
            ("openInEditor", "Open in Editor", "Open selected item in Editor.app", "curlybraces.square", nil),
            ("openInRex", "Open in Rex Terminal", "Open current folder in Rex Terminal", "terminal", "⌥⌘G"),
            ("undo", operations.undoActionTitle.map { "Undo \($0)" } ?? "Undo File Operation", "Reverse last file operation", "arrow.uturn.backward", "⌘Z"),
            ("redo", operations.redoActionTitle.map { "Redo \($0)" } ?? "Redo File Operation", "Re-apply undone file operation", "arrow.uturn.forward", "⇧⌘Z"),
            ("saveWorkspace", "Save Current Workspace…", "Save panes, tabs, splits, and columns as a named workspace", "bookmark.square", nil),
            ("connectServer", "Connect to Server…", "Mount an SMB, AFP, NFS, or WebDAV share", "network", "⌘K"),
            ("transfers", "Show Transfers", "View active and recent file transfers", "arrow.left.arrow.right.circle", nil)
        ]

        for act in actions {
            items.append(CommandPaletteItem(
                id: "action.\(act.id)",
                title: act.title,
                subtitle: act.subtitle,
                category: .action,
                symbolName: act.icon,
                shortcutHint: act.shortcut,
                target: .action(act.id)
            ))
        }

        return items
    }

    public func executeCommandPaletteItem(_ item: CommandPaletteItem) {
        commandPalette.close()
        switch item.target {
        case let .openTab(paneID, tabID):
            if let pane = panes.first(where: { $0.id == paneID }) {
                if isZoomed && zoomedPaneID != paneID {
                    zoomedPaneID = nil
                }
                focusFilesPane(id: paneID)
                pane.selectTab(id: tabID)
            }
        case let .navigateDirectory(url):
            openLocationInActivePane(.directory(url))
        case let .loadWorkspace(wsID):
            loadNamedWorkspace(id: wsID)
        case let .runSavedSearch(searchID):
            runSavedSearch(id: searchID)
        case let .action(actionID):
            performPaletteAction(actionID)
        }
    }

    private func performPaletteAction(_ id: String) {
        switch id {
        case "newFolder": promptNewFolderInActivePane()
        case "newFile":
            if case let .directory(dir) = activePane.activeTab.location {
                openNewFileEditor(in: dir, sourcePaneID: activePaneID)
            }
        case "newTab": activePane.addTab()
        case "splitH": splitActivePane(axis: .horizontal)
        case "splitV": splitActivePane(axis: .vertical)
        case "quad": activateQuadPane()
        case "toggleSidebar": toggleSidebar()
        case "toggleInspector": toggleInspector()
        case "toggleHidden": toggleHiddenFiles()
        case "densityCompact": setRowDensity(.compact)
        case "densityStandard": setRowDensity(.standard)
        case "densityComfortable": setRowDensity(.comfortable)
        case "batchRename": openBatchRenameForSelected()
        case "compress": compressSelected()
        case "checksums": openChecksumForSelected()
        case "compare": openCompareForSelected()
        case "createSymlink": createSymlinkForSelected()
        case "bulkPermissions": openBulkPermissionsForSelected()
        case "copyRelativePath": copySelectedRelativePaths()
        case "openInEditor":
            let urls = activePane.activeTab.selectedURLs
            if !urls.isEmpty { openInStandaloneEditor(urls: urls) }
            else if let dir = activePane.activeTab.location.url { openInStandaloneEditor(urls: [dir]) }
        case "openInRex":
            if let url = activePane.activeTab.selectedURLs.first ?? activePane.activeTab.location.url {
                openInRexTerminal(url: url)
            }
        case "undo": _ = undoLastFileOperation()
        case "redo": _ = redoLastFileOperation()
        case "saveWorkspace":
            sessionCoordinator.saveWorkspaceNameDraft = ""
            sessionCoordinator.saveWorkspaceSheetOpen = true
        case "connectServer": presentMountShareSheet()
        case "transfers": operations.isTransferPopoverOpen = true
        default: break
        }
    }

    public func runSavedSearch(id: UUID) {
        guard let saved = searchCoordinator.savedSearches.first(where: { $0.id == id }) else { return }
        if let rootPath = saved.pinnedRootPath {
            let rootURL = URL(fileURLWithPath: rootPath, isDirectory: true)
            if activePane.activeTab.location != .directory(FileEntry.standardize(rootURL)) {
                activePane.activeTab.navigate(to: .directory(rootURL))
            }
        }
        searchCoordinator.extensionsDraft = saved.criteria.extensions.joined(separator: ", ")
        activePane.activeTab.applySearchCriteria(saved.criteria, immediate: true)
    }

    // MARK: - Centralized File Actions (All Guarded)

    public func copySelected() {
        guard canExecuteFileCommands() else { return }
        let urls = activePane.activeTab.selectedURLs
        guard !urls.isEmpty else { return }
        FilesClipboard.shared.copy(urls)
        clipboardItems = FilesClipboard.shared.items
        clipboardIsCut = false
    }

    public func cutSelected() {
        guard canExecuteFileCommands() else { return }
        let urls = activePane.activeTab.selectedURLs
        guard !urls.isEmpty else { return }
        FilesClipboard.shared.cut(urls)
        clipboardItems = FilesClipboard.shared.items
        clipboardIsCut = true
    }

    @discardableResult
    public func pasteIntoActivePane() -> Task<FileOperationBatchResult, Never>? {
        guard canExecuteFileCommands(),
              case let .directory(destDir) = activePane.activeTab.location else { return nil }
        return paste(into: destDir)
    }

    @discardableResult
    public func paste(into destinationDir: URL) -> Task<FileOperationBatchResult, Never>? {
        let resolved = FilesClipboard.shared.resolveForPaste()
        guard !resolved.urls.isEmpty else { return nil }
        let kind: FileOperationKind = resolved.isCut ? .move : .copy
        return operations.runTransfer(
            kind: kind,
            sources: resolved.urls,
            to: destinationDir,
            clearCutClipboardOnSuccess: resolved.isCut
        )
    }

    @discardableResult
    public func duplicateSelected() -> Task<FileOperationBatchResult, Never>? {
        guard canExecuteFileCommands() else { return nil }
        let urls = activePane.activeTab.selectedURLs
        guard !urls.isEmpty else { return nil }
        return operations.runDuplicate(urls)
    }

    @discardableResult
    public func trashSelected() -> Task<FileOperationBatchResult, Never>? {
        guard canExecuteFileCommands() else { return nil }
        let urls = activePane.activeTab.selectedURLs
        guard !urls.isEmpty else { return nil }
        return operations.runTrash(urls)
    }

    @discardableResult
    public func trashItems(_ urls: [URL]) -> Task<FileOperationBatchResult, Never>? {
        guard !urls.isEmpty else { return nil }
        return operations.runTrash(urls)
    }

    @discardableResult
    public func emptyTrash() -> Task<Bool, Never> {
        operations.runEmptyTrash()
    }

    @discardableResult
    public func undoLastFileOperation() -> Task<Bool, Never>? {
        guard operations.canUndo else { return nil }
        return operations.undo()
    }

    @discardableResult
    public func redoLastFileOperation() -> Task<Bool, Never>? {
        guard operations.canRedo else { return nil }
        return operations.redo()
    }

    public func beginRenameSelected() {
        guard canExecuteFileCommands() else { return }
        let tab = activePane.activeTab
        if tab.selectedURLs.count > 1 {
            openBatchRenameForSelected()
            return
        }
        let targetID = (tab.lastSelectedID.flatMap { tab.selectedIDs.contains($0) ? $0 : nil })
            ?? tab.visibleRows.first(where: { tab.selectedIDs.contains($0.id) })?.id
        if let targetID, let row = tab.visibleRows.first(where: { $0.id == targetID }) {
            activePane.beginRename(entry: row.entry)
        }
    }

    public func openBatchRenameForSelected() {
        guard canExecuteFileCommands() else { return }
        let urls = activePane.activeTab.selectedURLs
        guard !urls.isEmpty else { return }
        batchRenameModel = BatchRenameSheetModel(urls: urls)
    }

    public func createSymlinkForSelected(useRelativeTarget: Bool = false) {
        guard canExecuteFileCommands() else { return }
        guard let target = activePane.activeTab.selectedURLs.first else { return }
        let destDir = activePane.activeTab.location.url ?? target.deletingLastPathComponent()
        if case .success = operations.createSymbolicLink(to: target, in: destDir, useRelativeTarget: useRelativeTarget) {
            showToast("Created symbolic link for “\(target.lastPathComponent)”")
        }
    }

    public func copySelectedRelativePaths(fallbackEntry: FileEntry? = nil) {
        guard case let .directory(rootURL) = activePane.activeTab.location else { return }
        let urls: [URL]
        if !activePane.activeTab.selectedURLs.isEmpty {
            urls = activePane.activeTab.selectedURLs
        } else if let fallbackEntry {
            urls = [fallbackEntry.url]
        } else {
            return
        }
        let joined = urls.map { FileTreeService.relativePath(of: $0, to: rootURL) }.joined(separator: "\n")
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(joined, forType: .string)
        showToast(urls.count == 1 ? "Copied relative path" : "Copied \(urls.count) relative paths")
    }

    public func compressSelected() {
        guard canExecuteFileCommands() else { return }
        let urls = activePane.activeTab.selectedURLs
        guard !urls.isEmpty else { return }
        let destDir = activePane.activeTab.location.url
        _ = operations.createArchive(from: urls, in: destDir)
    }

    public func extractArchive(at url: URL) {
        guard ArchiveFormat.detect(for: url) != nil else { return }
        _ = operations.extractArchive(at: url, into: url.deletingLastPathComponent())
    }

    public func openChecksumForSelected(explicitURL: URL? = nil) {
        let target = explicitURL ?? activePane.activeTab.selectedEntries.first(where: { !$0.isExpandable })?.url
        guard let target else {
            alertErrorMessage = "Select a file to compute checksums."
            return
        }
        checksumModel?.cancel()
        checksumModel = ChecksumSheetModel(fileURL: target)
    }

    /// Resolves two comparable items: either 2 items selected in the active pane, or 1 item selected
    /// in the active pane plus 1 item selected in a visible sibling pane.
    public func comparableSelectedPair() -> (URL, URL)? {
        let activeURLs = activePane.activeTab.selectedURLs
        if activeURLs.count == 2 {
            return (activeURLs[0], activeURLs[1])
        }
        if activeURLs.count == 1 {
            let otherVisibleSelections = panes
                .filter { $0.id != activePaneID && isPaneVisible($0.id) }
                .compactMap { pane -> URL? in
                    let sel = pane.activeTab.selectedURLs
                    return sel.count == 1 ? sel[0] : nil
                }
            if otherVisibleSelections.count == 1 {
                return (activeURLs[0], otherVisibleSelections[0])
            }
        }
        return nil
    }

    public func openCompareForSelected() {
        guard let (lhs, rhs) = comparableSelectedPair() else {
            alertErrorMessage = CompareError.requiresTwoItems.localizedDescription
            return
        }
        compareModel?.cancel()
        compareModel = CompareSheetModel(leftURL: lhs, rightURL: rhs)
    }

    public func openBulkPermissionsForSelected(explicitURLs: [URL]? = nil) {
        let urls = explicitURLs ?? activePane.activeTab.selectedURLs
        guard !urls.isEmpty else {
            alertErrorMessage = "Select one or more items to edit permissions."
            return
        }
        bulkPermissionsModel = BulkPermissionsSheetModel(urls: urls)
    }

    public func promptNewFolderInActivePane() {
        guard canExecuteFileCommands(),
              case .directory = activePane.activeTab.location else { return }
        newFolderDraft = "Untitled Folder"
        newFolderPromptPaneID = activePane.id
    }

    public var newFolderValidationError: String? {
        let trimmed = newFolderDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return "Folder name cannot be empty."
        }
        if trimmed == "." || trimmed == ".." {
            return "Folder name cannot be “.” or “..”."
        }
        if trimmed.contains("/") || trimmed.contains(":") {
            return "Folder name cannot contain “/” or “:”."
        }
        return nil
    }

    public func commitNewFolderPrompt() {
        guard newFolderValidationError == nil else { return }
        guard let paneID = newFolderPromptPaneID,
              let pane = panes.first(where: { $0.id == paneID }),
              case let .directory(parentURL) = pane.activeTab.location else {
            newFolderPromptPaneID = nil
            return
        }
        let name = newFolderDraft
        newFolderPromptPaneID = nil
        _ = operations.createFolder(in: parentURL, name: name)
    }

    public func openInStandaloneEditor(urls: [URL]) {
        guard !urls.isEmpty else { return }
        let editorAppURL = URL(fileURLWithPath: "/Applications/Editor.app")
        let targetApp: URL? = FileManager.default.fileExists(atPath: editorAppURL.path)
            ? editorAppURL
            : NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.dotfiles.editor")

        if let targetApp {
            OpenWithLauncher.open(urls, withApplicationAt: targetApp) { [weak self] message in
                self?.alertErrorMessage = message
            }
        } else if let first = urls.first {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: first.path, isDirectory: &isDir), !isDir.boolValue {
                openExistingFileInEmbeddedEditor(url: first, sourcePaneID: activePaneID)
            } else {
                alertErrorMessage = "Editor.app is not installed in /Applications."
            }
        }
    }

    public func openInRexTerminal(url: URL) {
        let dirURL: URL
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
            dirURL = url
        } else {
            dirURL = url.deletingLastPathComponent()
        }

        let rexAppURL = URL(fileURLWithPath: "/Applications/Rex.app")
        let targetApp: URL? = FileManager.default.fileExists(atPath: rexAppURL.path)
            ? rexAppURL
            : NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.superlogical.rex")

        if let targetApp {
            let config = NSWorkspace.OpenConfiguration()
            NSWorkspace.shared.open([dirURL], withApplicationAt: targetApp, configuration: config)
        } else if let termApp = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") {
            let config = NSWorkspace.OpenConfiguration()
            NSWorkspace.shared.open([dirURL], withApplicationAt: termApp, configuration: config)
        }
    }

    public func openQuickLook() {
        guard canExecuteFileCommands() else { return }
        let urls = activePane.activeTab.selectedURLs
        guard !urls.isEmpty else { return }
        onRequestQuickLook?(urls)
    }

    @discardableResult
    public func handleFileDrop(_ urls: [URL], into destinationDir: URL, forceCopy: Bool) -> Task<FileOperationBatchResult, Never>? {
        operations.handleFileDrop(urls, into: destinationDir, optionPressedAtDrop: forceCopy)
    }

    /// Resolves the drag payload when starting a drag on a tree row:
    /// exports ALL selected URLs if `rowID` is already part of the selection, else just that row's URL.
    public static func draggedURLs(for rowID: String, in tab: TabModel) -> [URL] {
        guard !tab.isTransitioning, !tab.isLoadingRoot else { return [] }
        if tab.selectedIDs.contains(rowID) && !tab.selectedURLs.isEmpty {
            return tab.selectedURLs
        }
        if let row = tab.visibleRows.first(where: { $0.id == rowID }) {
            return [row.entry.url]
        }
        return []
    }

    // MARK: - Network Shares, Credentials & SFTP Handoff

    public var mountShareValidationError: String? {
        NetworkShareAddress.validationError(for: connectToServerDraft)
    }

    public var mountShareSFTPTarget: SFTPHandoffTarget? {
        if case let .sftp(host, port) = NetworkShareAddress.classify(connectToServerDraft) {
            return SFTPHandoffTarget(host: host, port: port)
        }
        return nil
    }

    public func dismissMountShareSheet() {
        connectToServerPromptOpen = false
        mountSharePasswordDraft = ""
        mountShareRememberCredentials = false
        mountShareError = nil
        isMountingShare = false
    }

    public func presentMountShareSheet(prefillAddress: String = "smb://", prefillName: String = "") {
        let cleaned = prefillAddress.contains("://")
            ? NetworkShareAddress.stripEmbeddedCredentials(from: prefillAddress)
            : prefillAddress
        connectToServerDraft = cleaned.isEmpty ? "smb://" : cleaned
        mountShareNameDraft = prefillName
        if let savedCred = try? preferences.credentialStore.load(forShareAddress: connectToServerDraft) {
            mountShareUsernameDraft = savedCred.username
            mountSharePasswordDraft = savedCred.password
            mountShareRememberCredentials = true
        } else {
            mountShareUsernameDraft = ""
            mountSharePasswordDraft = ""
            mountShareRememberCredentials = false
        }
        mountShareUseGuest = false
        mountShareSaveBookmark = true
        mountShareError = nil
        isMountingShare = false
        connectToServerPromptOpen = true
    }

    public func handleNetworkEntry(_ entry: NetworkEntry, in tab: TabModel? = nil) {
        switch entry.connectionAction {
        case let .openMountedVolume(url):
            if let tab {
                tab.navigate(to: .directory(url))
            } else {
                openLocationInActivePane(.directory(url))
            }
        case let .mountNetFS(address, displayName):
            presentMountShareSheet(prefillAddress: address, prefillName: displayName)
        case let .sftpHandoff(target):
            handoffSFTP(target: target)
        }
    }

    @discardableResult
    public func handoffSFTP(target: SFTPHandoffTarget, dryRun: Bool = false) -> SFTPHandoffOutcome {
        let outcome = WorkspacePreferencesCoordinator.handoffSFTP(target: target, dryRun: dryRun)
        switch outcome {
        case let .openedExternalClient(appName, _):
            showToast("Opened \(target.host) in \(appName)")
        case let .launchedTerminal(appName, command):
            showToast("Opened \(appName) · Copied “\(command)”")
        case let .copiedCommandFallback(command):
            showToast("Copied SFTP command: \(command)")
        }
        return outcome
    }

    public func submitMountShareSheet() {
        if let validationError = mountShareValidationError {
            mountShareError = validationError
            return
        }
        let rawAddress = connectToServerDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let address = NetworkShareAddress.stripEmbeddedCredentials(from: rawAddress)
        let name = mountShareNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let username = mountShareUsernameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let password = mountSharePasswordDraft
        let useGuest = mountShareUseGuest
        let saveBookmark = mountShareSaveBookmark
        let rememberCredentials = mountShareRememberCredentials && !useGuest && !username.isEmpty

        isMountingShare = true
        mountShareError = nil

        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let mountedURL = try await NetworkMountService.mount(
                    address: address,
                    username: username.isEmpty ? nil : username,
                    password: password.isEmpty ? nil : password,
                    useGuest: useGuest
                )
                self.isMountingShare = false
                self.connectToServerPromptOpen = false
                self.mountSharePasswordDraft = ""
                if rememberCredentials {
                    do {
                        try self.preferences.credentialStore.save(
                            credential: NetworkShareCredential(username: username, password: password),
                            forShareAddress: address
                        )
                    } catch {
                        self.alertErrorMessage = error.localizedDescription
                    }
                } else if !useGuest {
                    try? self.preferences.credentialStore.delete(forShareAddress: address)
                }
                if saveBookmark {
                    _ = self.sidebar.addSavedNetworkShare(name: name, address: address)
                }
                self.networkMonitor.refreshMountedShares()
                self.sidebar.refreshDiscovery()
                self.openLocationInActivePane(.directory(mountedURL))
            } catch NetworkMountError.cancelled {
                self.isMountingShare = false
            } catch {
                self.isMountingShare = false
                self.mountShareError = error.localizedDescription
            }
        }
    }

    public func mountSavedNetworkShare(_ share: SavedNetworkShare) {
        let sanitizedAddress = NetworkShareAddress.stripEmbeddedCredentials(from: share.address)
        if case let .sftp(host, port) = NetworkShareAddress.classify(sanitizedAddress) {
            _ = handoffSFTP(target: SFTPHandoffTarget(host: host, port: port))
            return
        }
        let key = share.id.uuidString
        sidebar.mountingShareID = key
        let storedCredential = try? preferences.credentialStore.load(forShareAddress: sanitizedAddress)

        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let mountedURL = try await NetworkMountService.mount(
                    address: sanitizedAddress,
                    username: storedCredential?.username,
                    password: storedCredential?.password
                )
                self.sidebar.mountingShareID = nil
                self.networkMonitor.refreshMountedShares()
                self.sidebar.refreshDiscovery()
                self.openLocationInActivePane(.directory(mountedURL))
            } catch NetworkMountError.cancelled {
                self.sidebar.mountingShareID = nil
            } catch {
                self.sidebar.mountingShareID = nil
                self.alertErrorMessage = error.localizedDescription
            }
        }
    }

    public func connectToServer(_ rawAddress: String) {
        presentMountShareSheet(prefillAddress: rawAddress)
    }
}
