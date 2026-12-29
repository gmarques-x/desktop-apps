import AppKit
import EditorCore
import EditorUI
import Foundation
import Testing
@testable import FilesCore
@testable import FilesUI

@MainActor
private func waitUntil(
    timeoutSeconds: TimeInterval = 3.0,
    condition: @MainActor () -> Bool
) async -> Bool {
    let deadline = Date().addingTimeInterval(timeoutSeconds)
    while Date() < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(20))
    }
    return condition()
}

@Suite("Phase1Reliability")
struct Phase1ReliabilityTests {
    @MainActor
    private func makeIsolatedStore(
        initialLocation: URL,
        tempRoot: URL,
        stateFileName: String = "state.json",
        credentialStore: InMemoryNetworkCredentialStore = InMemoryNetworkCredentialStore(),
        trashHandler: IsolatedTrashHandler? = nil
    ) -> WorkspaceStore {
        let stateStore = FilesStateStore(stateFileURL: tempRoot.appendingPathComponent(stateFileName))
        let editorStateStore = EditorStateStore(stateFileURL: tempRoot.appendingPathComponent("editor-state.json"))
        let trash = trashHandler ?? IsolatedTrashHandler(trashDirectory: tempRoot.appendingPathComponent("isolated-trash", isDirectory: true))
        return WorkspaceStore(
            initialLocation: initialLocation,
            stateStore: stateStore,
            editorStateStore: editorStateStore,
            credentialStore: credentialStore,
            trashHandler: trash
        )
    }

    @MainActor
    @Test("Bug 1.2: TabModel.navigate clears stale visibleRows immediately and blocks commands during transition, hidden panes, and text editing")
    func navigateClearsStaleRowsAndGuardsCommands() async throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("FilesPhase1Nav-\(UUID().uuidString)", isDirectory: true)
        let projects = tempRoot.appendingPathComponent("Projects", isDirectory: true)
        let archive = tempRoot.appendingPathComponent("Archive", isDirectory: true)
        try fm.createDirectory(at: projects, withIntermediateDirectories: true)
        try fm.createDirectory(at: archive, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let projA = projects.appendingPathComponent("proj-a.txt")
        let projB = projects.appendingPathComponent("proj-b.txt")
        let archZ = archive.appendingPathComponent("arch-z.txt")
        try "a".write(to: projA, atomically: true, encoding: .utf8)
        try "b".write(to: projB, atomically: true, encoding: .utf8)
        try "z".write(to: archZ, atomically: true, encoding: .utf8)

        let store = makeIsolatedStore(initialLocation: projects, tempRoot: tempRoot)
        defer { store.shutdown() }
        let tab = store.activePane.activeTab

        let loadedProjects = await waitUntil { !tab.isLoadingRoot && tab.visibleRows.count == 2 }
        #expect(loadedProjects)
        #expect(tab.visibleRows.map(\.entry.name) == ["proj-a.txt", "proj-b.txt"])

        // Navigate Projects -> Archive and IMMEDIATELY invoke selectAll + trashSelected before async completion
        tab.navigate(to: .directory(archive))
        #expect(tab.isTransitioning == true)
        #expect(tab.visibleRows.isEmpty)
        #expect(tab.rootEntries.isEmpty)

        tab.selectAll()
        #expect(tab.selectedIDs.isEmpty)
        #expect(store.canExecuteFileCommands() == false)
        #expect(store.trashSelected() == nil)
        #expect(fm.fileExists(atPath: projA.path))
        #expect(fm.fileExists(atPath: projB.path))

        // Wait for Archive to finish loading -> selectAll selects ONLY Archive files
        let loadedArchive = await waitUntil { !tab.isTransitioning && !tab.isLoadingRoot && tab.visibleRows.count == 1 }
        #expect(loadedArchive)
        #expect(tab.visibleRows.map(\.entry.name) == ["arch-z.txt"])

        tab.selectAll()
        #expect(tab.selectedEntries.map(\.name) == ["arch-z.txt"])
        #expect(store.canExecuteFileCommands() == true)

        // Hidden-pane guard: split + zoom hides pane 2
        store.splitActivePane(axis: .horizontal)
        #expect(store.panes.count == 2)
        let firstPaneID = store.panes[0].id
        let secondPaneID = store.panes[1].id
        store.focusFilesPane(id: firstPaneID)
        store.toggleZoomActivePane()
        #expect(store.isZoomed)
        #expect(store.isPaneVisible(firstPaneID) == true)
        #expect(store.isPaneVisible(secondPaneID) == false)
        #expect(store.canExecuteFileCommands(for: secondPaneID) == false)

        // Restore zoom, then verify text editing & embedded editor focus block destructive file commands
        store.restoreZoomIfNeeded()
        store.activePane.beginPathEditing()
        #expect(store.canExecuteFileCommands() == false)
        #expect(store.trashSelected() == nil)
        store.activePane.cancelPathEditing()
        #expect(store.canExecuteFileCommands() == true)

        store.openNewFileEditor(in: archive, sourcePaneID: firstPaneID)
        #expect(store.isEmbeddedEditorFocused == true)
        #expect(store.canExecuteFileCommands() == false)
        #expect(store.trashSelected() == nil)
        store.closeEmbeddedEditor()
        #expect(fm.fileExists(atPath: archZ.path))
    }

    @Test("Bug 1.3: Batch preflight prevents partial moves on conflict, prunes ancestor+child, and blocks self/descendant/symlink destinations")
    func batchPreflightAncestorChildAndSymlinkSafety() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("FilesPhase1Preflight-\(UUID().uuidString)", isDirectory: true)
        let srcDir = tempRoot.appendingPathComponent("src", isDirectory: true)
        let destDir = tempRoot.appendingPathComponent("dest", isDirectory: true)
        try fm.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: destDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        // 1. moveItems([a, b], to: dest) where dest/b exists -> a must NOT be moved!
        let a = srcDir.appendingPathComponent("a.txt")
        let b = srcDir.appendingPathComponent("b.txt")
        let existingB = destDir.appendingPathComponent("b.txt")
        try "A".write(to: a, atomically: true, encoding: .utf8)
        try "B".write(to: b, atomically: true, encoding: .utf8)
        try "EXISTING-B".write(to: existingB, atomically: true, encoding: .utf8)

        #expect(throws: FileOperationError.destinationExists("b.txt")) {
            try FileTreeService.moveItems([a, b], to: destDir)
        }
        #expect(fm.fileExists(atPath: a.path))
        #expect(!fm.fileExists(atPath: destDir.appendingPathComponent("a.txt").path))
        #expect(try String(contentsOf: existingB, encoding: .utf8) == "EXISTING-B")

        // 2. Intra-batch duplicate name collision -> neither file moved
        let srcDir2 = tempRoot.appendingPathComponent("src2", isDirectory: true)
        try fm.createDirectory(at: srcDir2, withIntermediateDirectories: true)
        let dup1 = srcDir.appendingPathComponent("same.txt")
        let dup2 = srcDir2.appendingPathComponent("same.txt")
        try "1".write(to: dup1, atomically: true, encoding: .utf8)
        try "2".write(to: dup2, atomically: true, encoding: .utf8)

        #expect(throws: FileOperationError.intraBatchCollision("same.txt")) {
            try FileTreeService.moveItems([dup1, dup2], to: destDir)
        }
        #expect(fm.fileExists(atPath: dup1.path))
        #expect(fm.fileExists(atPath: dup2.path))

        // 3. Ancestor + child selection collapses cleanly without failing
        let parentFolder = srcDir.appendingPathComponent("Parent", isDirectory: true)
        let childFile = parentFolder.appendingPathComponent("child.txt")
        try fm.createDirectory(at: parentFolder, withIntermediateDirectories: true)
        try "child".write(to: childFile, atomically: true, encoding: .utf8)

        let pruned = FileTreeService.pruneDescendantURLs([childFile, parentFolder])
        #expect(pruned == [FileEntry.standardize(parentFolder)])

        // 4. Self, descendant, AND symlink-to-descendant destination blocked before any mutation
        let subFolder = parentFolder.appendingPathComponent("Sub", isDirectory: true)
        try fm.createDirectory(at: subFolder, withIntermediateDirectories: true)
        let symlinkToSub = tempRoot.appendingPathComponent("link-to-sub")
        try fm.createSymbolicLink(at: symlinkToSub, withDestinationURL: subFolder)

        #expect(FileTreeService.isSelfOrDescendantDestination(source: parentFolder, destinationDir: parentFolder) == true)
        #expect(FileTreeService.isSelfOrDescendantDestination(source: parentFolder, destinationDir: subFolder) == true)
        #expect(FileTreeService.isSelfOrDescendantDestination(source: parentFolder, destinationDir: symlinkToSub) == true)

        // macOS Finder alias pointing to descendant is also blocked
        let aliasToSub = tempRoot.appendingPathComponent("alias-to-sub")
        let bookmark = try subFolder.bookmarkData(options: .suitableForBookmarkFile, includingResourceValuesForKeys: nil, relativeTo: nil)
        try URL.writeBookmarkData(bookmark, to: aliasToSub)
        #expect(FileTreeService.isSelfOrDescendantDestination(source: parentFolder, destinationDir: aliasToSub) == true)

        #expect(throws: FileOperationError.selfOrDescendantDestination("Parent")) {
            try FileTreeService.moveItems([a, parentFolder], to: symlinkToSub)
        }
        // Because preflight failed on parentFolder, `a` was also untouched!
        #expect(fm.fileExists(atPath: a.path))
        #expect(fm.fileExists(atPath: parentFolder.path))

        // Now move [parentFolder, childFile] into destDir succeeds cleanly as a single folder move
        let moved = try FileTreeService.moveItems([parentFolder, childFile], to: destDir)
        #expect(moved.count == 1)
        #expect(fm.fileExists(atPath: destDir.appendingPathComponent("Parent/child.txt").path))
    }

    @MainActor
    @Test("Bug 1.4: Rejects inline credentials, strips legacy credentials, uses opt-in credential store, and routes SFTP cleanly")
    func networkCredentialSecurityAndSFTPHandoff() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("FilesPhase1Net-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let mockCreds = InMemoryNetworkCredentialStore()
        let store = makeIsolatedStore(initialLocation: tempRoot, tempRoot: tempRoot, credentialStore: mockCreds)
        defer { store.shutdown() }

        // Inline credentials rejected by validation and mount validator
        store.presentMountShareSheet()
        store.connectToServerDraft = "smb://alice:supersecret@nas.local/media"
        #expect(store.mountShareValidationError != nil)
        #expect(store.mountShareValidationError?.localizedCaseInsensitiveContains("username") == true)
        #expect(throws: NetworkMountError.self) {
            _ = try NetworkMountService.validateMountAddress("smb://alice:supersecret@nas.local/media")
        }

        // SavedNetworkShare strips inline credentials on init and never persists secrets to disk
        _ = store.sidebar.addSavedNetworkShare(name: "NAS", address: "smb://alice:supersecret@nas.local/media/")
        let saved = try #require(store.sidebar.savedNetworkShares.first)
        #expect(saved.address == "smb://nas.local/media")
        let rawStateText = try String(contentsOf: tempRoot.appendingPathComponent("state.json"), encoding: .utf8)
        #expect(!rawStateText.contains("alice"))
        #expect(!rawStateText.contains("supersecret"))

        // Legacy state.json containing inline credentials is sanitized on decode
        let legacyJSON = """
        {
          "favorites": [],
          "savedNetworkShares": [
            { "name": "Legacy", "address": "smb://olduser:oldpass@fileserver.local/docs/" }
          ]
        }
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(FilesPersistedState.self, from: legacyJSON)
        #expect(decoded.savedNetworkShares.count == 1)
        #expect(decoded.savedNetworkShares[0].address == "smb://fileserver.local/docs")

        // Opt-in mock credential store stores/loads/deletes without touching real Keychain
        #expect(mockCreds.count == 0)
        try mockCreds.save(credential: NetworkShareCredential(username: "bob", password: "pw"), forShareAddress: "smb://nas.local/media/")
        #expect(mockCreds.count == 1)
        let loaded = try mockCreds.load(forShareAddress: "smb://nas.local/media")
        #expect(loaded == NetworkShareCredential(username: "bob", password: "pw"))

        // Removing saved share cleans up its remembered credential
        store.sidebar.removeSavedNetworkShare(id: saved.id)
        #expect(try mockCreds.load(forShareAddress: "smb://nas.local/media") == nil)

        // SFTP discovered server uses SFTP handoff action instead of failing NetFS validation
        let sftpEntry = NetworkEntry(
            id: "bonjour.sftp.buildbox",
            name: "buildbox",
            kind: .bonjourHost(host: "buildbox.local", scheme: "sftp", port: 2222),
            subtitle: "SFTP • buildbox.local"
        )
        #expect(sftpEntry.isSFTP == true)
        guard case let .sftpHandoff(target) = sftpEntry.connectionAction else {
            Issue.record("Expected sftpHandoff action")
            return
        }
        #expect(target.host == "buildbox.local")
        #expect(target.port == 2222)
        #expect(target.cliCommand == "sftp -P 2222 buildbox.local")
        let handoffOutcome = store.handoffSFTP(target: target, dryRun: true)
        switch handoffOutcome {
        case .openedExternalClient, .launchedTerminal, .copiedCommandFallback:
            break
        }

        // Entering sftp:// in Mount Share sheet exposes direct SFTP handoff target
        store.connectToServerDraft = "sftp://buildbox.local:2222"
        #expect(store.mountShareSFTPTarget == target)
    }

    @MainActor
    @Test("Bug 1.5: Two WorkspaceStore windows share favorites/prefs without clobbering, preserve independent panes, and surface save errors")
    func multiWindowSyncIndependentPanesAndPersistenceError() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("FilesPhase1MultiWin-\(UUID().uuidString)", isDirectory: true)
        let dirA = tempRoot.appendingPathComponent("FolderA", isDirectory: true)
        let dirB = tempRoot.appendingPathComponent("FolderB", isDirectory: true)
        let favDir = tempRoot.appendingPathComponent("PinnedFav", isDirectory: true)
        try fm.createDirectory(at: dirA, withIntermediateDirectories: true)
        try fm.createDirectory(at: dirB, withIntermediateDirectories: true)
        try fm.createDirectory(at: favDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let storeA = makeIsolatedStore(initialLocation: dirA, tempRoot: tempRoot, stateFileName: "shared-state.json")
        let storeB = makeIsolatedStore(initialLocation: dirB, tempRoot: tempRoot, stateFileName: "shared-state.json")
        defer {
            storeA.shutdown()
            storeB.shutdown()
        }

        // Window A adds a favorite
        let added = storeA.sidebar.addFavorite(url: favDir, customName: "PinnedFav")
        #expect(added == true)

        // Window B immediately receives shared favorite AND changing sort in B must NOT erase it on disk
        #expect(storeB.sidebar.favorites.contains(where: { $0.customName == "PinnedFav" }))
        storeB.setSort(key: .size)

        let diskState = FilesStateStore(stateFileURL: tempRoot.appendingPathComponent("shared-state.json")).load()
        #expect(diskState.favorites.contains(where: { $0.customName == "PinnedFav" }))
        #expect(diskState.sortKey == .size)

        // Independent per-window pane state stays isolated
        storeA.activePane.showHiddenFiles = true
        storeB.activePane.showHiddenFiles = false
        #expect(storeA.activePane.activeTab.location == .directory(FileEntry.standardize(dirA)))
        #expect(storeB.activePane.activeTab.location == .directory(FileEntry.standardize(dirB)))
        #expect(storeA.activePane.showHiddenFiles != storeB.activePane.showHiddenFiles)

        // Persistence failure surfacing: point stateStore under a regular file (impossible parent dir)
        let blockerFile = tempRoot.appendingPathComponent("not-a-directory")
        try "blocker".write(to: blockerFile, atomically: true, encoding: .utf8)
        let brokenStore = WorkspaceStore(
            initialLocation: dirA,
            stateStore: FilesStateStore(stateFileURL: blockerFile.appendingPathComponent("state.json")),
            editorStateStore: EditorStateStore(stateFileURL: tempRoot.appendingPathComponent("ed.json")),
            credentialStore: InMemoryNetworkCredentialStore(),
            trashHandler: IsolatedTrashHandler(trashDirectory: tempRoot.appendingPathComponent("t", isDirectory: true))
        )
        defer { brokenStore.shutdown() }
        brokenStore.setRowDensity(.compact)
        #expect(brokenStore.preferences.persistenceErrorMessage != nil)
    }

    @MainActor
    @Test("Bug 1.6: Renaming nested unexpanded search hit refreshes search results & selection; cancellation aborts scan promptly")
    func searchRefreshAfterNestedRenameAndRealCancellation() async throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("FilesPhase1Search-\(UUID().uuidString)", isDirectory: true)
        let unexpanded = tempRoot.appendingPathComponent("Deep/Unexpanded", isDirectory: true)
        try fm.createDirectory(at: unexpanded, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let targetFile = unexpanded.appendingPathComponent("alpha-report.txt")
        let keepMatchFile = unexpanded.appendingPathComponent("alpha-keep.txt")
        try "report".write(to: targetFile, atomically: true, encoding: .utf8)
        try "keep".write(to: keepMatchFile, atomically: true, encoding: .utf8)

        let store = makeIsolatedStore(initialLocation: tempRoot, tempRoot: tempRoot)
        defer { store.shutdown() }
        let pane = store.activePane
        let tab = pane.activeTab

        _ = await waitUntil { !tab.isLoadingRoot }
        #expect(tab.expandedPaths.isEmpty) // Deep/Unexpanded is NOT expanded

        // Search for "alpha"
        tab.filterQuery = "alpha"
        let found = await waitUntil { !tab.isSearching && tab.visibleRows.count == 2 }
        #expect(found)

        // Select alpha-report.txt and rename it to "omega-report.txt" (no longer matches "alpha")
        let targetRow = try #require(tab.visibleRows.first(where: { $0.entry.name == "alpha-report.txt" }))
        tab.select(id: targetRow.id, extending: false, range: false)
        pane.beginRename(entry: targetRow.entry)
        pane.renameDraft = "omega-report.txt"
        pane.commitRename()

        let refreshedOut = await waitUntil {
            !tab.isSearching && tab.visibleRows.map(\.entry.name) == ["alpha-keep.txt"]
        }
        #expect(refreshedOut)
        #expect(!tab.selectedIDs.contains(targetRow.id))

        // Rename alpha-keep.txt -> alpha-updated.txt (still matches -> updated in results & selection)
        let keepRow = try #require(tab.visibleRows.first(where: { $0.entry.name == "alpha-keep.txt" }))
        pane.beginRename(entry: keepRow.entry)
        pane.renameDraft = "alpha-updated.txt"
        pane.commitRename()

        let refreshedIn = await waitUntil {
            !tab.isSearching && tab.visibleRows.map(\.entry.name) == ["alpha-updated.txt"]
        }
        #expect(refreshedIn)
        #expect(tab.selectedEntries.map(\.name) == ["alpha-updated.txt"])

        // Cooperative cancellation token stops recursive scan immediately
        let cancelledToken = SearchCancellationToken()
        cancelledToken.cancel()
        let cancelledResult = FileSearchService.search(
            in: tempRoot,
            criteria: FileSearchCriteria(filenameQuery: "alpha"),
            cancellation: cancelledToken
        )
        #expect(cancelledResult.entries.isEmpty)
        #expect(cancelledResult.reachedLimit == false)
    }

    @MainActor
    @Test("Bug 1.7: Multi-file drag payload, Option-copy drop intent, Trash drop error surfacing, and collapsed-descendant watcher pruning")
    func multiFileDragOptionDropTrashErrorAndWatcherPruning() async throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("FilesPhase1Drag-\(UUID().uuidString)", isDirectory: true)
        let sub = tempRoot.appendingPathComponent("Sub", isDirectory: true)
        let childSub = sub.appendingPathComponent("Nested", isDirectory: true)
        try fm.createDirectory(at: childSub, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let f1 = tempRoot.appendingPathComponent("1.txt")
        let f2 = tempRoot.appendingPathComponent("2.txt")
        let f3 = tempRoot.appendingPathComponent("3.txt")
        let protectedFile = tempRoot.appendingPathComponent("protected.txt")
        try "1".write(to: f1, atomically: true, encoding: .utf8)
        try "2".write(to: f2, atomically: true, encoding: .utf8)
        try "3".write(to: f3, atomically: true, encoding: .utf8)
        try "secret".write(to: protectedFile, atomically: true, encoding: .utf8)

        let failingTrash = IsolatedTrashHandler(
            trashDirectory: tempRoot.appendingPathComponent("trash", isDirectory: true),
            failForPaths: [FileEntry.standardize(protectedFile).path]
        )
        let store = makeIsolatedStore(initialLocation: tempRoot, tempRoot: tempRoot, trashHandler: failingTrash)
        defer { store.shutdown() }
        let tab = store.activePane.activeTab

        _ = await waitUntil { !tab.isLoadingRoot && tab.visibleRows.count >= 4 }

        // Select f1 & f2 -> dragging f1 exports BOTH f1 and f2
        let id1 = FileEntry.standardize(f1).path
        let id2 = FileEntry.standardize(f2).path
        let id3 = FileEntry.standardize(f3).path
        tab.select(id: id1, extending: false, range: false)
        tab.select(id: id2, extending: true, range: false)

        let multiDrag = WorkspaceStore.draggedURLs(for: id1, in: tab)
        #expect(Set(multiDrag.map(\.path)) == Set([id1, id2]))

        // Dragging unselected f3 exports only f3
        let singleDrag = WorkspaceStore.draggedURLs(for: id3, in: tab)
        #expect(singleDrag.map(\.path) == [id3])

        // Option-copy intent captured at drop time consistently forces copy on same volume
        #expect(FileOperationsCoordinator.shouldCopyOnDrop(urls: [f1], destinationDir: sub, optionPressedAtDrop: true) == true)
        #expect(FileOperationsCoordinator.shouldCopyOnDrop(urls: [f1], destinationDir: sub, optionPressedAtDrop: false) == false)

        // Sidebar Trash drop surfaces error instead of silently swallowing it
        let trashTask = store.trashItems([protectedFile])
        let result = await trashTask?.value
        #expect(result?.failedOutcomes.count == 1)
        #expect(result?.retryableSourceURLs == [FileEntry.standardize(protectedFile)])
        #expect(store.alertErrorMessage != nil)
        #expect(fm.fileExists(atPath: protectedFile.path))

        // Collapsing ancestor stops watching invisible collapsed descendants
        let subPath = FileEntry.standardize(sub).path
        let nestedPath = FileEntry.standardize(childSub).path
        let rootPath = FileEntry.standardize(tempRoot).path
        let visibleWhenBothExpanded = FileTreeService.visibleExpandedPaths(from: [subPath, nestedPath], rootPath: rootPath)
        #expect(visibleWhenBothExpanded == [subPath, nestedPath])
        let visibleWhenParentCollapsed = FileTreeService.visibleExpandedPaths(from: [nestedPath], rootPath: rootPath)
        #expect(visibleWhenParentCollapsed.isEmpty)
    }

    @Test("Bug 1.3b: FileOperationEngine.executeTransfer preflights conflicts & fatal errors before mutating item 0, and supports broken symlinks")
    func executeTransferPreflightsBeforeAnyMutationAndHandlesBrokenSymlinks() async throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("FilesPhase1EnginePreflight-\(UUID().uuidString)", isDirectory: true)
        let src = tempRoot.appendingPathComponent("src", isDirectory: true)
        let dst = tempRoot.appendingPathComponent("dst", isDirectory: true)
        try fm.createDirectory(at: src, withIntermediateDirectories: true)
        try fm.createDirectory(at: dst, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        // 1. Move [a, b] -> dst where dst/b already exists; user clicks Cancel on b -> a MUST remain untouched!
        let a = src.appendingPathComponent("a.txt")
        let b = src.appendingPathComponent("b.txt")
        let existingB = dst.appendingPathComponent("b.txt")
        try "A".write(to: a, atomically: true, encoding: .utf8)
        try "B".write(to: b, atomically: true, encoding: .utf8)
        try "OLD-B".write(to: existingB, atomically: true, encoding: .utf8)

        let cancelRes = await FileOperationEngine.executeTransfer(
            kind: .move,
            sources: [a, b],
            to: dst,
            resolveConflict: { info in
                #expect(info.destinationURL.lastPathComponent == "b.txt")
                return FileConflictDecision(resolution: .cancel, applyToAll: false)
            }
        )
        #expect(cancelRes.wasCancelled == true)
        #expect(fm.fileExists(atPath: a.path))
        #expect(!fm.fileExists(atPath: dst.appendingPathComponent("a.txt").path))
        #expect(fm.fileExists(atPath: b.path))
        #expect(try String(contentsOf: existingB, encoding: .utf8) == "OLD-B")
        #expect(Set(cancelRes.retryableSourceURLs.map(\.lastPathComponent)) == ["a.txt", "b.txt"])

        // 2. Fatal preflight error on item 2 ([a, parent] -> parent/sub) must NOT move item 1 (`a`)!
        let parent = src.appendingPathComponent("Parent", isDirectory: true)
        let sub = parent.appendingPathComponent("Sub", isDirectory: true)
        try fm.createDirectory(at: sub, withIntermediateDirectories: true)

        let fatalRes = await FileOperationEngine.executeTransfer(
            kind: .move,
            sources: [a, parent],
            to: sub,
            resolveConflict: { _ in FileConflictDecision(resolution: .skip) }
        )
        #expect(!fatalRes.failedOutcomes.isEmpty)
        #expect(fm.fileExists(atPath: a.path))
        #expect(!fm.fileExists(atPath: sub.appendingPathComponent("a.txt").path))

        // 3. Broken symlink can be moved, copied, trashed, and undone without failing as sourceMissing
        let broken = src.appendingPathComponent("dangling-link")
        try fm.createSymbolicLink(atPath: broken.path, withDestinationPath: "/nonexistent/broken/target")
        #expect(FileTreeService.itemExistsOnDisk(atPath: broken.path) == true)

        let moveLinkRes = await FileOperationEngine.executeTransfer(
            kind: .move,
            sources: [broken],
            to: dst,
            resolveConflict: { _ in FileConflictDecision(resolution: .skip) }
        )
        #expect(moveLinkRes.succeededCount == 1)
        let movedBroken = dst.appendingPathComponent("dangling-link")
        #expect(FileTreeService.itemExistsOnDisk(atPath: movedBroken.path) == true)
        #expect((try? fm.destinationOfSymbolicLink(atPath: movedBroken.path)) == "/nonexistent/broken/target")

        // Undo moving broken symlink restores it cleanly
        let undoStack = FileUndoStack()
        if let rec = moveLinkRes.undoRecord {
            undoStack.record(rec)
            _ = try undoStack.undo()
            #expect(FileTreeService.itemExistsOnDisk(atPath: broken.path) == true)
            #expect(FileTreeService.itemExistsOnDisk(atPath: movedBroken.path) == false)
        } else {
            Issue.record("Expected undo record for broken symlink move")
        }
    }

    @Test("Bug 1.4b: SFTP handoff sanitizes shell metacharacters and legacy state sanitization removes inline secrets")
    func sftpSanitizationAndLegacyStateCleanup() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("FilesPhase1SFTPSec-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let malicious = SFTPHandoffTarget(host: "evil.local; rm -rf ~", port: 2222)
        #expect(!malicious.cliCommand.contains(";"))
        #expect(!malicious.cliCommand.contains("rm -rf"))

        // Legacy state file on disk containing embedded credentials gets scrubbed cleanly on load+sanitize
        let stateURL = tempRoot.appendingPathComponent("legacy-state.json")
        let legacyJSON = """
        {
          "favorites": [],
          "savedNetworkShares": [
            { "name": "NAS", "address": "smb://alice:topsecret@nas.local/media/" }
          ]
        }
        """
        try legacyJSON.write(to: stateURL, atomically: true, encoding: .utf8)
        let stateStore = FilesStateStore(stateFileURL: stateURL)
        let loaded = stateStore.load(homeDirectory: tempRoot, fileManager: fm)
        #expect(loaded.savedNetworkShares.first?.address == "smb://nas.local/media")
        let onDiskAfterLoad = try String(contentsOf: stateURL, encoding: .utf8)
        #expect(!onDiskAfterLoad.contains("topsecret"))
        #expect(!onDiskAfterLoad.contains("alice:"))
    }

    @MainActor
    @Test("Inline folder error surfaces on unreadable subfolder and recovers cleanly on retryExpand")
    func inlineFolderErrorAndRetryRecovery() async throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("FilesPhase1InlineErr-\(UUID().uuidString)", isDirectory: true)
        let lockedDir = tempRoot.appendingPathComponent("Locked", isDirectory: true)
        let innerFile = lockedDir.appendingPathComponent("inside.txt")
        try fm.createDirectory(at: lockedDir, withIntermediateDirectories: true)
        try "hello".write(to: innerFile, atomically: true, encoding: .utf8)
        defer {
            try? fm.setAttributes([.posixPermissions: NSNumber(value: 0o755)], ofItemAtPath: lockedDir.path)
            try? fm.removeItem(at: tempRoot)
        }

        // Remove read/execute bits on Locked (skip assertion only if running as root where chmod 000 is still readable)
        try fm.setAttributes([.posixPermissions: NSNumber(value: 0o000)], ofItemAtPath: lockedDir.path)
        let isUnreadable = (try? fm.contentsOfDirectory(atPath: lockedDir.path)) == nil
        guard isUnreadable else { return }

        let store = makeIsolatedStore(initialLocation: tempRoot, tempRoot: tempRoot)
        defer { store.shutdown() }
        let tab = store.activePane.activeTab

        let loadedRoot = await waitUntil { !tab.isLoadingRoot && tab.visibleRows.count == 1 }
        #expect(loadedRoot)

        let lockedPath = FileEntry.standardize(lockedDir).path
        tab.expand(path: lockedPath)
        let sawError = await waitUntil {
            !tab.loadingPaths.contains(lockedPath) && tab.folderErrorsByPath[lockedPath] != nil
        }
        #expect(sawError)
        let errorRow = try #require(tab.visibleRows.first(where: { $0.id == lockedPath }))
        #expect(errorRow.inlineError != nil)

        // Restore permissions and retryExpand -> error clears and inside.txt appears
        try fm.setAttributes([.posixPermissions: NSNumber(value: 0o755)], ofItemAtPath: lockedDir.path)
        tab.retryExpand(path: lockedPath)
        let recovered = await waitUntil {
            tab.folderErrorsByPath[lockedPath] == nil
                && tab.visibleRows.contains(where: { $0.entry.name == "inside.txt" })
        }
        #expect(recovered)
    }
}
